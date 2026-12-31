# Device connections

Part of the [integration guide](../18-integration-guide.md). Each section says what is on the wire, how a session ends, and what
has been tested on real devices.

## Transports

A driver sees only `CardTransport` (`ApduTransport` in Kotlin, `ICardTransport` in C#): send an APDU, get the answer with its status
word. The transport hides the platform.

| Platform | Transport | Sharing the device |
|---|---|---|
| macOS, Linux | `PCSCTransport` | Shared connection, one PC/SC transaction for the whole session. Some token operations on macOS take the reader exclusively |
| iOS | `TKSmartCardTransport` | Exclusive CryptoTokenKit session. For tokens it is marked sensitive, so ending it resets the token |
| Android USB | `CcidTransport` | The app claims the USB interface and powers the card itself, with T=1 or T=0 framing |
| Windows | `WinSCardTransport` | Shared connection. For the eID the transaction covers mutual authentication only, because Windows resets a card whose transaction is idle for five seconds. Token drivers use required transactions around discovery and each operation |
| iOS NFC | `NFCISO7816Transport` | One Core NFC sheet |
| Android NFC | `NfcSigningController` over IsoDep | Reader mode while the app is in front |

`isLocalReader` is true only for attached readers. PIN change checks it.

## eID in a reader

The card is an IDEMIA CosmoX ID-A with an IAS/ECC application. The [card protocol](../01-card-protocol.md) has the bytes.

### Mutual authentication and secure messaging

```mermaid
sequenceDiagram
    autonumber
    participant D as eID driver
    participant R as Reader transport
    participant C as eID card
    D->>R: Connect, begin transaction
    R-->>D: ATR
    Note over D: A known token ATR stops here
    D->>C: SELECT IAS application, then the master file
    D->>C: Read D003 and D004
    C-->>D: Chip serial and key seed
    Note over D: Derive Kenc and Kmac for this card
    D->>C: MSE SET, choose the key
    D->>C: GET CHALLENGE
    C-->>D: 16 random bytes
    D->>C: EXTERNAL AUTHENTICATE, encrypted challenge and MAC
    C-->>D: Encrypted answer and MAC
    Note over D: Check the MAC and that both challenges match
    Note over D,C: Derive session keys and the sequence counter
    D->>C: Every later command is encrypted and authenticated
    C-->>D: Protected answer, counter advances both ways
```

The terminal's random values are new for every session. An answer of plain `9000` without its protected part is treated as a
MAC failure, not as success.

### One recovery by power cycle

A reader keeps the card powered between programs, so a card can still hold a state another program left. It then refuses
authentication with `6985`, `6988` or a wrong MAC. The driver may take the power away **once** and authenticate once more.

```mermaid
sequenceDiagram
    autonumber
    participant D as eID driver
    participant R as Reader transport
    participant C as eID card
    D->>C: Mutual authentication
    C-->>D: 6985, 6988 or a wrong MAC
    alt No recovery on this reader in the last 30 seconds
        D->>R: Power cycle
        R->>C: Power off, power on
        D->>C: Mutual authentication, second and last time
        C-->>D: This answer is final
    else Already recovered recently, or 63xx, or a transport error
        D-->>D: Report the error, no further command
    end
```

Recovery never happens after a PIN was sent, never for `63xx` (a wrong cryptogram costs the key's own counter) and never over NFC.
The Windows 7 to 8.1 app leaves it out completely. The rules are in [diagnostics §3](../../spec/diagnostics.md).

The driver does not reset the card on every connection. `PCSCTransport.reset()` exists, but making it the default is still open (MAC-12).

### Signing with the eID

```mermaid
sequenceDiagram
    autonumber
    participant S as SigningService
    participant D as eID driver
    participant C as eID card
    Note over D,C: Secure messaging is open
    S->>D: Prepare, expected certificate
    D->>C: SELECT Generic application, read EF 0001
    C-->>D: Signing certificate
    D->>D: Compare with the expected certificate
    Note over D: Different card: stop, no PIN sent
    D->>C: SELECT Generic application, VERIFY PIN 03
    alt 9000
        D->>C: SELECT master file, SELECT Generic application
        D->>C: MSE SET, signing key
        D->>C: INTERNAL AUTHENTICATE with the DigestInfo
        C-->>D: RSA-4096 signature
        D-->>S: Signature
    else 63Cx
        C-->>D: Wrong PIN, x attempts left
        D-->>S: Stop, forget the saved PIN
    else 6983
        C-->>D: PIN blocked
        D-->>S: Stop, the PUK is needed
    end
```

## eID over NFC

The commands are the same. Two things differ: the public certificate is read first **without** authentication and
compared, and the radio connection is precious. The person holds the card only once, also for a batch.

### iPhone

```mermaid
sequenceDiagram
    autonumber
    actor P as Person
    participant A as iOS app
    participant N as Core NFC sheet
    participant C as eID card
    P->>A: Sign, then enter the PIN or unlock the saved one
    A->>N: Show the sheet, ISO 14443 only
    P->>C: Hold the card to the phone
    N-->>A: One card found, connected
    A->>C: Read the public certificate, no authentication
    C-->>A: Certificate
    Note over A: Not the chosen card: close the sheet, no PIN sent
    loop Each document of the batch
        A->>C: Mutual authentication
        A->>C: Read and compare the certificate again
        A->>C: VERIFY PIN, sign
        C-->>A: Signature
        Note over A: Timestamp and save the file
    end
    A->>N: Release the card after the last signature
    N-->>P: The card can be taken away
```

`NFCBatchPlan` holds the timing. The system closes a sheet after 60 seconds, so no document starts later than 35 seconds
into one. Then the app closes the sheet, waits 3 seconds and asks for the card again. The system can also refuse a sheet that follows another too closely
(Core NFC error 203). Only that case is tried once more, because no card was reached. Each command may take 20 seconds.

### Android

```mermaid
sequenceDiagram
    autonumber
    actor P as Person
    participant A as Android app
    participant N as NFC reader mode
    participant C as eID card
    P->>A: Sign, then enter the PIN or unlock the saved one
    A->>N: Reader mode for NFC A and B, no NDEF check
    P->>C: Hold the card to the phone
    N-->>A: IsoDep connection
    A->>C: Read the public certificate, compare it exactly
    Note over A: Not the chosen card: stop, no PIN sent
    loop Each document, same connection
        A->>C: Mutual authentication, compare again
        A->>C: VERIFY PIN, sign
        C-->>A: Signature
    end
    A->>N: Card released after the last signature
    Note over N: Reader mode stays on while the card may still be there,<br/>so the system does not open another app for it
```

Waiting for a card ends after 60 seconds, one command after 8 seconds. The presence check runs every 250 ms.

On both platforms any error ends the batch. Documents already signed stay signed. Nothing is repeated on its own, also when
the connection breaks near the PIN command and its outcome is unknown.

**Tested on real devices:** a diagnostic signature on an iPhone 11 Pro and a PAdES-T signature on one Android 14 phone, both checked with OpenSSL.
Other phones and card generations are open. Details: [iOS NFC](../16-ios-nfc.md), [Android NFC](../17-android-nfc.md).

## ePass2003

A Feitian USB token with an RSA-2048 key. Two models are supported by exact ATR: COS `40 08 18` with AES-128 secure messaging and COS
`40 30 18` with triple DES. The PIN itself never goes over USB. The token sends a challenge and gets an answer computed from the PIN.

```mermaid
sequenceDiagram
    autonumber
    participant S as SigningService
    participant D as ePass2003 driver
    participant C as Token
    D->>C: GET DATA, check the profile
    D->>C: INITIALIZE UPDATE with a random challenge
    C-->>D: Card cryptogram
    Note over D: Check it, then answer with the host cryptogram
    D->>C: EXTERNAL AUTHENTICATE, secure messaging starts
    D->>C: Read the object directory, certificates and key data
    C-->>D: Eligible certificates, no PIN used
    S->>D: Sign with this exact certificate
    Note over S,D: Approval and PIN are asked here
    D->>C: GET CHALLENGE
    C-->>D: 8 random bytes
    D->>C: EXTERNAL AUTHENTICATE 81, answer computed from the PIN
    alt 9000
        D->>C: MSE, choose the key
        D->>C: PSO with the padded DigestInfo
        C-->>D: Signature
        Note over D: Verify it against the certificate
    else 6300
        C-->>D: Wrong PIN, no attempt count given
    else 63Cx or 6983
        C-->>D: Wrong PIN with a count, or blocked
    else No answer or anything else
        D-->>S: Outcome unknown, stop
    end
    D->>C: Power off or reset, this ends the login
```

Three details matter:

- **`6300` has no count.** The app says that the PIN is wrong and does not invent a number of remaining attempts.
- **The login must end with the session.** The token stays logged in while it has power, and another program could use the key. Every
  session therefore ends with a power-off or a reset. One session gives one signature.
- **Extended APDUs.** The signature command is longer than a short APDU. The Android driver refuses a reader without support for it.

### Android: a token that says it is still active

Some tokens accept the USB power-off command and still report an active card. The app must not assume that the login ended.

```mermaid
sequenceDiagram
    autonumber
    participant A as CcidTransport
    participant U as Token over USB
    A->>U: IccPowerOff
    U-->>A: Accepted, slot status
    alt Slot is no longer active
        Note over A: Login ended
    else Slot still says active
        A->>U: IccPowerOn, a cold reset
        U-->>A: ATR
        alt Same ATR as before
            A->>U: IccPowerOff
            Note over A: The reset ended the login
        else Other ATR or no answer
            Note over A: Report that the power-off was not confirmed,<br/>log reader.power-off.unconfirmed
        end
    end
```

**Tested on real devices:** COS `40 08 18` signed PDFs on macOS, Windows (also Windows 7), Linux, iPhone and Android. For the MPass login see
[browser integration](browser.md#mpass-login).
COS `40 30 18` signed a PDF on macOS. On Windows and Linux it is simulated only. Current evidence: [ePass2003](../epass2003.md).

## SafeNet IDPrime

Native driver for the IDPrime 930, 930 Plus and 940 profiles, sold as eToken Fusion and some 5110 models. There is no
secure messaging: the PIN goes in clear over the local USB connection. That is why this driver works with local readers only.

```mermaid
sequenceDiagram
    autonumber
    participant S as SigningService
    participant D as IDPrime driver
    participant C as Token
    D->>C: SELECT the application
    D->>C: Read containers, key map and certificates
    C-->>D: Certificates, key and PIN role of each
    S->>D: Sign with this exact certificate
    Note over S,D: Approval and PIN are asked here
    D->>C: Read the containers again, compare the identity
    D->>C: VERIFY, user PIN 11 or signature PIN 83
    alt 9000
        D->>C: MSE, choose key and algorithm
        D->>C: PSO HASH with the digest
        C-->>D: Digest echo, must match
        D->>C: PSO SIGN
        C-->>D: Signature
        Note over D: Verify it against the certificate
    else 63Cx or 6983
        C-->>D: Wrong PIN with a count, or blocked
    else No answer or anything else
        D-->>S: Outcome unknown, stop
    end
    D->>C: Power off or reset
```

- The user PIN and the signature PIN are different roles. The app names the one it needs and never tries one in place of the other.
- Documents are signed with SHA-256 only. SHA-1 exists for one case, the [MPass login](browser.md#mpass-login), and only on the 940 profile.
- On a T=0 reader the driver sends short commands without `Le` and fetches the answer with GET RESPONSE after `61xx`. A command is never replayed.

**Tested on real devices:** a Fusion token signed PDFs on macOS, Windows and Linux. The owner confirmed Windows 7, iPhone and Android. See
[SafeNet](../safenet.md).

### The optional installed client

The original eToken 5110 (Java card) has no native driver. On a desktop, a person who has the vendor's SafeNet client can allow the app to use its
PKCS#11 library. It is off by default and never a silent fallback.

```mermaid
sequenceDiagram
    autonumber
    actor P as Person
    participant A as App
    participant L as Vendor PKCS#11 library
    participant C as Token
    P->>A: Enable the installed client in the settings
    A->>A: Accept only known library paths, then load
    A->>L: Initialize, find the slot of this exact reader
    L->>C: Vendor's own protocol
    A->>L: Read the certificate and its key ID, open session
    Note over A: Reader, serial and certificate must match the choice
    P-->>A: Approve this one document, enter the PIN
    A->>L: C_Login, one time
    A->>L: C_SignInit, C_Sign
    L-->>A: Signature
    A->>L: C_Logout, close, finalize
    Note over A: Verify the signature against the certificate
```

If the library is already initialized or the token already logged in by someone else, the app stops. It must own the login to be able to end it.

## CryptoMate64

ACS CryptoMate64 v2 is recognized by its ATR. There is no native driver. Signing goes through an installed ACS client with the same flow as above, with its own switch,
desktop only. **No physical CryptoMate64 and no ACS client has been tested.** See [CryptoMate64](../cryptomate64.md).

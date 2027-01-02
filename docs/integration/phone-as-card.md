# Phone as the card of a computer

Part of the [integration guide](../18-integration-guide.md). A computer without a reader can use the card at a paired phone. The computer
builds the document, the phone signs one digest. **The PIN exists only on the phone.** The contract with all message formats is
[phone-signer.md](../../spec/phone-signer.md).

| | Computer | Phone |
|---|---|---|
| Who | macOS, Windows, GNOME, Windows 7 to 8.1 | iPhone, Android |
| Bluetooth LE role | Central: looks for phones while "Phone" is chosen or a pairing code is shown | Peripheral: advertises only while the app is on screen |
| Holds | Its long-term key, the phones, the certificate last announced | Its long-term key, the computers |
| Does | Document, timestamp, file | Approval, PIN, card over NFC or USB, or a USB token |

The Bluetooth advertisement is the same for every phone and names nobody. System Bluetooth pairing is not used. Our own encryption runs above
the link, so the radio is only a pipe for records.

For a Romanian CEI, update both apps. Select the card on the phone and choose **Phone** on the computer.
The phone asks for the signing PIN and, for NFC, the CAN if needed. The desktop builds a PDF or plain
XAdES without a timestamp. MCP can request a PDF through the desktop review. The MoldSign bridge
continues to exclude CEI. [Protocol and compatibility](../../spec/phone-signer.md#romanian-cei-document-signing)

## Pairing

```mermaid
sequenceDiagram
    autonumber
    actor O as Owner
    participant C as Computer
    participant P as Phone app
    C->>O: Show a QR code: public key, one-time secret, name
    Note over C: Valid for 300 seconds and one pairing
    O->>P: Scan it and accept this computer
    P-->>C: Advertise, the computer connects
    C->>P: Pairing offer: fresh key and a commitment to a nonce
    P->>C: Pairing answer: fresh key, own identity encrypted
    Note over C,P: Both derive the channel keys, bound to the scanned secret
    C->>O: Show six digits and the phone's name
    C->>P: pair
    P->>O: Ask for the six digits
    loop At most three tries
        O->>P: Type the digits
        P->>C: pairCode
        C-->>P: failure wrongCode if they are wrong
    end
    C->>P: paired, with the nonce
    Note over P: Check the nonce against the commitment<br/>and the digits it yields, then store the computer
    P->>C: paired
    Note over C: Store the phone
    C->>P: hello
    P->>C: identity: the certificate it signs with
```

The QR code proves which computer the phone talks to. The digits prove that the person at the phone also sees that computer's screen. The
commitment stops a computer from choosing the digits afterwards. After three wrong codes, or if the link breaks once the digits were
shown, a new QR code is needed.

Forgetting the last paired device also deletes the long-term key, so a later pairing starts fresh.

## Session and signature

```mermaid
sequenceDiagram
    autonumber
    actor O as Owner
    participant C as Computer
    participant P as Phone app
    participant K as Card or token
    C->>P: Session offer: fresh key, computer ID encrypted
    P->>C: Session answer, or reject for an unknown computer
    Note over C,P: AES-256-GCM, one key per direction, counted records
    C->>P: hello
    Note over P: Only now is the computer proven.<br/>Before this the phone shows nothing
    P->>C: identity: name, certificate, kind of token
    O->>C: Sign these documents
    C->>C: Build the document around that certificate
    C->>P: sign: DigestInfo, document names, site, certificate hash
    Note over P: Check the digest form and the certificate
    P->>C: progress waitingForApproval
    P->>O: Computer, site and all document names
    O->>P: Approve and enter the PIN, once per batch
    P->>C: progress waitingForCard
    P->>K: Compare the certificate, PIN once, sign
    P->>C: progress signing
    K-->>P: Signature
    P->>P: Verify it against the certificate
    P->>C: signature and certificate
    C->>C: Same certificate and valid signature?
    Note over C: Timestamp if required and save the file
```

One approval and one PIN entry cover a batch. Each request still needs the card once. The phone forgets the batch after any failure, after
300 seconds without a signature, and when the app leaves the screen.

### When it fails

```mermaid
sequenceDiagram
    autonumber
    participant C as Computer
    participant P as Phone app
    C->>P: sign
    alt The owner refuses, or the phone cannot sign
        P-->>C: failure with a code
        Note over C: Show it, write no file
    else The computer withdraws
        C->>P: cancel
        Note over P: Stops if the card was not reached yet
    else The link breaks
        C-xP: No answer
        Note over C: connectionLost. The card may have signed,<br/>so nothing is repeated
    end
```

| Code | Meaning |
|---|---|
| `declined`, `cancelled` | The owner refused or gave up, or the request was withdrawn |
| `busy` | The phone is in another operation |
| `noCard`, `cardChanged` | No card is chosen on the phone, or not the one the computer asked for |
| `wrongPIN`, `pinBlocked` | From the card. `attemptsLeft` is left out when a token gives no count |
| `cardError`, `connectionLost` | The card or the link failed. The outcome can be unknown |
| `invalidRequest`, `unsupported` | The digest form, a limit or the version is not accepted |

Timeouts: handshake 10 seconds, each try of the digits 120 seconds, one request 180 seconds.

## With a browser or an agent

While "Phone" is chosen, the [browser bridge](browser.md) lists only the phone's card and the phone shows the site's address. The computer asks
for no consent and no PIN. For an [agent's request](entry-points.md#agents-over-mcp) the computer still shows the PDF first, because
the phone never sees the document.

A USB token connected to the phone can answer too. A SafeNet token signs SHA-256, and SHA-1 only for one document from exactly `https://mpass.gov.md`.

The same channel can bring a saved card picture from the phone to the computer. That is a separate request with its own approval. It uses no PIN and no card.

## State of testing

The protocol is tested in every core against shared [vectors](../../spec/vectors/phone-signer.json) and with a fake radio. On real devices, an Android 14 phone
paired with a Mac and signed a document and a website request over NFC. Not yet run on Android: a USB reader at the phone, Android 11, a Huawei phone. The current list is
in the [Android README](../../android/README.md) and [PLAN.md](../../PLAN.md), phase PS.

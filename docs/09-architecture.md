# 09 — Cross-Platform Architecture

How the reverse-engineered core (docs 01–05) becomes native apps. The plan and status
live in [`../PLAN.md`](../PLAN.md); this document is the **contract** every port follows.

## 1. Layers

```
┌──────────────────────────────────────────────────────────────────────────┐
│ UI          SwiftUI (macOS menu bar + window, iOS) · Compose · WinUI 3   │
├──────────────────────────────────────────────────────────────────────────┤
│ App services  SigningService · ReaderMonitor · PinVault · BridgeHost ·   │
│               ActivityLog            (platform code, same responsibilities)│
├──────────────────────────────────────────────────────────────────────────┤
│ Core          CosmoXCard · SecureChannel · Crypto(AES/CMAC/ISO9797) ·     │
│               PAdES · XAdES · TrustServices(TSA/OCSP/CRL) · Validator ·   │
│               BridgeProtocol (routes, DTOs, origin policy)                │
├──────────────────────────────────────────────────────────────────────────┤
│ CardTransport PC/SC (macOS) · TKSmartCard (iOS/macOS) · USB-CCID         │
│               (Android) · WinSCard (Windows) · Core NFC (iOS)            │
└──────────────────────────────────────────────────────────────────────────┘
```

Rules:

* **Core has no UI, no platform credential store, no process spawning.** Network goes through
  `TrustServices`, a **minimal plain-HTTP/1.1 client** (Swift: `NWConnection`; Kotlin: `Socket`;
  C#: `TcpClient` or `HttpClient` without HSTS). Do **not** use URLSession for the PKI endpoints: it
  HSTS-upgrades `http://tsp.pki.gov.md` to https, where the TSA drops the connection. Bypass the system proxy, as `curl` did (X-08).
* **Core is synchronous** today (it mirrors the proven Swift code). Callers run it off the UI
  thread. Async APIs are X-04.
* **One card operation at a time.** `SigningService` owns a process-wide lock. UI and bridge
  requests queue behind it, because two interleaved secure-messaging sessions desync the SSC (`6988`).
* **Swift is the reference.** Kotlin and C# ports are line-by-line translations first and
  idiomatic second. Any behavior change lands in Swift first, then gets a vector in
  `spec/vectors/`, then gets ported.

## 2. Module map per language

| Concern | Swift (`swift/MoldSignKit/Sources/MoldSignKit`) | Kotlin (`android/core`) | C# (`windows/src/MoldSign.Core`) |
|---|---|---|---|
| Transport | `CardTransport`, `PCSCTransport`, `TKSmartCardTransport` | `ApduTransport`; `android/transport-usb`: `CcidTransport` | `ICardTransport`, `WinSCardTransport` |
| Card driver | `CosmoXCard`, `EPass2003Card`, `IDPrimeCard` | `CosmoXCard`, `EPass2003Card`, `IDPrimeCard` | `CosmoXCard`, `EPass2003Card`, `IDPrimeCard` |
| Secure messaging | `SecureChannel` | `SecureChannel` | `SecureChannel` |
| Primitives | `AES` (+ `CPCSC` C shim) | `Aes` (javax.crypto) + `Cmac` | `AesPrimitives` (System.Security.Cryptography) + `Cmac` |
| PAdES | `PAdESSigner` | `PadesSigner` (AND-01) | `PadesSigner` (WIN-01) |
| XAdES | `XAdESSigner` | `XadesSigner` (AND-01) | `XadesSigner` (WIN-01) |
| TSA/OCSP/CRL | `TrustServices` | `TrustServices` | `TrustServices` |
| Validation | `Validator` | `Validator` | `Validator` |
| Bridge | `MoldSignServer` + `BridgeOriginPolicy` | `BridgeServer` | `BridgeServer` (Kestrel) |
| Facade | `SigningService` | `SigningService` | `SigningService` |
| Reader-only CLI | `esemnbun` (macOS and Linux, [contract](../spec/cli.md)) | — | `MoldSign.Cli` (Windows) |
| Desktop MCP | `apple/Apps/macOS/Automation` and `linux/Sources/MoldSignGnome/Infrastructure/MCP` | — | `windows/src/MoldSign.Desktop/Mcp` |
| Apps | `apple/eSemnBun.xcodeproj` → `Apps/{Shared,macOS,iOS}`; `linux/` GNOME (GTK4/libadwaita C API) | `android/app` | `windows/src/MoldSign.App` |
| Linux backends | `MOLDSIGN_PORTABLE`: OpenSSL (AES/CMAC/SHA/RSA/TLS), POSIX sockets, pcsc-lite | — | — |

## 3. Contracts

### 3.1 CardTransport

Raw APDU in → raw response **including SW1 SW2** out. No GET RESPONSE handling, because `CosmoXCard`
loops on `61xx` itself.

```swift
public protocol CardTransport: AnyObject {
    var readerName: String { get }
    func transmit(_ apdu: Data) throws -> Data
    func disconnect()
}
```
```kotlin
interface ApduTransport : java.io.Closeable {
    val readerName: String
    fun transmit(apdu: ByteArray): ByteArray
}
```
```csharp
public interface ICardTransport : IDisposable {
    string ReaderName { get; }
    byte[] Transmit(byte[] apdu);
}
```

Platform notes:

* **PC/SC (macOS, Windows):** share mode SHARED, protocols T0|T1, transmit with T=1 PCI.
  `SCardReconnect(SCARD_RESET_CARD)` on connect is documented as required (docs/01). It needs
  on-device verification before it becomes the default (MAC-12).
* **CryptoTokenKit (iOS, macOS alt):** `TKSmartCardSlotManager.default` → `slot(named:)` →
  `makeSmartCard()` → `beginSession` → `transmit(_:reply:)` (returns data + SW). On macOS the
  app needs the `com.apple.security.smartcard` entitlement, or `default` is nil. On iOS it is always
  available; USB CCID readers work via USB-C and the Lightning camera adapters (IOS-01).
* **Android USB CCID:** claim the CCID interface (class `0x0B`), bulk OUT/IN + interrupt IN.
  `PC_to_RDR_IccPowerOn` (0x62) → ATR; `PC_to_RDR_XfrBlock` (0x6F) per APDU at short/extended-APDU level, or per
  T=1 block at TPDU level (the miniLector POCKET EVO: `PC_to_RDR_SetParameters` 0x61 first, then host-side T=1
  framing, chaining and WTX, see `T1.kt`); `RDR_to_PC_NotifySlotChange`
  (0x50) on the interrupt endpoint for card insert/remove. Sequence numbers wrap at 255.
* **Android NFC (AND-09):** foreground reader mode (`NfcAdapter`) plus one `IsoDep` connection
  for the whole batch. Shared consent/PIN collection happens first; exact certificate binding precedes
  authentication and VERIFY. Reader/NFC identities share the existing biometric vault account.
  Physical PAdES-T and timestamp integrity verified on the tested Android/card combination.
  See [the Android NFC guide](17-android-nfc.md).
* **iOS NFC (IOS-09):** foreground Core NFC `NFCTagReaderSession` + `NFCISO7816Transport`,
  explicitly selected alongside the physical reader in Sign. The shared PIN coordinator runs first;
  public certificate reading and signing share one NFC session, with identity binding before VERIFY.
  Physical probe signing is verified; app acceptance remains pending. See [the NFC guide](16-ios-nfc.md).

### 3.1b Several cards, card changes (all ports)

* **Several eID cards can be connected at once** (one per reader). Every card operation names its reader;
  `listCards()` = every reader holding a card + its PIN-less certificate; `reader(forCertificateSHA1:)` routes a
  signature to the card that holds a given certificate. The bridge's `/certificates` lists **all** cards.
* **Identity guard before VERIFY (mandatory).** Read the card's certificate first and compare its SHA-1 with
  the card the PIN / consent / selection is for. Mismatch → `cardChanged`, **before** the PIN goes out. A stored
  PIN looked up for a displayed card must never reach a different (swapped) card, because it would burn a retry
  there. Order: SELECT MF → ADF → read EF 0001 → compare → SELECT ADF → VERIFY → MSE → INTERNAL AUTHENTICATE.
* **Card-change detection.** Each inserted card gets a generation per reader. Apple: slot-state KVO plus the
  `TKSmartCard.valid` flag of the inserted card (drops on removal even when the state changes coalesce).
  Linux/Windows PC/SC: the event counter in the upper 16 bits of `dwEventState` plus presence transitions.
  A new generation drops the cached certificate and re-reads it.
* **Names for display** are decoded DirectoryStrings (UTF8/BMP/Teletex…): "Mîndru", never `M\C3\AEndru`. The
  `\XX` escapes are only for the XAdES `X509IssuerName` (vendor byte-exactness).

### 3.2 CosmoXCard (identical flow in every port)

```
authenticate():   SELECT IAS AID → SELECT MF → read D003 (serial) → read D004 (seed)
                  → Kenc/Kmac = SHA256(seed‖serial‖MK‖0000000{2,3})
                  → MSE SET 0022C1A4… → GET CHALLENGE → EXTERNAL AUTH (96 B)
                  → verify CMAC, decrypt → K_ICC → sessENC/sessMAC, SSC
selectMF()        SM
selectGenericADF() SM, P2=04, Le=00
readCertificate() SELECT MF → ADF → EF 0001, READ BINARY 128-byte chunks, full X.509 (outer SEQ)
verifyPIN(pin)    SM VERIFY ref 03; 63Cx → wrongPin(remaining x); 6983 → pinBlocked
sign(digestInfo)  SM MSE SET 41A4 800102840181 → INTERNAL AUTHENTICATE → 512-byte RSA-4096
```

The golden bytes are in `spec/vectors/card-crypto.json`. Every port's unit tests load that file
(relative path from the repo root) and must pass all cases.

### 3.2a Romanian CEI (Phase RO)

`CardCountry` is a property of a certificate, not a setting: each core recognises the card from its
own evidence (answer to reset, a read-only probe in a reader, historical bytes and EF.CardAccess over
NFC; [contract](../spec/country-profiles.md)) and the ordinary signing calls serve it.
The Swift apps use the separate `RomanianCEICard` driver behind `SigningCredential.cei`. macOS and GNOME
use PC/SC. iPhone USB retains `TKSmartCardTransport`; NFC uses the existing Core NFC transport behind
`PACE` and `PACESecureTransport`, one authenticated channel per presentation (`RomanianCEISession`)
that serves every document of a batch. `CEICrypto` delegates EC point operations, AES/CMAC and hashes
to OpenSSL; APDU/state-machine code is original Swift. Apple pins the binary primitive provider;
Linux uses its existing OpenSSL 3 dependency.

RO signing requires exact certificate binding before each signing-PIN VERIFY (six to twelve
characters). The standard flow signs a batch with one PIN entry, asks the CAN only over NFC and keeps
it with the saved card, and writes ECDSA P-384/SHA-384 signatures without a timestamp: PAdES, or
plain XAdES with `ecdsa-sha384`. The key is chosen and asked to sign with the commands other programs
send to real cards, one form after another (spec/country-profiles.md, "What the card is sent"). The signature carries the CEI authorities, never the MD chain, and the validator
trusts a CEI signer only through the two bundled CEI authorities. The saved PIN uses the same vault
account as a Moldovan card (the signing certificate's SHA-1). There is no remote signing, bridge
listing or PIN-management path for a CEI. The PDF update machinery is shared; CMS/credential policy
is separate. Validation handles RSA/SHA-256 and EC/SHA-384 per signer, whichever card is selected.

On Apple and GNOME, `RomanianCEIImages` uses a separate CAN/PACE session for the portrait
and handwritten signature. It checks the SOD and reads the signing certificate on the same
connection. The PDF editor binds an optional image to the selected file. The signer checks
the certificate hash before VERIFY. See [CEI images](18-romanian-cei.md#portrait-and-handwritten-signature).

Android uses `RomanianCEI` with IsoDep and CCID. WinUI uses `RomanianCEICard` and the
exclusive PC/SC image reader. Kotlin and C# share the same data-group limits and certificate
binding policy as Swift. Their PACE sessions use Bouncy Castle curve arithmetic and the native
cores' existing AES/CMAC primitives. No platform has a country setting or a separate Romanian
screen: each core recognises the card ([contract](../spec/country-profiles.md)) and the ordinary
signing calls serve it.

The Apple in-app browser has a separate experimental HUB MAI action for RO. `RomanianHUB` validates the
USB authentication identity against MAI authorities, then uses a dedicated TLS client with Apple
server trust. A single card operation signs the TLS transcript after the four-digit PIN approval.
Only a direct HTTPS redirect to the main HUB can return to WebKit. See [HUB MAI login](18-romanian-cei.md#hub-mai-login).

Windows WinUI has an independent C# contact driver and baseline PDF signing. GNOME routes the selected
reader through the Swift service. The [implementation and evidence](18-romanian-cei.md),
[country-profile contract](../spec/country-profiles.md) and RO-01…RO-17 in PLAN.md track the
experimental paths and physical acceptance. See the [Apple parity plan](20-romanian-cei-apple.md).

### 3.2b PIN change (identical flow in every port; PLAN phase PIN)

The card holds four secrets of eight bytes: `03` the main PIN under the MF (the one `verifyPIN` uses, "the PIN" in
the apps), `04` the PUK, `0A` the signature PIN in the eSIGN application `E828BD080FA000000167455349474E` and `0B`
the encryption PIN in the Generic ADF. The vendor software keeps the three PINs equal, so a change replaces all three.

```
readPINStatus()   SELECT MF → GET DATA 00CB3FFF (4D 08 70 06 BF81 <id> 02 A0 80) for 03 and 04
                  → triesLeft/maxTries of the PIN, and of the PUK. Spends no try
changePIN(current, new, expectedCertificate?)
                  1. both PINs checked first: current = 8 characters, new = 8 digits, different
                  2. certificate read and compared (3.1b) → readPINStatus, stop when the main PIN is blocked
                  3. SELECT Generic ADF → VERIFY 03 current          (the only place a wrong PIN costs a try)
                  4. for 0A (eSIGN), 0B (Generic ADF), 03 (MF), the vendor driver's order:
                       select its home → CHANGE REFERENCE DATA 0024 00 (id|80) current‖new → VERIFY new
                  5. readPINStatus again → the counters shown after the change
```

The apps bind the dialog to the selected reader, card insertion and certificate. A changed selection,
removal or reinsertion invalidates the form. The service checks the local reader before authentication,
and the card driver checks the transport again before a change. The app verifies the complete certificate
before sending a PIN. Production support covers PC/SC, CryptoTokenKit reader slots and Android USB CCID.
Saved PINs keep their existing account IDs.

Nothing is repeated. Each failure says how far the change got (`changed`), so the app can tell which PIN signs now:

| Case | Trigger | Meaning |
|---|---|---|
| `wrongPIN(remaining)` | `63Cx` at step 3 | nothing changed |
| `blocked(at, changed)` | counter at zero, `6983`/`6984` | the change stopped at that PIN |
| `differentPIN(at, remaining, changed)` | `63Cx` on a CHANGE | that PIN is neither the current nor the new one |
| `refused(at, status, changed)` | any other status | the card said no |
| `outcomeUnknown(at, changed)` | no answer to a CHANGE | that PIN may be either one |
| `stopped(before, changed)` | failure between two changes | the PIN `before` was not touched |

A CHANGE answered `63Cx` with at least two tries left is followed by one VERIFY of the new PIN: success means an
earlier run already changed it, and the run goes on. So running the same change again, with the same two PINs,
finishes one that stopped half-way. The port also carries the presentation rules (`PINChangeMessage`: what to tell
the holder, and which PIN signs now) and `SavedPINAction` (`keep`, `replace` once the main PIN is the new one,
`delete` when it is no longer known which PIN signs), so every app says and does the same.

Apps offer the change only for a card in a reader of the device, in a sheet with the current PIN, the new one and
its repetition. A saved PIN is replaced only when the card already had one. The change is not reachable through the
bridge, the MCP server, the unattended Linux service, the phone-signer link, Shortcuts, NFC or a paired phone's card. The golden bytes for the
commands are in `spec/vectors/card-crypto.json` (`pin_status`, `pin_change`, the `sm.wrap` cases with INS 24 and CB).

**Real-card evidence.** The owner confirmed a successful change in MoldSign 2.4.12 and subsequent use of
the new PIN in eSemnBun. The seven PIN operations and references matched the sequence above. MoldSign
issued extra SELECT and GET DATA calls between the first verification and the first change, and read
data before the final verification. eSemnBun reads the final counters afterwards. The metadata capture
does not identify the selected files, data objects or protected response contents. The vector specifies
eSemnBun's full sequence. Only the PIN operation order was confirmed against the vendor.

The owner confirmed successful eSemnBun real-card acceptance on 2026-12-27. PUK unblocking is out of scope.

### 3.2c Native USB signing tokens

The exact STISC [ePass2003 AES/TDEA profiles](epass2003.md) and supported
[SafeNet IDPrime profiles](safenet.md) are stable native signing paths in Swift, Kotlin and C#.
Applications pass a separate stable **USB tokens** preference, enabled by default. When its key is
absent, migrate an earlier explicit native-token off choice to off; do not override it during promotion.
The native API and CLI default to enabled, independently of experimental recognition. The CLI
selectors `--epass2003` and `--safenet` require no experimental flag; the compatibility flag is still
accepted. Installed SafeNet/ACS clients keep separate explicit gates and are never fallback
providers for a failed native operation. Unrecognized profiles and unknown roles remain unsupported.
A recognized token family with an unsupported or disabled profile must stop before eID authentication,
certificate selection or travel-document access. This rule also applies to direct reader APIs. A missing
ATR on an NFC transport does not by itself identify a USB token. The explicit read-only diagnostic
probe has its own allow-list.

Each native identity binds the exact certificate DER to public key metadata, profile and PIN role.
The live session validates that binding before using a PIN. ePass2003 uses its user role; IDPrime
distinguishes user and dedicated signature roles. Token PINs can be saved through the platform vault
under the separate accounts in §3.5. A saved credential does not bypass consent or change the
one-attempt authentication rule. Every returned signature is verified against the selected certificate.
An authentication refusal or unknown outcome invalidates the exact saved credential and stops the
operation; the app never retries it with another PIN, role or provider.

Browser token requests require local native approval before saved-PIN lookup, with no website-trust
or portal PIN-session shortcut. Dedicated signature PINs keep one document per approval and fresh
protected lookup per item. Installed clients have separate opt-in accounts and require a fresh approval and protected lookup or manual entry per item. Existing
user-PIN batch behavior stays bound to the approved identity and ends on any token failure.

DeviceProbe reports `token-signing supported` for the exact native profiles; this describes the
available driver, not a tested login or eligible certificate. User-PIN changes for ePass2003
(both COS versions) and IDPrime md940 are implemented in every core under the owner's validation override. The owner
confirmed real changes on COS `40 08 18` and md940, not yet on COS `40 30 18`: see [token PIN change](../spec/token-pin-change.md). The secondary **How to change the PIN** help under selected-device options and USB token settings
explains the issuer-managed procedure. It cannot access a PIN, launch a provider or authorize a change.
After an external change, remove affected saved entries on each device through the existing confirmation
flow. Never infer that two roles share a PIN or that the old value is safe to try. The eID change procedure
is separate. See the [PIN-change feasibility report](reports/token-pin-change-feasibility-2026-12-29.md).

### 3.3 Error taxonomy (UI copy keys in parentheses)

| Case | Trigger | UI behavior |
|---|---|---|
| `noReader` | no PC/SC reader, no slot, no USB device | "Conectează cititorul" (`error.noReader`) |
| `noCard` | reader empty / connect fails | "Introdu cardul" (`error.noCard`) |
| `wrongPin(remaining)` | `63Cx` | delete stored PIN, show remaining, **never auto-retry** |
| `pinBlocked` | `6983` | stop, explain PUK/unblock at CEV |
| `cardStateStuck` | `6985` | During mutual authentication: one power cycle by the reader and one more attempt (`CardRecovery`, spec/diagnostics.md §3). Otherwise and after that: "Scoate și reintrodu cardul". No further retry |
| `smOutOfSync` | `6988` / MAC failure | the same single recovery during mutual authentication; otherwise drop the session |
| `network(service)` | TSA/OCSP/CRL failure | retry button; PAdES-B fallback is **not** offered (portal requires T) |
| `format(message)` | PDF/XML parse errors | show file name + message; the fixed `PDFSigningFailure` sentences (encrypted, damaged, stamp picture) are shown in the app's language |
| `cancelled` | user dismissed PIN/consent | silent |

### 3.4 SigningService (app-facing facade)

```
readerState: stream<ReaderState>      // noReader | empty(reader) | card(reader, holder?) | busy | error
certificate(): CertificateSummary     // CN, issuer, validity, serial, sha1 — no PIN
signPDF(input, output, consent) → SignResult
signXAdES(files, format BES|T|C, type detached|enveloping, output, consent) → SignResult
verify(file, detachedDocs?) → [Report]
progress: stream<Step>                // connecting, authenticating, readingCertificate,
                                      // verifyingPin, signing, timestamping, revocation, writing, done
```

`consent` is a callback that returns either a PIN or *cancelled*. It is the single place where
the platform shows UI (PIN sheet, protected lookup or confirmation for the stored PIN, or the bridge consent sheet).

### 3.5 PinVault

* eID PINs keep their existing **certificate SHA-1** account. Reader and NFC share that exact key.
  A deduplicated eID certificate list supplies NFC selection.
  The scanned certificate DER must match before VERIFY. Deleting the PIN affects both methods.
* Native token accounts are `token-v1:<epass2003|idprime>:<user|signature>:<lowercase full SHA256 DER>`.
  They never enter the eID/NFC directory. Public token certificate/family/role metadata is separate
  from protected PIN values; exact live certificate, profile, key and role validation precedes use.
  User and signature roles never reuse each other's account, including on a possibly linked token.
* Desktop providers use distinct credential families for SAC MPass, SafeNet Client and CryptoMate Client.
  An MPass approval can only access its own provider account. Native PDF and signature PINs are separate.
  The app offers saving on manual entry. A verified signature for the same operation and certificate
  is required to commit that choice. Each new challenge requires consent and manual entry or a
  protected lookup. The service binds the
  local MD 940 identity and installed provider before and after consent, invalidates outstanding
  approvals when either USB preference changes, and verifies the signature against the selected
  certificate. See the [browser acceptance report](reports/token-web-login-acceptance-plan-2026-12-29.md).
* `save(pin, credentialId)`, `load(credentialId, reason) → pin?` under the platform gate, `delete(credentialId)`.
  **Remember PIN** during signing persists only after the selected certificate verifies the signature.
  An explicit selected-device **Save PIN** action may store a double-confirmed entry through the
  existing vault/authentication policy without contacting the device. It is unverified until first use;
  that first use still requires the exact live binding, consent and one authentication attempt.
* Rejecting, blocking or losing a trustworthy authentication result invalidates that exact token
  account without retry. Failed deletion must not allow reuse. Saved token entries remain removable
  while disconnected. Never persist a PIN unencrypted or log its value.

| Platform | Storage | Gate |
|---|---|---|
| macOS | Data Protection Keychain generic password, `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` | `SecAccessControl(.userPresence)` on the item. Authenticate for each PIN or legacy access lookup. A saved document copy supports timed unlock. |
| iOS | Keychain + `SecAccessControl(.userPresence)` | `LAContext` (Face ID / Touch ID, passcode fallback) |
| Android | AES-GCM key in Android Keystore (`setUserAuthenticationRequired(true)`), ciphertext in DataStore | `BiometricPrompt` with `CryptoObject` |
| Windows | `PasswordVault` (Credential Locker) | `UserConsentVerifier.RequestVerificationAsync` before read |
| Windows 7–8.1 compatibility | DPAPI-sealed credential | Existing explicit confirmation policy |
| Linux | Secret Service | Existing local confirmation; the desktop keyring controls access to its collection |

#### Saved cards on iOS and macOS

The app registers the public signing certificate locally after a successful signature, explicit NFC
identification or a requested read of the photo and details with a matching certificate. Registration
is independent of saving a PIN or document copy. Signing never reads the portrait or document fields.
The [iPhone viewer](16-ios-nfc.md#card-photo-and-details-on-iphone-december-2026-review) tries to read
the public certificate on the same NFC tag only after checking the travel document.

`SavedCardIdentityStore` keeps public DER in `registeredCardCertificates.v2` independently of PINs.
On upgrade, import a valid entry from `savedPINCardCertificates` only when its PIN or another matching
Keychain item still exists. An old certificate alone cannot restore a forgotten card. A failed lookup
leaves the original entry intact. Opening Saved cards retries these metadata lookups without
prompting for a PIN or changing the selected signer. `CardRecord` combines registrations with the existing Keychain indexes
without unlocking or moving PINs, Mac access details, Mac previews or protected iPhone copies. Older
accounts without a public certificate remain manageable.

On iPhone and iPad, each protected copy appears in Saved cards even without a certificate. The v1
copy account is the SHA-256 digest of the signing certificate. A v2 account identifies the document.
Upgrades preserve both account formats and reuse confirmed links. Unlocking a v1 copy can recover the
certificate link for a v2 copy of the exact same document. A verified read of that document can also add
the certificate digest to its device-only index entry. A name or holder identifier alone cannot establish
a link. Deleting a PIN preserves the registration.
**Forget card** removes that card's entry from both preference keys and deletes its linked items locally.
It clears the card's in-memory browser PIN, remote signing batch and stamp choices. A Mac also clears
the corresponding cached certificate from each paired phone without unpairing it. An inserted or live
card can still identify itself for a future operation. Signed documents, their history and exported files stay intact.

On macOS, the app can save two Data Protection Keychain items per card. Each service uses the
signing certificate account for lookup. A separate device-only index per service stores just those account
identifiers. Settings can therefore list and remove items on disconnected cards without opening them.
Debug builds use development services and need a provisioned app identity for real Keychain tests.

* Saving a signing PIN from Card performs no card operation. A rejected PIN is removed, and a failed removal
  blocks reuse of that saved PIN until it is deleted or replaced.
* A saved copy contains the displayed document fields and original portrait from a chip read on the Mac
  or from a copy the user explicitly sent from a paired iPhone.
  The versioned record is limited to 263,168 bytes before Base64 encoding. It excludes raw data groups
  and the scanned image of the back. **Read from chip** can reuse the document number, birth date and
  expiry date from the authenticated copy for that exact card. **Preview** never starts a chip read.

Some earlier review builds stored the three fields separately. The app can still unlock that record
to read the same card. It never saves the photo automatically or writes a new three-field record.
After a successful authenticated preview or save with the matching certificate and valid fields, the app
removes any duplicate record for that card. If cleanup fails, the next authenticated open can retry.
**Delete saved details** removes a standalone record. **Delete saved copy** also removes any such
record for the same card. Both actions preserve its signing PIN.

The copy and any older access record carry a SHA-256 digest of the signing certificate. In reader mode, after local authentication
the app rechecks the selected reader, insertion generation, exact certificate and vault revision before use.
Restoring a copy skips the travel document session and makes no new claim about chip integrity or freshness.
Signing still requires the normal card, certificate and PIN checks.

A local unlock covers the available saved photos and details. iPhone and iPad read their saved copies
with one authenticated `LAContext` and keep the decoded copies only for the foreground session.
Background, device lock or mode changes discard every copy; late authentication cannot reopen it.
Signing PINs and approval to send a copy to another computer still require their own authentication.
On the Mac, `IdentityUnlockSession` reuses the authenticated `LAContext` across saved copies while each
read still requests its own protected Keychain account and validates its own exact certificate. If the Mac still has a protected
copy but no public certificate, **Settings → Saved cards → Preview** can open that local copy after
authentication. The same local authentication can open another saved copy, but it never establishes that a reader
or paired phone holds a card. Each live presentation still checks the matching certificate and insertion. Removing the card or disconnecting the phone discards the
corresponding decrypted preview. Reconnecting with the same certificate can
reopen the protected Keychain item without a prompt. Reuse never extends the original deadline.
Expiry closes the matching saved preview. Clearing the preview or forgetting the card removes that
card's grant without invalidating other open saved copies. All authorizations end on **Lock now**, a duration change, screen lock, sleep,
user switch or quit. Signing and iPhone transfer approval remain independent of this authorization. Modern Windows shares one Windows Hello confirmation across saved copies within the selected original timeout; it still reads and validates each copy separately. GNOME uses the unlocked Secret Service collection. Android retains its per-operation Keystore authentication and caches only already opened copies until screen lock.

In Phone mode, unlocking a Mac copy requires local authentication and the matching certificate from the
current authenticated session. A cached certificate while reconnecting cannot unlock or display a copy.
An NFC selection on the phone can be remembered, so a match does not establish physical card presence.

The user can separately request a copy from a paired iPhone over the
[encrypted Bluetooth connection](../spec/phone-signer.md). With the app in the foreground, the iPhone
shows the receiving Mac’s name and requires approval and fresh device-owner authentication. Both devices
check that the saved IDNP matches the selected signing certificate. The transferred fields include the
document number, birth date and expiry alongside the other details and portrait. The transfer never
supplies a PIN.
The Mac keeps the result in memory unless the user explicitly saves it in this Mac’s Keychain.

Selecting Phone hides the reader preview while the reader monitor continues to check the insertion and
certificate. Removing the card clears its reader preview. A phone preview ends when the session or selected
certificate changes. Clearing the preview leaves the saved copy in Keychain.
An explicit copy writes one displayed value to this Mac’s pasteboard. Export photo decodes the full image after
the user chooses a destination, rechecks the binding and saves a PNG without source metadata. Clearing the
preview leaves exported files and the clipboard alone.

### 3.6 Bridge (MoldSign Server protocol)

Protocol details: [04-server-replica.md](04-server-replica.md). Additions every platform must implement:

1. **Origin policy (SEC-01)** from `spec/bridge/allowed-origins.properties`. Read *all* values;
   the file has a duplicate `gov` key, and Java keeps only the last one, but `*.gov.md` covers it anyway.
   Convert each value to a regex the way the vendor does (`.` → `\.`, `?` → `.?`, `*` → `.*`) and require a
   full match of the `Origin` header. Accept `moldSign: DesktopSuiteClient` **only when `Origin`
   is absent**. Swift hosts may separately opt into the [legacy native route policy](04-server-replica.md). Reject disallowed browser origins with `403` and no CORS headers.
2. **Consent (SEC-02)** before any operation that touches the private key. `GET /certificates`
   is allowed without consent (it only reads the public certificate).
3. **Loopback only (SEC-03):** bind `127.0.0.1`; cap request bodies (64 MB); one signing at a time.
4. **Private Network Access:** answer preflights with `Access-Control-Allow-Private-Network: true`.
5. TLS identity: `localhost.cts.md` p12, shipped in every app (macOS bundle, Windows app folder, Linux
   `share/moldsign`, Android core jar, D-03); a user-imported copy or `MSIGN_TLS_P12` wins. The vendor suite has only a
   JKS (`sslKeyStore2.jks`), so there is nothing to load from it. Apps refuse to report the bridge as running without HTTPS.
6. **Result polls are long-polls.** Hold `GET …/PKCS11/{session}/…` until the session finishes, then `200`
   with the result, or `400` + header `error: <message>`. Never answer "not ready" with 303: the portal sends
   exactly one GET per document, and browsers stop after 20 redirects. That bug shipped in macOS 0.1.0.
7. Honour `signatureType`: `Embedded` = enveloping XAdES (the portal's Xml/Text contents), `Detached` = detached.

Per-platform hosting:

| Platform | Listener | Lifetime |
|---|---|---|
| macOS | `NWListener` 18480 (http) + 18443 (TLS) | menu-bar agent lifetime |
| iOS | `NWListener` | only while foreground (in-app browser, Split View), R-01 |
| Android | `ServerSocket` / `SSLServerSocket` (PKCS12 `KeyManagerFactory`) | foreground service `connectedDevice` while the reader is attached or the bridge toggle is on |
| Windows | Kestrel (`ListenLocalhost`, `UseHttps(pfx)`) | tray app lifetime |

### Desktop MCP and terminal commands

Each desktop app hosts its own optional [MCP listener](../spec/mcp.md) on `http://127.0.0.1:18481/mcp`. The user selects one folder for visible PDFs and issues a separate token per client. The app checks the token on each request and restricts job status and cancellation to the originating client. Replacing the folder revokes the existing clients.

The read-only `get_pdf_folder` discloses the selected absolute path and size limit to authorized clients. MCP cannot list files, accept arbitrary paths or grant filesystem access. A client with its own local permissions can copy a user-selected attachment under a fresh visible basename, then compare the offline `verify_pdf` digest with the source. For that workflow, pass the original digest as `expected_sha256` to `prepare_signing`. The app compares it with the captured PDF before review. A mismatch stops the request with `PDF_MISMATCH`.

`prepare_signing_batch` accepts one ordered `documents` array of 2–10 PDFs, each with a distinct `filename` and its own optional `expected_sha256` and `stamp`. The 32 MiB limit covers all inputs together. All documents must pass preflight before the app creates one job. One review lets the user preview each PDF and edit each stamp. One approval covers the entire batch.

Review and signing use the same captured bytes. A client can suggest pages and placement. The user can edit or remove the stamp before approving. The app privately uses its selected reader or paired phone. `get_job` and `cancel_job` keep the PIN, certificate, device and PDF contents private.

For batches, the ordered `documents` response replaces the single-file fields. Every item contains `filename` and `input_sha256`. Check each item for `output_filename`, `output_sha256` and any available `output_path` from `get_job`, even on `failed` or `cancelled`. Earlier files can remain signed. Never resubmit the batch automatically.

A signed copy receives a new filename in the same folder. For a completed job, `get_job` can return the absolute `output_path` to the requesting client. Verify the actual signed bytes against `output_sha256` before presenting a local link or file in the session. An unavailable path leaves the completed state, filename and digest intact. Ask the user to check the folder. Never automatically sign again or forward the file.

The native [CLI](../spec/cli.md) is a separate process with no MCP entry point or desktop approval dependency. It supports reader-based signing, file protection, a PIN-free optional card details read and offline PDF/XML verification. Only the Swift CLI also offers `server` for the browser bridge.

### 3.7 ReaderMonitor

| Platform | Mechanism |
|---|---|
| macOS / iOS | KVO on `TKSmartCardSlotManager.default.slotNames`; per slot KVO on `state` (`.empty`, `.probing`, `.validCard`, `.muteCard`, `.missing`) |
| Android | `UsbManager.ACTION_USB_DEVICE_ATTACHED/DETACHED` broadcasts + CCID `NotifySlotChange` / `GetSlotStatus` polling |
| Windows | `DeviceWatcher` on `SmartCardReader.GetDeviceSelector(SmartCardReaderKind.Any)`; `SmartCardReader.CardAdded/CardRemoved` |

On `card present` the monitor triggers a PIN-less `certificate()` read so the UI can greet the
holder by name. Native tokens use their family-specific public discovery rather than CosmoX
authentication. An eID read runs the full mutual auth (it needs SM). Both go through the card lock.

Native token attachment follows the existing desktop reader-monitor, startup and background
preferences. It does not create a new permission or force-open policy. On Android, an OS-selected
USB-device attachment can rescan and show Sign with **Card reader or USB token**, subject to the
existing CCID filter, permission and busy-state handling. It does not sign automatically. iOS has
no automatic-launch contract for an attached token.

## 4. Testing strategy

| Level | What | Where |
|---|---|---|
| Vectors | `spec/vectors/*.json`: KDF, external auth, session keys, SM wrap/unwrap, CMAC, padding, DigestInfo | all three test suites |
| Structural | PDF incremental-update shape, counter-signing, XAdES c14n | Swift today (`apple/Tests`), ported with the formats |
| Network (opt-in) | live TSA token, CRL, OCSP against public MD PKI | `MSIGN_NETWORK_TESTS=1` |
| Interop | iText/BouncyCastle `Probe.java`, JDK XMLDSig `Probe3.java`, portal upload | manual (docs/05, 07) |
| On-device | card sign with a test PIN entered by a human, never stored in the repo | manual checklist per release |

## 5. Why not one shared core?

Considered and rejected for now (D-01):

* **Swift everywhere** (Swift SDK for Android, Swift on Windows): keeps one core, but the Android
  side would need JNI glue and the toolchains are young. Debugging smart-card I/O across FFI is painful.
  The GNOME app and CLI both use the Swift core on Linux, with conditional adapters for the native libraries.
* **Rust core with UniFFI:** one core and good bindings, but it means rewriting the proven
  Swift code and throwing away the reference implementation.
* **Kotlin Multiplatform:** good for Android and iOS, awkward for a native Windows tray app.

The core is ~3.5k lines. Translating it twice, with byte-exact vectors as the gate, costs less than
an FFI layer and keeps every app 100% native. Revisit if the formats grow (ASiC, encryption).

## 6. Replaceable application dependencies

Application code consumes feature-sized ports. Construct platform adapters at composition time; keep fixture
bytes, fictional identities and persistence decisions inside their providers. A new implementation should
satisfy the existing port without requiring controller branches keyed on its concrete type.

| Platform | Boundary | Implementations / composition |
| --- | --- | --- |
| iOS/macOS | `DocumentSigning`, `DocumentVerifying`, `CertificateReading` | Core adapters and demo adapters; `AppModel` selects the active session's ports. |
| iOS/macOS | `DemoServiceProviding`, `DemoDocumentProviding` | Demo card fixtures and isolated files, injected independently of UI orchestration. |
| iOS/macOS | `ActivityStoring` | Preferences and memory stores, consumed by `DocumentLibraryModel`; store changes replace the discovery callback too. |
| Android | `DocumentDataProvider` | `LiveDocumentDataProvider` reads through `DocumentAccess`; `DemoDataProvider` supplies fixed sample bytes. |
| Android | `PreviewDataProvider` | Injected through `AppContainer`; owns preview metadata, output naming and sample output bytes. |
| Linux | `CardDataProviding` | Live provider owns the worker queue and vault lookup; demo provider owns the delayed fixture result. Completion arrives on the GTK main loop. |
| Linux | `ActivityStoring` | JSON and memory implementations; demo selects memory before any history load or migration. |
| Windows | `ICardDataProvider` | Live provider adapts certificate operations; demo provider returns pending/error/ready states. `AppServiceDependencies.CardData` replaces the live implementation. |

Keep safety and lifecycle policy in the application layer: generation checks, selected-card identity,
mode-switch guards, cancellation, and hardware/bridge isolation still apply regardless of provider.
A preview provider is not a substitute for cryptographic validation. Provider substitutions must preserve
threading contracts and must not silently fall back to a live transport or credential store.

Find domain types in their named files under Apple's `Shared/Model` and Linux's `Domain`; Android screens
are grouped by destination with shared layout and verification components. Closely related test doubles
can remain beside their tests. File splitting alone does not replace responsibility separation.

### Platform presentation patterns

Use one direction of dependency: view → presentation state/commands → application workflow → ports.
Infrastructure implements the ports. Composition chooses adapters; workflow code must not inspect a
concrete adapter type to decide behavior. Keep existing narrow core interfaces instead of introducing
an interface for every class.

- **Apple:** SwiftUI with `@MainActor @Observable` feature models (MVVM). `DocumentLibraryModel` owns
  library state and `DocumentVerificationModel` owns verification state/request lifetime. `AppModel`
  remains the app-level coordinator. Views render state and send commands; file/crypto work uses ports.
- **Android:** Compose with ViewModel-owned `StateFlow` state (MVVM, unidirectional state/events).
  Application use cases such as `SignDocuments` own workflow policy and report typed events. The
  ViewModel maps events to state, localized messages and history. `DocumentOutputStore` and
  `DocumentDataProvider` keep storage implementations outside the use case. Invoke blocking workflows
  on the existing worker dispatcher; do not create a second competing coroutine scope.
- **Linux:** GTK passive views with a main-loop presenter and feature state objects.
  `VerificationWorkspace` is a toolkit-independent state reducer. Platform adapters/controller
  dispatch results back to the GTK main loop before changing it; generation tokens reject stale work.
- **Windows:** thin WinUI views backed by observable app state and application workflows.
  `VerifyDocument` lives in the toolkit-independent Desktop assembly, consumes `IDocumentVerifier`,
  and returns typed results. The app adapter owns dispatching, localization and activity presentation.

Extract a collaborator when it owns a coherent policy or lifecycle, not just to meet a file-length
limit. Avoid generic repositories, service locators, mandatory base view models or dependency containers
that hide dependencies. Existing shell coordinators can delegate incrementally without changing public
view bindings. A view-specific state model need not be reusable on another platform; the workflow and
ports should remain independently replaceable and testable.

### Request lifetimes and parsing boundaries

Consent is a request with an owner and an end, not a mutable global continuation. Apple's
`DecisionChannel` installs the continuation before presenting; `CancellableRequestScope` owns bridge
requests across listener shutdown. The Swift apps can skip a website approval for ten minutes
when the user explicitly trusts that origin and certificate. Saved PINs retain the usual device
authentication or keyring behavior. The CLI browser server accepts a page PIN or `MSIGN_PIN`.
A retained batch expires after five minutes or when the site trust it relied on expires, whichever comes first. The [unattended Linux service](../linux/README.md#unattended-signing-for-local-clients)
uses separate client credentials and a configured card. Android brokers reject overlapping prompts and clear only their own pending state.
Windows `ConsentDispatch` releases the worker even when the dispatcher has stopped processing messages.
Cancellation must also invalidate delayed credential reads and prevent old results from authorizing work.

Presentation fixtures are assembled in providers/`DemoScenarioState`; the application coordinator applies
state and presents the requested view. Never let a screenshot fixture start a live listener or transport.
Shared protocol formatting belongs in `BridgeWireFormat`, bounded ASN.1 reads in `DER`/`CertFields`, and
XML signature parsing in `XMLSignatureValidator`. Reuse checked readers before adding another offset or
length parser. Protocol tests protect output bytes; malformed-input tests protect the rejection paths.

Test commands, journey acceptance criteria, edge cases and current coverage limits are maintained in
[the testing guide](testing/README.md) and `tests/journeys/catalog.json`. A source file or fixture capture
is not runtime evidence. The strict coverage gate must remain failing while any required journey is partial.

### File protection boundary

Password transformation is an application service, not view logic. Apple injects
`FileProtectionProcessing` for private output storage; Linux injects `PasswordFileProcessing` for its
separate native Save step. Both use the same Swift password processor and existing format/I/O guards.
Android's `DocumentProtection` workflow depends on document access and an output callback; it bounds
reads and clears working buffers even after failed saves. Its screenshot sample bytes come from the
preview provider. Windows injects `IPasswordFileProcessor` through `AppServiceDependencies` into the
Desktop workflow. Native views retain picker presentation, confirmation and localized outcome display.

The vendor password format uses unauthenticated CBC. A successful decrypt is not an authentication
claim. Malformed-envelope and failure-cleanup tests must not assume every wrong password rejects
padding. Native round-trip tests compare restored bytes with their synthetic original explicitly.

### Design-system dependency boundary

Reusable UI consumes render-ready values and callbacks. Core models, certificates, readers, signing
steps, application state and live/demo selection belong to the presentation adapters or feature hosts.
Do not add convenience initializers or extensions accepting domain types inside the design-system folders.

| Platform | Reusable UI | Domain mapping / feature orchestration |
| --- | --- | --- |
| macOS / iOS | `apple/Apps/Shared/DesignSystem` | `Shared/Presentation` maps core values; `Screens/Components` owns settings, bookmarks and card selection |
| Android | `app/ui/components`, `app/ui/theme` | `app/presentation` maps card/status/consent values; `ui/features` owns document and settings workflows |
| Windows | `MoldSign.App/Controls` | `MoldSign.App/Presentation` maps wallet values and supplies `IFileSelectionProvider`; pages bind display state and handle selection callbacks |
| Linux | `Presentation/DesignSystem` | `Presentation` maps card/reader states; `Presentation/Views` owns controller-driven features |

Presentation values contain strings, numbers, UI tones and selection/accessibility data. They do not
wrap a core object. A new signer or data provider therefore does not require changes in card drawing,
progress, status or file-selection controls. Platform drawing, localization and accessibility APIs
remain appropriate UI dependencies.

CI checks every boundary on each commit. Apple also compiles the `DesignSystem` SwiftPM target with
zero dependencies. Linux compiles the exact reusable sources in an isolated temporary package with
only GTK, Foundation and localization support. Native mock UI suites validate that the feature
adapters preserve card selection, status updates, consent and document workflows.

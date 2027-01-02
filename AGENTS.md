# Smartcard / eSemnBun (codename MoldSign) — Project Knowledge Base

This repo reverse-engineered and re-implemented the STISC **MoldSign** signing stack
(Moldovan national eID: IDEMIA CosmoX ID-A card on a bit4id miniLector POCKET EVO reader)
and is growing it into native apps for **macOS, iOS, Android, Windows** plus a CLI on
**macOS, Linux, Windows**. Everything below documents how the system works, how every
artifact was obtained, and how to re-derive them if the vendor app changes.

**Naming:** the product is **eSemnBun** (this casing) on every platform; the CLI command is `esemnbun`; store IDs are
`md.esemnbun.ios` / `md.esemnbun.mac` / `md.esemnbun.cli` (Apple, team H86U5Z8HYB) and `md.esemnbun.app` (Android).
`MoldSign` stays the codename in code (modules, namespaces, Kotlin package, Linux/Windows IDs, storage paths, keychain
names, `MSIGN_PIN`) and the name of the *vendor* suite and its bridge protocol (docs/10 §0.2b, D-07).

**Signing/release:** fastlane match (`fastlane/`, storage `github.com/xfreebird/fastlanecerts`), `.github/workflows/release.yml`,
secrets only in GitHub Actions secrets and the owner's offline copy: docs/11 "Signing secrets". `gh` on the dev Mac
defaults to an employer GitHub Enterprise host: always pass `GH_HOST=github.com`.

> **Living plan: [`PLAN.md`](PLAN.md)**: phases, task IDs (`F-…`, `MAC-…`, `IOS-…`, `AND-…`, `WIN-…`,
> `CLI-…`, `LNX-…`, `SEC-…`), decisions, risks, progress log. Update it in the same change as the work.
> Code references tasks as `TODO(ID)`.

> **Deep documentation: [](docs/README.md)** — card protocol, PAdES, XAdES,
> server replica, offline validation, infrastructure, and the full re-derivation runbook.

## Layout

```
PLAN.md                      Living development plan (update as you go)
spec/                        Cross-platform contracts every port must honour
  vectors/card-crypto.json   Golden bytes: KDF, ext-auth, session keys, SM wrap/unwrap, CMAC, padding
  bridge/allowed-origins.properties   Vendor origin allow-list for the browser bridge
  cli.md                     `esemnbun` CLI contract (commands, PIN rules, exit codes)
  phone-signer.md            Phone as the card reader of a computer: pairing, encryption, messages, Bluetooth profile
  diagnostics.md             Diagnostic log, device probe and card recovery, with diagnostics/vectors.json
  pdf/                       visible-signature.md (stamp), stamp-vectors.json, corpus/manifest.json
                             (44 generated PDFs, SHA-256 digests and expected outcomes for all three cores)
swift/MoldSignKit/           SwiftPM package — THE CORE (moved from MoldSignMac/, history kept), used by
                             the Apple apps AND the Linux CLI/GNOME app
  Sources/MoldSignKit/
    Card/                    CosmoXCard (IAS/ECC), SecureChannel, AES/CMAC, CardTransport (PC/SC, TKSmartCard)
    Formats/                 PAdES (Signing.swift), PDFStructure/PDFSyntax/Inflate (the PDF reader), PDFStamp,
                             SVGEmblem, XAdES, Validation, RSAVerifier, ChainCerts, TimestampRequest
    Diagnostics/             DiagnosticLog (opt-in log without free text), DeviceProbe (read-only token report)
    Network/TrustServices    TSA/OCSP/CRL over plain HTTP (NWConnection on Apple, POSIX on Linux)
    Bridge/                  MoldSign Server replica (Server.swift) + BridgeOriginPolicy
    Services/SigningService  App facade: one card op at a time, progress steps, output naming
    Support/                 MSLog, BuildInfo, POSIXSocket (Linux listener/client)
  Sources/CPCSC/             C shims: PC/SC (PCSC.framework | pcsc-lite) + AES/CMAC (CommonCrypto | OpenSSL)
                             + OpenSSL SHA/RSA/TLS for Linux. Real platform headers live only in cpcsc.c
  Sources/moldsign/          CLI (spec/cli.md), macOS + Linux; SwiftPM product `esemnbun`
  Tests/MoldSignKitTests/    Vectors, real-signature RSA, PDF/XAdES structure, bridge, live PKI (opt-in), and
                             Support/SimulatedCosmoXCard: full IAS/ECC card (mutual auth, SM, PIN counter, real RSA with a
                             test key). Use it for any card-flow or bridge change instead of the real card
  Resources/                 Info.plist (ATS), localhost.p12 (see "Sensitive"), test.pdf
apple/
  eSemnBun.xcodeproj         Xcode project (source of truth): eSemnBun-macOS (menu-bar app), eSemnBun-iOS,
                             esemnbun-cli; synchronized folders → new files join automatically
  Apps/Shared/               SwiftUI design system (CardSelector = ID-card face + switcher), AppModel, screens,
                             ReaderMonitor (CTK), PinVault (Keychain)
  Apps/macOS/  Apps/iOS/     Platform shells (menu bar + auth panel / tabs + in-app browser)
linux/                       GNOME app (GTK4 + libadwaita via the C API from Swift), data/, flatpak/ — linux/README.md
android/                     Gradle: core (Kotlin port), transport-usb (CCID), app (Compose) — android/README.md
windows/                     .NET: MoldSign.Core (C# port), MoldSign.Cli, MoldSign.App (WinUI 3) — windows/README.md
scripts/                     package-{macos,ios,android,linux}.sh, package-windows.ps1, test-portable-macos.sh
                             → dist/ (git-ignored)
docs/                        01–08 RE + protocol docs, 09 architecture, 10 design system, 11 build & release
re/                          Reverse-engineering workspace — see docs/08-re-inventory.md
.agents/skills/               Agent skills (Copilot, Codex; Claude via CLAUDE.md → this file):
  esemnbun-test-vms/          Fedora + Windows 11 ARM64 test VMs on the MacBook Air with the card reader passed
                             through, remote control from the main Mac, screenshot tooling, rebuild recipes
```

## CLI cheat sheet

```bash
cd swift/MoldSignKit
swift build && swift test                                # MSIGN_NETWORK_TESTS=1 → live TSA/CRL/OCSP too
../../scripts/test-portable-macos.sh                     # same tests through the Linux code paths (OpenSSL, POSIX)
../../scripts/test-offline-macos.sh                      # core + Apple package tests with outside connections refused
.build/debug/esemnbun readers                            # PC/SC readers + card presence
.build/debug/esemnbun cert --out leaf.der                # signing certificate, no PIN
.build/debug/esemnbun sign <in.pdf> [<out.pdf>]          # PAdES-T (default <name>-semnat.pdf)
#   [--reason standard|approved|endorsed|<text>] [--stamp <pages|all|last>] [--stamp-at x,y[,width]]
#   [--stamp-emblem coat-of-arms|none|<file.svg>] [--stamp-language ro|en|ru] [--stamp-no-app-name]   (spec/cli.md)
.build/debug/esemnbun probe [--out <file>]               # read-only report about the device in the reader, no PIN
#   --diagnostic-log <file> on any command: what the run did, without PIN, names, documents (spec/diagnostics.md)
.build/debug/esemnbun <in.pdf> <out.pdf>                 # legacy form, same as `sign`
.build/debug/esemnbun xades <XAdES-BES|XAdES-T|XAdES-C> <in> <out.xml> [--enveloping]
.build/debug/esemnbun verify <signed.pdf>                # PAdES validate (exit 2 = invalid)
.build/debug/esemnbun verify <sig.xml> <docs_dir>        # XAdES validate
.build/debug/esemnbun sign-hex <digestinfo_hex>          # raw card signature
.build/debug/esemnbun cms-for-hash <sha256_hex>          # detached CMS for external digest
.build/debug/esemnbun server [port [https_port]]         # MoldSign Server replica (vendor suite must be quit)
# PIN: --pin-stdin → MSIGN_PIN → no-echo prompt. Never on the command line, never in code.
xcodebuild -project apple/eSemnBun.xcodeproj -scheme eSemnBun-macOS build   # or open in Xcode
MSIGN_DEMO_CARDS=2|none [MSIGN_DEMO_SELECTED=1 MSIGN_DEMO_DARK=1] <Debug app binary>  # fictional cards, no PC/SC
MSIGN_DEMO_PAIRING=code|wrong <Debug app binary>         # phone-connection sheet at the digits step (Mac and iOS; iOS also waiting|connected)
MSIGN_DEMO_PHONE=intro|searching|away|choose|connected|token|safenet|token-away|off|denied|none   # Windows/GNOME Debug: Sign with "Phone", no Bluetooth
MSIGN_DEMO_PAIRING=scan|code|wrong|expired|failed|off                    # Windows/GNOME Debug: the connection dialog
MSIGN_DEMO_BRIDGE_NAME=blocked                                           # Mac/Windows Debug demo: the DNS Rebind Protection notice
```

Java probes (in `/tmp/pk7/`): `Probe.java` = iText 9 + BouncyCastle `readSignatureData`
(exact stack the MSign backend uses), `Probe3.java` = JDK XMLDSig validation.
Run with `java -cp "/Applications/STISC/MoldSign/lib/*" Probe.java file.pdf`.

**Phone as the card** ([spec/phone-signer.md](spec/phone-signer.md), PLAN phase PS): the computer builds the document, a paired
phone returns the card signature over Bluetooth LE; the PIN exists only on the phone. The computer-side rules live in one
controller per language (`PhoneSignerComputerController` in the Swift core for macOS and Linux, `PhoneSignerComputer` in
`MoldSign.Desktop`), each tested against a fake Bluetooth side; the platform file is only the radio (CoreBluetooth,
WinRT `PhoneSignerCentral`, BlueZ `BlueZCentral`). The test VMs have no Bluetooth adapter: use the previews above for screens.
The phone is an iPhone or an Android phone (PS-09: `md.moldsign.core.phonesigner` + `md.moldsign.app.phonesigner`, one PIN
sheet per batch, in-app QR scanner with ZXing core, `BluetoothGattServer`). Android's side is tested against an in-memory link and
the simulated card in `:core`'s test fixtures (`TestEidCard`, `TestComputer`); its radio, Keystore seal and camera are unverified on devices.

---

## 1. Card protocol (CosmoX ID-A, IAS/ECC)

* Reader: "bit4id miniLector POCKET EVO"; ATR `3B DF 96 00 81 31 FE 45 80 73 84 21 E0 57 4D 44 41 5F 41 53 50 81 0F 78`.
* Always `SCardReconnect(SCARD_RESET_CARD)` on connect — kills stale SM state from crashed sessions.
  (The current code does **not** do this by default; `PCSCTransport.reset()` exists. Verify on device: MAC-12.)
* Mutual auth: IAS/ECC → session keys (AES-256). SM wrap: AES-256-CBC,
  `IV = AES-ECB(Kenc, SSC+1)`, CMAC-8; **always append `Le=00`** even for case-3 APDUs;
  SSC advances for SW-only responses too. Data-slice `startIndex` bugs are the #1 crash source
  — wrap every `dropFirst`/`subdata` in `Data(...)`, and build SSC from `[UInt8]`.
* Flow: SELECT MF → SELECT Generic ADF `E828BD080FD25047656E65726963` (14 bytes, **P2=04**)
  → VERIFY PIN **ref 0x03** → SELECT MF → SELECT ADF again → MSE SET `80 01 02 84 01 81`
  → INTERNAL AUTHENTICATE with DigestInfo(SHA-256) → 512B RSA-4096 signature.
* Signing cert: EF `0001` under Generic ADF, 128-byte READ BINARY chunks, 1799 bytes full X.509
  (outer SEQUENCE incl. signature — the earlier 1263B TBS-only bug).
* **PIN objects** (vendor driver, `re/lua_extracted/`): `03` main PIN under the MF (the one signing verifies; the
  apps' "PIN"), `04` PUK, `0A` PIN QSCD in the eSIGN application `E828BD080FA000000167455349474E`, `0B` encryption
  PIN in the Generic ADF. Eight bytes each. **PIN change** (PLAN phase PIN): the three PINs in the vendor's order
  (`0A`, `0B`, `03`), CHANGE REFERENCE DATA `24 00 8x` old‖new then VERIFY of the new one, counters by GET DATA
  `CB 3F FF`; eight-character PINs only, a card in a reader only, never through the bridge, MCP, the phone link or
  Shortcuts or the unattended service. Only local reader transports opt in. The owner confirmed a change in
  MoldSign 2.4.12 and subsequent use in eSemnBun. The metadata capture confirms the order of the PIN operations
  but does not identify the data read by the extra GET DATA commands. Use simulated cards. The real-card change
  in eSemnBun is owner-only. The owner confirmed the real-card acceptance passed on 2026-12-27, clearing the
  release gate for PIN-09 and PIN-10 before 0.2.25. The eight-character restriction and simulated-card rule remain.
* **Card-state traps**: `SW=6988` (SM out of sync — re-check SSC/Le logic), `SW=6985`
  (stuck state / counter — physically re-insert the card; do NOT keep blindly probing auth —
  the retry counter was already burned once this way).
* **Card recovery (X-06, spec/diagnostics.md §3)**: a reader keeps the card powered between sessions, so a card
  can refuse mutual authentication (`6985`, `6988`, bad MAC) after another program's command landed in a session
  (seen on macOS as "The card is in an invalid state" after a successful signature). The cores now hold a PC/SC
  transaction (macOS/Linux: whole session; Windows: mutual authentication only, because Windows resets a card
  whose transaction idles 5 s) and, on such a refusal, power-cycle the card once (`SCARD_UNPOWER_CARD`; a warm
  reset did not clear it) and authenticate once more: `CardRecovery`, at most once per reader in 30 s, never
  after a PIN was sent, never for `63xx`, never over NFC. Do not add further retries.

### iOS NFC knowledge (2026-11-16)

The owner's Moldovan eID produced a verified RSA-4096 diagnostic signature over Core NFC on
iPhone 11 Pro / iOS 27.2. OpenSSL independently accepted the detached CMS and rejected tampering.
The main app has a working-tree implementation of an explicit **Card reader / NFC** choice in Sign,
using the same PIN coordinator/vault and document pipeline. Builds and automated checks passed;
main-app card acceptance remains open after an intermittent pre-PIN scan failure. The probe does not
establish production PAdES, timestamp or trust validation. The owner requested one presentation:
collect PIN first, then identify and sign in one NFC session. A batch is one presentation too: every
document is signed over the one sheet and connection (`NFCBatch`, `NFCBatchPlan`); a sheet per document
broke the second document ("The NFC connection ended"), reported by the owner in December 2026. Known saved-PIN identities
must match; use another card clears the selection. Debug-only metadata diagnostics are retrievable.
Card identity and saved PIN accounts are shared across reader/NFC using the existing certificate SHA-1,
never a transport-specific key. NFC can select a card learned through the reader; exact DER is checked
before VERIFY. Saved certificate metadata allows reuse after restart; deleting a PIN removes it for
both methods. The iOS Card screen and Saved PINs page manage the same identities, including disconnected
cards. Demo/real identity selections must not cross modes.

Sign and Card are NFC-first on capable iOS/Android phones. Sign guides document selection,
review, Continue, PIN and one card presentation. Keep a single prominent next action;
method/known-NFC-card choices are compact and the numbered details live in How it works.
Selecting Reader shows connection/insertion guidance or the connected-card carousel inline
on Sign and Card, with a swipe hint for multiple cards. NFC keeps its blue illustration;
both methods share neutral surfaces and Android uses the shared brand palette by default.
Card details and Saved PINs are secondary destinations. Reader choice stays
available with connected cards and devices without NFC start with the reader.

Read [docs/16-ios-nfc.md](docs/16-ios-nfc.md) before changing NFC signing. Keep both choices available
with a reader connected, bind the scanned certificate before VERIFY, stop on errors without automatic
authentication/PIN retry, and preserve the probe's one-attempt lock. The proven path uses IAS discovery,
direct Generic ADF/EF0001 public certificate reading, D003 **18 bytes, skip 2** (no assumed prefix),
D004 16 bytes, mutual authentication and protected PIN ref03. Hold the card until final confirmation.
Certificate metadata is readable; photo/fingerprint/travel data and other card generations remain unproved.
Private reports/CMS stay in ignored `.local/`; PINs, session keys and raw protocol traces must not enter logs.

### Android NFC knowledge (2026-11-16)

The owner signed a real PDF using NFC on the connected Android 14 / 22126RN91Y phone.
Independent OpenSSL verification accepted the RSA-4096 CMS and rejected a changed document;
the RFC3161 timestamp CMS verified and its message imprint matched the card signature.
This proves the tested card/device PAdES-T path, not certificate-chain trust, revocation,
other card generations or every Android device. An earlier scan lost connection near VERIFY;
no response was received, so its PIN-command outcome is unknown. Never automatically retry it.

Android uses explicit Card reader / NFC selection, the same PIN dialog and certificate SHA-1
vault account, exact DER binding before authentication/PIN, and one foreground IsoDep connection
per batch (`NfcSignDocuments`: a connection per document lost the card on the second document). PIN is collected first; another-card selection requires manual entry. Both methods
remain available with USB connected. Saved certificate metadata is public, separate from encrypted
PIN records; deleting a PIN applies to both methods. See [docs/17-android-nfc.md](docs/17-android-nfc.md).
Debug metadata collection: `android/scripts/collect-nfc-diagnostics.sh SERIAL [PACKAGE]`.
A separate `-PnfcTestInstall=true` Debug application preserves a Play-signed app and its data;
it has independent PIN storage. Do not uninstall the Play app to resolve signer mismatch.
Physical biometric reuse, cross-transport saved-PIN reuse and additional NFC formats remain open.

## 2. PAdES signing (the PDF that msign.gov.md accepts)

The winning recipe (proved on the live portal):

1. **Structure**: incremental update appended after last `%%EOF`, iText/MoldSign style:
   SigDict (`/Type/Sig /Filter/Adobe.PPKLite /SubFilter/ETSI.CAdES.detached`, `/ByteRange`,
   `/Contents` hex, `/M`, `/Reason(MoldSign Signature)`, `/Location(Moldova)`, `/ContactInfo()`,
   `/Prop_Build<</App<</Name/>>>>`), AcroForm (`/Fields`, `/SigFlags 3`), sig field+widget
   (`/FT/Sig /T(SignatureN) /Subtype/Widget /V`), **updated original Catalog object**
   (latest version, + `/AcroForm` + `/Extensions<</ESIC<</BaseVersion/1.7/ExtensionLevel 2>>>>`),
   xref subsections + trailer with `/Prev`. `/ByteRange` numbers zero-padded to 10 digits so
   offsets never shift; `/Contents` placeholder 37,960 lowercase hex chars (18,980 B).
2. **Counter-signing**: reuse the existing AcroForm object (append new field ref to `/Fields`,
   emit new version of it); field name = next free `SignatureN` (scan `/T\s*\(\s*Signature(\d+)` —
   note iText writes `/T (Signature1)` WITH A SPACE); never page over `/Annots`.
3. **CMS**: signedAttrs = contentType + signingTime(UTCTime) + messageDigest +
   **signingCertificateV2** OID `1.2.840.113549.1.9.16.2.47`, value
   `SET{SEQ{SEQ{SEQ{OCTET STRING sha256(cert)}}}}`. v1 (`2.12`) + missing nesting makes
   BouncyCastle throw `unknown object in getInstance: DEROctetString` — this was THE portal
   "no signature" bug for weeks.
   SID = IssuerAndSerialNumber raw-TLV copied from cert. Certificates `[0]` = signer + MDQSign +
   mdtrustca. unsignedAttrs `[1]` = timeStampToken.
4. **Timestamp**: RFC3161 over `sha256(signature)` to `http://tsp.pki.gov.md/moldsign2/`
   (HTTP only — ATS exception or curl; `Content-Type: application/timestamp-query`, `certReq TRUE`),
   token embedded as unsignedAttr `1.2.840.113549.1.9.16.2.14`. Fresh token required per signature.
5. **Verification of PDF work**: `/tmp/pk7/Probe.java` (iText `getSignatureNames` +
   `readSignatureData` + `verifySignatureIntegrityAndAuthenticity`) and
   `openssl cms -verify -binary -content <byterange-content> -noverify`.

6. **Reading the input**: one structure reader per core (`PDFStructure` / `PdfStructure`): classic tables,
   cross-reference streams, object streams, hybrid and linearized files, bytes before the header, and a
   damaged cross-reference rebuilt by scanning. The update is written in the form the file uses (a table,
   or a cross-reference stream). Encrypted files and unreadable page trees are refused with
   `PDFSigningFailure` sentences the apps localize. The owner's `demo_file.pdf` (cross-reference stream +
   object streams) failed in the mobile apps before this. The regression set lives in `spec/pdf/corpus/manifest.json`.
   Use `python3 scripts/pdf-corpus.py --export DIR` to extract the original PDFs into a fresh directory.
   Check the signed outputs separately with `scripts/pdf-corpus-verify.py` (qpdf, pypdf, OpenSSL, a viewer render). Numbers a file
   supplies are bounded before any arithmetic or allocation (object numbers, table entries, unpacked sizes:
   `spec/pdf/visible-signature.md` "What a file is not believed about"); keep that when touching the reader.
   Text copied from a file is Latin-1, one character per byte: write it back with `PDFParser.bytes`, never `.utf8`.
7. **Reason and stamp** (`spec/pdf/visible-signature.md`): `/Reason` is `MoldSign Signature` by default,
   or Approved / Endorsed / custom text; the stamp shows the coat of arms as a line drawing in one ink, nothing
   filled (`Resources/PDFStamp/coat-of-arms.svg` + `.txt`; or no picture, or a person's SVG with its own colours),
   on one page, all pages or a list like `1, 3, 5-7`; the "Semnat cu eSemnBun" line is optional.
   Within one PDF each page can have a place of its own (`pagePlaces` on the placement; an empty map is one
   place for every page): still one widget and one signature, every other page a `/Stamp` and a `/Link`.
   `spec/pdf/stamp-vectors.json` holds the bytes all three cores must write, and under `placements` the
   rectangles for pages of different sizes and rotations.

8. **Validating** (docs/05, SEC-10): a signature counts only when its `/ByteRange` starts at byte 0, lies inside the
   file, leaves out exactly its own `/Contents` string, and (for the signature that reaches furthest) ends at the
   end of the file. Hashing the two ranges alone calls a file valid that was extended after signing. All three
   validators have the rule; docs/05 lists where they differ. Keep it when touching `Validator` / `OfflineValidator`.

**How to re-derive the structure if the vendor app changes**: sign a fresh PDF with the vendor
app, diff it against its unsigned source (`first diff at len(unsigned)` = update start); every
object/xref/trailer is then byte-readable. Reuse it as a byte template with only `/Contents`
replaced (offsets can't move if placeholder widths are kept).

## 3. XAdES (BES / T / C), middleware-faithful

Golden references: POST `/sign/file` to a running Java server with header
`moldSign: DesktopSuiteClient` (or any Origin in its allow-list) — XML `SignFileInputModel`,
async `Location` long-poll. Fields/paths/models are in
`re/decompiled/TransferObjects-2.0` and `ClientCardServer-2.0/.../Signature.java`.

Format facts (all load-bearing):
* IDs: `Signature|SignedInfo|SignatureValue|KeyInfo|SignedProperties|... -<UUID>`; SignedInfo
  references `#SignedProperties-<u>` (Type `http://uri.etsi.org/01903#SignedProperties`).
* Detached file ref: `URI="file:/<basename>"`, digest over raw bytes; **Id uses basename but
  DataObjectFormat `ObjectReference` uses the FULL PATH** (vendor quirk — replicate).
* Enveloping: `<ds:Object Encoding="UTF-8" Id="FileObject-<u>"><b64></ds:Object>`,
  SignedInfo C14N = `...REC-xml-c14n-20010315#WithComments`, digest over c14n of that element.
* `SigningTime` ISO-8601 with TZ offset. X509IssuerName = RFC2253 reversed DER with
  per-UTF-8-byte escapes (`\C8\9B`); in `SigningCertificate` orgId is numeric `2.5.4.97=`,
  in `CompleteCertificateRefs` it's `organizationIdentifier=` (middleware registers names lazily).
* C14N inclusive: expand ALL empty elements (`<ds:DigestMethod .../>` → `...></ds:DigestMethod>`)
  and inject inherited namespaces on the digested subset (`xmlns:ds`, `xmlns:xades`, prefix-sorted).
* `-T`: SignatureTimeStamp, digest over c14n of the SignatureValue element, MDQTSA as in PAdES.
* `-C`: CompleteCertificateRefs (signer + issuers, digest + IssuerSerial), CompleteRevocationRefs:
  CRLs (`http://pki.md/crl/mdqsign.crl`, `.../mdtrustca.crl` — digest, issuer, thisUpdate, number)
  + **two identical OCSPRefs** (vendor bug: loops chain but always queries the signer;
  `http://mdqsign.ocsp.pki.md` via `openssl ocsp`; ResponderID ByName = reversed DN).

**Validation**: `/tmp/pk7/Probe3.java` (JDK XMLDSig) — resolves `file:/` via custom dereferencer.
Offline validator (our `Validation.swift`) reuses the same c14n tricks — remember: inject
inherited namespaces, expand empties, and prefix-strip URIs only for lookup, not comparison.

## 4. MoldSign Server protocol replica

Browser facts (msign.gov.md frontend):
* Server prefix comes from `GET /api/direct/GetInstrumentConfig` →
  `https://localhost.cts.md:18443` (resolves to 127.0.0.1).
* Swift requires a loopback Host and follows the v0.2.21 vendor Origin patterns including HTTP and intranet sites. See docs/04 for the optional native desktop chooser. Its public header never authorizes signing.
* Async signing: `POST` → `201 Created` + **`Location` with ABSOLUTE URL**
  (relative paths get resolved against the portal by axios — this was a real bug).
  The result `GET` is a **long-poll** (vendor `Future.get()`): held until the signature exists, then `200`
  (`400` + `error` header on failure). **Never 303-loop**: the portal issues one GET and browsers cap redirects at 20.
* Several cards: `/certificates` lists every inserted card; signing goes to the reader holding the chosen
  certificate; **the card's certificate is compared before every VERIFY** (`CosmoXCard.prepareForSigning`), so a
  swapped card never receives another card's PIN. Display names are decoded (`X509Name`), never `\XX` escapes.
* Portal batches: `use_pin_session=<first id>` on later POSTs, `keep_pin_session=1` on the first poll → one consent
  + PIN per batch (Swift apps require the same origin and card, within five minutes of the original approval). XAdES honours the request's `algorithm` (portal: SHA-1
  for Xml/Text; vendor-faithful); `signatureType:"Embedded"` = enveloping. PAdES stays SHA-256 (portal-accepted).
* Model field names (JSON or Jersey-XML): `data, contentType, algorithm, signFormat,
  signatureType, certificate{...base64...}, pin` → `{"base64File": "..."}`;
  `/sign/pdf` → `{"path": "..."}`; verify → `<valid>true|false</valid>`.
* Jersey serializes lists as repeated tags (`<filesToSign><filesToSign>x</...>`) — parse leaf pairs only.
* Swift apps support ten-minute trust for an exact website origin and card. Keep normal saved-PIN and portal PIN behavior. A batch cannot extend the trust it relies on.
* The CLI browser server accepts a portal PIN or `MSIGN_PIN`, then offers the macOS dialog unless silent. It needs no terminal and has no file routes.
* Native desktop file access requires host approval for each operation,
  including signatures made on a phone. Existing files cannot be overwritten.
* Linux `server --unattended` signs only for explicitly configured local clients using systemd credentials and the exact configured certificate. See linux/README.md. Never run a real-card PIN test through this service without explicit authorization.

Our replica (`Bridge/Server.swift`) serves `http://127.0.0.1:18480` and `https://localhost.cts.md:18443`
(bound to 127.0.0.1 only) with the vendor's cert chain. CORS echoes the origin **only for origins on
the vendor allow-list** (`BridgeOriginPolicy`, `spec/bridge/allowed-origins.properties`). Everyone else
gets 403 without CORS headers. Preflights add `Access-Control-Allow-Private-Network: true`. Apps plug in
`authorize` (consent + PIN). Details: docs/04 "Hardening and embedding".

## 5. Sensitive vs not

**Sensitive — never commit/publish:**
* **The PIN of the user's card.** Lives only in terminal env/unit-test runs (`MSIGN_PIN`),
  never in the repo. New contributors must not learn it from code. (It *was* hard-coded in the first
  commit's `main.swift`; removed in F-03 and purged from history before the first push, SEC-06. Never reintroduce it.)
* **If the session is suddenly failing with SW=6985**: the PIN retry counter may be
  nearly exhausted — warning worth treating as sensitive for the user's physical card safety.

**Vendor-shipped (required to function; not user secrets; still keep off public repos):**
* Shipped inside the macOS, Windows, Linux and Android apps (D-03): without it the bridge has no HTTPS and the
  portal lists no identities. The vendor suite itself only has `sslKeyStore2.jks` (real JKS), never a `.p12`.
* `swift/MoldSignKit/Resources/localhost.p12` — localhost.cts.md TLS identity (publicly-issued Certum DV cert +
  its private key + chain, shipped inside every MoldSign Desktop install). Re-extract:
  `keytool -importkeystore -srckeystore /Applications/STISC/MoldSign/MoldSignData/Server/sslKeyStore2.jks
  -destkeystore localhost.p12 -deststoretype PKCS12` (password is the one compiled into the
  vendor binary — see `re/decompiled/ClientCardServer-2.0/.../ApiServer.java`,
  `setKeyStorePass(...)`).
* Chain certs (`ChainCerts.swift`): MDQSign CA + mdtrustca root — public, from any signed doc.
* MDQTSA/OCSP/CRL URLs: public infrastructure.

**Debugging scaffolding with semi-sensitive protocol internals:** `re/pcsc_trace*`,
`apdu_capture.log` (contains full SM APDU traces incl. PIN-verify structure — the PIN itself is
SM-encrypted there, but treat files as private).

## 6. How to redo everything if the vendor app changes

1. **Protocol recapture**: build `re/pcsc_trace.c` (DYLD interposer over
   `SCardEstablishContext/Transmit`), run the vendor app signing once → `apdu_capture.log`.
   Re-derive: AADF AIDs, PIN ref, MSE template, Le/SM rules, cert file id from the raw trace.
2. **Key recapture**: if the IAS master key/derivation changes, repeat the middleware memory
   scan (`re/memscan.c`, `re/dump_regions.py`) right after a middleware signing session and
   re-derive Kenc/Kmac/session keys against the trace (unit tests in CryptoTests.swift are
   the vector checklist).
3. **Jars**: decompile updated jars with CFR (`java -jar cfr.jar <jar> --outputdir re/decompiled/<x>`);
   diff `SignatureInstance.java`, `SignXAdESWorker.java`, `Signature.java` (service routes),
   `ApiServer.java` (keystore pass, ports).
4. **PDF/XAdES reference regeneration**: run vendors' Java server, use `/certificates`,
   `/sign/file`, `/sign/data` (documented headers/auth above) to make new golden outputs for
   each format; also sign one PDF via their GUI for the PAdES template.
5. **Re-validate ours**: `swift test` (in `swift/MoldSignKit`) + Probe.java (PAdES) + Probe3.java (XAdES) + portal upload.
   If protocol bytes change, regenerate `spec/vectors/card-crypto.json` from Swift and re-run the Kotlin/C# suites.

## 7. Cross-platform work

Moved to [`PLAN.md`](PLAN.md) (phases, IDs, decisions) and [`docs/09-architecture.md`](docs/09-architecture.md)
(contracts). Gotchas found while building it:

* **URLSession can't reach the TSA**: HSTS rewrites `http://tsp.pki.gov.md` to https, where the TSA
  drops the connection (-1005). ATS exceptions don't help. `TrustServices` uses a minimal HTTP/1.1 client over `NWConnection`.
* `NWConnection` honours the **system HTTP proxy** (e.g. a leftover Charles proxy → 503s). PKI calls set
  `preferNoProxies`, which matches the old `curl` behavior.
* `URL.path` drops the trailing slash: `/moldsign2` → TSA answers 301. Use `URLComponents.percentEncodedPath`.
* Regexes like `(\d+) 0 obj` are **quadratic** over the 37,960-zero `/Contents` placeholder (counter-signing
  took 43 s). Always anchor with `(?<!\d)`.
* `readBinary` used to strip ISO-9797 padding twice: chunks ending in `00`/`80` were truncated (fixed; simulator test).
* The C CMAC wrote `M_last[16]` for empty messages (fixed; NIST vector in `spec/vectors`).
* Xcode targets must not differ only by case (`MoldSign` vs `moldsign` collided on APFS): targets are `eSemnBun-macOS`,
  `eSemnBun-iOS`, `esemnbun-cli`. Products `eSemnBun.app` and `esemnbun` coexist; on Windows (case-insensitive) the CLI
  lives in its own folder, see windows/README.md.
* macOS PC/SC uses **32-bit** `DWORD`/handles (`PCSC.framework/Headers/wintypes.h`), Linux pcsc-lite uses
  `unsigned long` (64-bit). Never redeclare PC/SC types: `cpcsc.c` includes the real header; Swift sees
  only fixed-width wrappers. (The first shim used 64-bit DWORD on macOS and worked only by little-endian luck.)
* A test that signs a PDF through the simulated card asks the **public timestamp server** unless it holds a
  `LoopbackTimestampAuthority` (in `OfflinePAdESTests.swift`; answers with `tstoken.der` on 127.0.0.1 and puts the address back on
  `stop()`). Two such tests passed on every Mac with internet and failed on a runner without a route to the TSA.
  `scripts/test-offline-macos.sh` runs the suites with outside connections refused; the live tests stay opt-in.
* `MOLDSIGN_PORTABLE` (automatic on Linux) selects OpenSSL + POSIX sockets. `scripts/test-portable-macos.sh` runs
  the whole suite that way on macOS, so most Linux bugs show up without a Linux box.
* Linux CI compiles with `swift:6.2-noble`, older than the Mac's and the Fedora VM's toolchains: an expression they
  infer (a slice plus an array literal plus a slice, for one) can fail only there. Build such values step by step.
* The vendor suite ships the bridge identity only as `sslKeyStore2.jks` (real JKS, magic `FEEDFEED`), never a `.p12`;
  our apps bundle `localhost.p12` (D-03). On macOS, `SecPKCS12Import` without `kSecImportToMemoryOnly` stores the key in
  the login keychain bound to the importing build: the next build blocks every TLS handshake on a hidden keychain
  prompt (both bridge ports stop answering). Keep the import in memory. macOS 14 has no such option and refuses this file
  altogether (-25264: it does not know the SHA-256 integrity check), so `PKCS12Identity` reads it there (MAC-28).
* macOS 14 in SwiftUI: `Window` scenes open at every start, a trackpad scroll is not a `DragGesture`, and
  `scrollPosition(id:)` keeps its old value after a scroll (MAC-28). Check window, scroll and bridge changes in the
  macOS 14 VM (`mac14`, test-VM skill); the newer systems do not show these faults.
* GNOME CI runs in `swift:6.2-noble` with **libadwaita 1.5**, older than the Fedora VM's: it ignores `adw_dialog_close` while a
  dialog is still opening (the dialog stays open), so a test that closes a dialog must let the opening animation finish first.
  `~/VMs/ubuntu-ci` on the main Mac (podman, the same image) reproduces the CI GNOME job.
* A router with **DNS Rebind Protection** (FRITZ!Box by default) drops the public answer 127.0.0.1 for `localhost.cts.md`:
  the bridge runs and pages find no card (`dig localhost.cts.md` is empty, `dig @1.1.1.1` answers). Both test VMs and
  the Android emulator show it too on such a network. The built-in browsers do not ask the network for the name: a
  loopback relay as the proxy for that one host on Mac, iPhone and Android (`BridgeNameRelay`; MAC-23, IOS-11, AND-16),
  a WebView2 resolver rule on Windows (WIN-12). WebKitGTK takes a proxy per scheme, not per host: on such a network
  only, the GNOME app's built-in browser sends its HTTPS through a loopback tunnel that joins the name to the bridge
  (`BridgeNameTunnel`, LNX-17). That tunnel closes the connection when a host cannot be reached and never answers
  with a status of its own: the page would take it for the site's answer (Cloudflare's check then waits without
  end). Browsers outside the app and the vendor suite need the router's
  exception list or `127.0.0.1 localhost.cts.md` in the hosts file (Android: Private DNS); the apps check the system
  resolver and say so (`BridgeNameCheck` in each core; MAC-24, WIN-13, LNX-16, AND-17). Debug preview of that notice:
  `MSIGN_DEMO_BRIDGE_NAME=blocked` (Mac, Windows), intent extra `capture_bridge_name=blocked` (Android).
* Cloudflare's human check (evms.md) inside a web view: leave alone the `about:srcdoc` frame it builds and
  `navigator.language` inside its own frame (the language script runs in the top page only, and not at all where the
  browser already says the app's language: MAC-25). On Android the web view must also stay a plain phone web view
  with third-party cookies allowed: a desktop user agent there makes the check take the answer and ask again without
  end, however consistent the client hints are. Only MPass's list of sign-in methods is asked for as a desktop page,
  after the portal's POST has loaded it (`DesktopLoginPolicy`, AND-18); MPass decides that list on the server by user
  agent. To tell an app fault from an emulator fault, open the site in Chrome on the same emulator. The box is ticked
  by a person, never by automation.
* A `DateFormatter` on Linux that is not told its zone takes ICU's guess, not the computer's zone: Istanbul for a
  computer set to Chisinau, so winter times came out an hour ahead (LNX-20). Set `timeZone = .current` on every
  formatter that prints local time. `TimeZone.current` and `Calendar.current` are right there.
* Fedora and RHEL builds of OpenSSL refuse SHA-1 wherever a signature names it, also for a check (`openssl dgst -sha1
  -verify` fails; Ubuntu's does not, so CI never sees it). Never name the digest to OpenSSL in a check: `c_rsa_verify_digest`
  recovers the block and compares the DigestInfo itself (LNX-18). The portals ask for SHA-1 in XAdES (MPass sign-in).
* Windows resets a card whose PC/SC transaction sits idle for five seconds, and the Windows session waits for the
  PIN dialog with the card connected: never hold `SCardBeginTransaction` across a wait for a person or the
  network there (`ICardTransport.BeginExclusive` covers mutual authentication only).
* The diagnostic log (`DiagnosticLog`, all three cores) takes numbers, booleans, card bytes and code words only.
  Do not add a text field or log an error's description: descriptions carry paths and names. The device probe
  (`DeviceProbe`) sends only what `allows` knows (SELECT, READ BINARY, GET RESPONSE, GET DATA); do not add a
  command that verifies, authenticates, signs or writes.
* Chrome (142+) asks "Local network access" before msign.gov.md may call `localhost.cts.md`; if the user refuses, the
  portal lists no identities although the bridge works. A system HTTP proxy (Charles) also hides the bridge.

## 8. Test machines and screenshots

* **Rules from the owner:** git push, `gh` and release dispatch run from the main MacBook Pro or (since 2026-11-27) the
  MacBook Air, as `xfreebird <xfreebird@gmail.com>`, with `GH_HOST=github.com`; never touch another `gh` host's session.
  The Air also holds the store credentials and Certum SimplySign/Jsign signing: [`docs/14`](docs/14-github-actions.md).
  Release builds: `GH_HOST=github.com gh workflow run release.yml -R xfreebird/smartcard -f only=all`.
* **Branches (owner rule, 2026-12-16):** everything comes from `main`. Pull requests target `main`, and releases,
  store publishing and the website are dispatched from `main`. Do not base work on, release from or deploy from
  another long-lived branch: workflows that start on their own (package feeds, the website after a release) and the
  Huawei workflow always read `main`. The 0.2.17 release was cut from a branch `master`, which left `main` 13 commits
  behind until `main` was brought up and `master` removed on 2026-12-16.
* **Test VMs** (Fedora 44 GNOME aarch64, Windows 11 Pro ARM64) run under QEMU+HVF on the MacBook Air, with the bit4id
  reader handed to a VM on demand (`vm start <vm> --reader`, `vm reader attach|detach <vm>`, snapshots). Everything
  (layout, remote control, building the apps inside, rebuild recipes, traps) is in
  [`.agents/skills/esemnbun-test-vms/SKILL.md`](.agents/skills/esemnbun-test-vms/SKILL.md). UTM crashes on macOS 27.
* **Screenshots** of every app state (light + dark) were taken on 2026-10-27 with the real card and the debug demo
  modes; the tooling and per-platform tricks are in the same skill. Real-card PINs come from the owner per session,
  are typed via stdin only, and never land in files, logs or commits.

## GitHub Actions and delivery

Read [GitHub Actions and publishing operations](docs/14-github-actions.md) for the supported flow matrix, recovery cases and credential inventory before dispatching or changing publishing automation. Use the [CI automation skill](.agents/skills/esemnbun-ci-automation/SKILL.md) for workflow changes and the release skill for actual delivery.

- Validation CI uses changed-platform selection, read-only permissions and no signing/Store secrets; docs-only changes skip native builds. `CI result` is the stable aggregate. Unknown history/paths and manual dispatch select full CI.
- Sonar coverage builds a platform only when its files changed: each report is kept in the Actions cache under a name made from its files (`scripts/ci/sonar_reports.py`, docs/14 "SonarQube Cloud coverage"). A website change measures the website report alone; a documentation change measures nothing.
- Both Android editions support the in-app browser and eID login. Huawei AppGallery requires the separately marked APK
  (`-PappGallery=true`, artifact `esemnbun-android-appgallery`). Check it with `scripts/android_edition.py --expect appgallery`
  as described in `android/README.md`. Never upload the standard APK there.
- Reuse the exact signed Android Actions artifact when its source matches. `android-play-publish.yml` distinguishes upload-only, one selected closed track and a production rollout (`expected_version`), and preserves existing review/other tracks. The legacy `android_testing` lane changes internal plus closed and requires explicit opt-in.
- Release's iOS TestFlight, Play artifact and Windows Store flags default off, including tag builds. Apple TestFlight uploads are not App Review submission; `apple-app-review.yml` inspects, prepares or submits a processed build. Huawei automation stages a draft only.
- The website's Downloads page links every installer, CLI archive and the Chocolatey package to its release file on GitHub (`…/releases/download/v<version>/<name>`); the site carries no copy and the Website workflow downloads none (PLAN.md X-18, docs/14 "Website downloads"). Do not bring back `/release-downloads/` or a copy under `website/static`; `npm run verify:downloads` refuses one. Never delete a release file that `website/src/data/release.json` still names. `/packages/` keeps the signed APT/RPM repositories and what published package definitions read there (X-19).
- The signed APT and DNF repositories on `esemnbun.md/packages` carry the desktop app and the CLI for x86-64 and ARM64 (`rpm/$basearch`; PLAN.md LNX-21). A release `x.y.z.r` (0.2.28.1) is a package revision: new Linux packages of the `x.y.z` apps, dispatched with `only=linux` and `tag=v<x.y.z.r>` and nothing else in it. Definitions, the Chocolatey package and the apps' update channel stay `x.y.z` (the apps up to 0.2.28 read three parts). `scripts/packages/feed.py` says what a release must hold; read [distribution/packages/README.md](distribution/packages/README.md) before changing versions or the feeds (X-23).
- Download counts on the website come from `download-stats.yml` (about every third day): `scripts/download_stats.py` asks GitHub and the stores for totals, keeps `state.json` and `downloads.json` on the `stats` branch, and the Website workflow takes the checked counts at build time (docs/14 "Download counts on the website"). `website/src/data/download-stats.json` holds the starting counts of 24 December 2026, shown until the first run; Google Play counts with a fixed starting value (`BASELINE`) until the service account can read its install reports. Run the workflow before deleting release files.
- Cancel obsolete validation runs, not publishing. Preserve shared version-counter and per-platform Apple Store concurrency. Verify actual store build maxima, review state, signatures and hashes before mutation.
- Distribution secrets live in repository Actions secrets; the owner's external backup is `~/Desktop/eSemnBun-secrets/` on the main Mac and the MacBook Air. Apple certificates/profiles are encrypted in the separate match repository. Document names/locations only; never copy secret values into git, inputs, artifacts or logs. Runtime card PINs are not distribution secrets.

## Developer workflows and repo skills

New contributors start with [developer onboarding](docs/13-developer-onboarding.md). Use the skills in `.agents/skills/` when relevant:

- `esemnbun-ci-automation`: CI routing, workflow optimization, artifact reuse, publishing guards and credential documentation.
- `esemnbun-dev-environment`: discover each developer’s own hosts, VM access and device IDs; owner-specific addresses are optional examples.
- `esemnbun-build-sign`: platform builds, signing/entitlements, packaging and validation.
- `esemnbun-certum-sign`: sign and verify Windows MSI and CLI/MCP binaries from macOS using SimplySign and Jsign.
- `esemnbun-ui-validation`: UI automation, isolated demo screenshots and real interaction evidence.
- `esemnbun-release-stores`: GitHub Actions, releases, store APIs/review boundaries and website feeds.
- `esemnbun-test-vms`: owner-specific Air/QEMU profile, after environment discovery.

Developer inventory belongs in ignored `.local/developer-environment.json`, based on `docs/developer-environment.example.json`; never store credentials there.

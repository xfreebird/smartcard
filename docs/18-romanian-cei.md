# Romanian CEI: feasibility and integration

The Romanian card is recognised and used through the ordinary screens on **iPhone and Android over NFC and USB, and on Mac, Windows WinUI and GNOME over USB** ([how](#how-a-card-is-recognised-and-what-the-person-sees)). The owner has no Romanian CEI yet. The tests use fictional certificates and virtual card transports. The native clients implement the protocol independently of the reference SDKs. Swift uses OpenSSL. Android and Windows use their platform AES, hash and signature implementations and Bouncy Castle for PACE point arithmetic.

The target is the new Romanian electronic identity card (CEI) issued from 2025. The official middleware page explicitly distinguishes it from the earlier Cluj pilot. Pilot cards need a separate profile and evidence; the plastic identity card without a chip is outside this work. [MAI middleware and generation guidance](https://hub.mai.gov.ro/aplicatie-cei)

## Apple scope and iPhone paths

The first phase now covers **macOS and iOS**. The [Apple parity matrix](20-romanian-cei-apple.md) covers Mac USB, paired iPhone access and CAN scanning. Mac uses PC/SC for local contact readers. The first milestone is recognising the card without a setting, certificate discovery, PDF signing and independent verification through both methods. NFC and reader choice remain available with a reader attached. CLI/MCP and general system authentication are deferred. The owner also requested a dedicated HUB MAI login.

| iPhone method | Existing transport to retain | RO-specific work | Inputs for signing |
| --- | --- | --- | --- |
| NFC | `NFCTagReaderSession` → `NFCISO7816Transport` | CAN/PACE, national-app session, pre-PIN signing-certificate binding | Six-digit CAN plus the signing PIN (6 to 12 characters) |
| USB contact reader | `TKSmartCardSlotManager` → `TKSmartCardTransport` | Native RO certificate/key/PIN APDUs; no MD mutual-authentication fallback | The signing PIN (6 to 12 characters); no CAN for the evidenced contact profile |

Both methods feed one Swift RO credential/document pipeline. A macOS CryptoTokenKit token extension and a desktop PKCS#11 binary are not the iPhone integration mechanism. The existing app already uses CryptoTokenKit reader slots; the RO contact protocol can be implemented over that same raw APDU transport, subject to physical acceptance. [Apple smart-card slots](https://developer.apple.com/documentation/cryptotokenkit/tksmartcardslotmanager), [Apple NFC APDUs and application selection](https://developer.apple.com/documentation/corenfc/nfciso7816tag)

USB-C and Lightning are separate hardware checks. A USB-C iPhone needs a reader recognized by iOS; a Lightning iPhone may need the powered camera adapter used by the current reader flow. Existing MD acceptance does not prove the RO card/reader/power combination. Verify the actual iPhone, iOS version, adapter and reader without installing any desktop middleware.

Four candidate iPhone workflows are PDF signing, XML signing, document verification and identity reading/saved cards. PDF signing and verification come first; XML and identity reading follow separately. Share/Open With and Shortcuts are entry points to those workflows. Each must return to the foreground app for NFC; Core NFC is unavailable inside app extensions. [Apple Core NFC scope](https://developer.apple.com/documentation/corenfc/)

## How a card is recognised and what the person sees

There is no country setting and no experimental switch. The app works out which identity card it has from the card itself and uses the ordinary screens for it. The contract is [spec/country-profiles.md](../spec/country-profiles.md); this section says how the Swift core and the Apple apps do it.

**In a reader.** `SigningService.withCredential` decides before any authentication. A card whose answer to reset contains `WMDA_ASP` is the Moldovan card and gets its usual session, untouched. Any other card is asked three read-only questions (`RomanianCEICard.probe`: select the IAS application, select the Generic ADF, read the first two bytes of EF `CE8E`). A certificate there means a CEI, which then signs through `SigningCredential.cei`. A card that says it is a CEI in its answer to reset and has no readable certificate stops with an error: the Moldovan mutual authentication is never tried on it. The probe cannot verify, authenticate or sign.

The answers to reset come from public lists and four open projects, not from a card of ours:

| Card | Answer to reset | Compared |
| --- | --- | --- |
| Moldovan CosmoX ID-A, reader | `3B DF 96 00 81 31 FE 45 80 73 84 21 E0 57 4D 44 41 5F 41 53 50 81 0F 78` | `WMDA_ASP` |
| Romanian CEI, reader | `3B DF 96 00 81 31 FE 45 80 73 84 21 E0 55 69 78 00 00 80 83 07 90 00 24` | the fifteen historical bytes |
| Romanian CEI, NFC (as PC/SC shows it) | `3B 8F 80 01 80 73 84 21 E0 55 69 78 00 00 80 83 07 90 00 68` | the same fifteen bytes |

Cards of Peru and Poland share the first five historical bytes, which is why all fifteen are compared. Sources: the pcsc-tools card list, open-eid-ro, rocei_cli and ROCEIConnector.

**Over NFC** (`ContactlessEID.identify`). iOS hands over the card's historical bytes with the tag, so a CEI is known before a command is sent. Without them the Moldovan certificate is read in clear as before, and only a card that refuses that read is asked for EF.CardAccess. A CEI opens only with its card access number (CAN, six digits printed on the card). When the app does not have it, the presentation ends before any PIN, the ordinary PIN sheet appears again with one more row for the CAN, and the person presents the card once more. After the first signature the CAN is kept with the saved card (`CardAccessNumberStore`: Keychain, this device only), so later signatures ask for the PIN only, or for Face ID when the PIN is kept.

**Saved.** A Romanian certificate is a saved card like any other: same list, same picker, same default card, same saved-PIN record. `CertificateSummary(eid:)` gives a restored certificate its country from its key.

**What differs for a CEI**, and nothing else does:

- The PIN sheet is titled "PIN de semnare" and takes six to twelve characters: six boxes for the six digits the card comes with, and one more box for each further character of a PIN the holder changed, letters and signs included. Over NFC it has the CAN row when the CAN is not kept.
- PDFs are PAdES without a timestamp, ECDSA P-384 over SHA-384, with the two CEI authorities next to the signer when they issued it (`RomanianCMS`, `RomanianTrust`). Other files are plain XAdES (BES) with `ecdsa-sha384`. The forms with time and with validation data are not offered, and nothing about a Romanian signature is sent to the timestamp service: see "What ID Signer does".
- A batch is one PIN entry. In a reader each document is its own session and its own VERIFY, because selecting the application clears the PIN state. Over NFC one PACE channel serves the batch (`RomanianCEISession`), with a VERIFY for each document.
- The stamp editor is the standard one without the Moldovan coat of arms. The holder's handwritten signature, read from the card, is one more thing the stamp can show (the document's menu, "Plasează semnătura pe PDF"). The photo and signature are opened from the same badge on the card face that opens a Moldovan card's details. They are read over NFC, and through a reader as an attempt: a card that does not give them there says so, and the sheet then names the phone.
- Verify shows "certificate chain trusted" for a signer issued by the CEI subordinate authority under the CEI root, both bundled from the Ministry's download. Revocation and qualified status are not checked.
- The browser bridge, the phone as the card and PIN change are not offered for a CEI. They keep working for Moldovan cards while a CEI is inserted or saved; the bridge never lists a CEI to a portal.
- HUB MAI login is offered in the built-in browser when a CEI is in a reader or saved.

`RomanianCEICard` is an original driver. `PACE` and `PACESecureTransport` implement ECDH Generic Mapping, AES-128/192/256, parameter IDs 12/13/15/16, token verification and bounded protected responses; `CEICrypto` wraps OpenSSL primitives and owns ephemeral EC scalars.

### What ID Signer does

ID Signer (`com.graffino.id-signer`, version 1.6.13 from the Mac App Store, build 20261217193311) signs PDFs and signs in to websites with real CEI cards, in a reader and over NFC through a phone. The owner asked for its answers to the questions this project could not settle without a card. On 2027-01-01 its bundle was examined on the owner's Mac without running it against a card: the texts it shows, the two certificates it carries and the commands in its token extension (`Token.appex`, the part that serves the card to Safari and Adobe). Nothing of it was copied; the facts below are about the card.

| Question | What ID Signer does | What eSemnBun does now |
| --- | --- | --- |
| Timestamp | None. It names no timestamp service and sends no timestamp request; its list of what goes online has the EU trusted lists, the revocation check, updates and support. Its own verifier says of such a signature that the time comes from the signer's computer. | The same: PAdES and XAdES without a timestamp for a CEI. The Moldovan service is never asked about a Romanian signature. |
| Signing key | The two authorities it carries are the ones bundled here (same SHA-256) and use NIST P-384 (`secp384r1`) with ECDSA and SHA-384. It hands the card's keys to macOS through CryptoTokenKit for sign-in in Safari, which works with NIST curves only, and takes 96 bytes from the card as the signature. | Unchanged: P-384 is required. The write-up that names brainpool describes the NFC channel: ID Signer carries NIST P-256 and brainpoolP256r1 for PACE, and `PACE` here takes both (parameter IDs 12 and 13). |
| Signing PIN | Six to twelve printable ASCII characters; "it can contain letters and symbols". Sent as ASCII filled to twelve bytes with `FF`, reference `05`. The card PIN is four to twelve digits, reference `03`. | The same rule in all three cores (`RomanianCEIProfile.PINRole`). Before, exactly six digits were accepted, which would have locked out a holder who changed the PIN. |
| Commands for a signature | After VERIFY: key choice `00 22 41 A4` with `80 04 FF 20 08 00 84 01 8E`, then `00 88 00 00` with the digest. When that gives no 96 bytes: `00 22 41 B6` with `80 04 FF 15 08 00 84 01 8E`, VERIFY again, `00 2A 9E 9A`; then the same with `84 01 8E`. The same in a reader and through the phone. | The same sequence on both transports (`CEISigningCommand.signing`), followed by the form this project started with. Before, a reader and NFC each had one form of their own. The table is in spec/country-profiles.md, "What the card is sent". |
| PIN between signatures | VERIFY before every signature, and once more after choosing a signature key. A PIN the card refused is never sent again. | The same: one VERIFY per document, and again only where the form needs it and the card has just accepted it. |
| Photo | "The photo is stored on the NFC chip only. Read it with your phone." In a reader it shows no photo. | Read over NFC. Through a reader the apps try once with the CAN (RO-22, the owner's decision: it is one chip, and only a card can say what it gives through its contacts); a card that refuses is told apart from a wrong CAN, and the app then names the phone. |
| CAN | Kept on the device after the card accepted it. | The same, with the saved card. |
| Revocation | Asks the authority's OCSP service named in the certificate, by POST. | Not checked in Verify, as for a Moldovan signature. `TrustServices` already sends OCSP by POST. |
| Changing a PIN | Offered for both PINs. | Not offered for a CEI: nothing was tried on a card and a failed change cannot be undone. |

ID Signer tries several forms of the signing command itself, so which of them a card accepts is not known from it; the order is its authors' and the first is also what AmSemnat sends over NFC.

**Still not known without a card.** Which form of the signing command a card accepts, and whether every card generation accepts the same one. Whether a contactless reader on a computer can serve the card: the apps treat a reader as the card's contacts and send commands in clear, which such a reader would refuse. Whether a card gives its photo and handwritten signature through a reader: the apps try. When it does not, a computer has no way to the handwritten signature for a stamp: nothing carries it from the phone to the computer yet, and a picture file of the person's own is the stamp's other choice. Which protocol a card speaks through its contacts is not known either: on T=0 a card keeps an answer and says `61xx`, so inside the channel the three cores fetch such an answer with GET RESPONSE when the card is in a reader, and do not take `61xx` for a refusal (over NFC an answer comes whole and `61xx` is not followed).

Apple uses `OpenSSL-Package` **3.6.5000**, whose manifest pins the XCFramework SHA-256 to `f50188506490c643715489217d32e458d06cee5579399ff616f0ce2038169fea`. Linux uses its existing system OpenSSL 3 dependency. The framework layout was checked against the distribution source, and license/notices are bundled as resources. Both Apple Debug builds resolved and linked the framework. [Pinned distribution manifest](https://github.com/krzyzanowskim/OpenSSL-Package/blob/3.6.5000/Package.swift), [framework source layout](https://github.com/krzyzanowskim/OpenSSL/tree/3.6.5000/Frameworks/OpenSSL.xcframework)

## Simulated validation

The local macOS HUB test exercises the production external-key callback with a simulated card. A
test TLS server requests the client certificate after the GET and verifies the signature before
returning a redirect. The untrusted-server case stops before VERIFY. The [HUB action matrix](19-hub-mai-iphone-plan.md)
tracks iPhone runtime and browser acceptance.

```sh
swift test --package-path swift/MoldSignKit --filter 'RomanianCEITests|PACETests'
swift test --package-path swift/MoldSignKit
swift test --package-path apple
xcodebuild -project apple/eSemnBun.xcodeproj -scheme eSemnBun-iOS \
  -configuration Debug -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath .local/romanian-cei/DerivedData CODE_SIGNING_ALLOWED=NO build
```

The Swift core exercised a synthetic P-384 identity over contact and simulated protected NFC. Apple Debug builds and initial approval previews ran on macOS and the iPhone simulator. The Windows WinUI build used a VM copy with the private localhost TLS resource omitted. The Windows portable tests exercised signing, tampering, card replacement and PIN rejection. GNOME uses the same Swift contact driver on PC/SC. See [the progress log](../PLAN.md#progress-log) for the run results.

Nothing is switched on: a fictional CEI in a simulated reader or NFC link is recognised and signs through the ordinary service calls in these tests. Hardware acceptance and physical pre-PIN certificate access remain open.

## Portrait and handwritten signature

With a CEI selected, choose **Read photo and signature** (the badge on the card face, or the document's menu). On iPhone and Android, over NFC, the user can scan the printed CAN or enter it manually. With the card in a reader, on any platform, the same sheet asks for the CAN and tries through the reader; when the card does not give them there, the sheet says so, names the phone and does not ask again. The image read uses a six-digit CAN and no PIN. It is separate from the later signing approval. The Romanian CEI lists both the portrait and the handwritten signature among its electronic data. [Official CEI contents](https://carteadeidentitate.gov.ro/despre/)

The reader establishes CAN/PACE, selects the travel application and reads EF.SOD, DG1, DG2 and optional DG7. DG1 must identify the issuing state as ROU. DG7 accepts one JPEG under tag 5F43. A missing DG7 permits a portrait-only result when the SOD also omits group 7. The mobile examples establish the NFC sequence. Through the contacts the card is reported not to answer for this application (ID Signer: "the photo is stored on the NFC chip only"). The chip is the same; which channel an application answers on is the card's rule. The read through a reader is therefore an attempt, tested with a simulated reader: a refusal on the way to the application is its own result (`RomanianCEIError.contactlessOnly`), told apart from a refused CAN. [ICAO Doc 9303-10 §4.7.7](https://www.icao.int/sites/default/files/publications/DocSeries/9303_p10_cons_en.pdf#page=66), [Android image reads](https://github.com/am-semnat/am-semnat-android-sdk/blob/83ba171f1fe97523172a4272521d3382eda060d8/sdk/src/main/kotlin/ro/amsemnat/sdk/internal/CardReader.kt#L84-L93), [iOS travel session](https://github.com/am-semnat/am-semnat-ios-sdk/blob/6fe9a56d95e070b00b23687fe131f0e5dfecba9e/Sources/AmSemnat/Internal/Vendored/PassportReader.swift#L425-L444)

The reader verifies the SOD signature with the embedded document signer and checks each requested group's hash. The embedded key establishes consistency only. CSCA trust and a verified CNP link remain separate work. On the same connection, the reader selects the national application and reads the signing certificate. NFC starts fresh PACE keys. Contact access checks the exact certificate against the selected reader identity. [National session](https://github.com/am-semnat/am-semnat-android-sdk/blob/83ba171f1fe97523172a4272521d3382eda060d8/sdk/src/main/kotlin/ro/amsemnat/sdk/internal/AppletSession.kt)

Choose **Place signature on PDF** to preview, move and resize the handwritten image on one page. The PDF writer uses the scan's luminance for a transparent navy ink mask. The editor binds it to the reviewed PDF bytes. Signing compares the certificate hash before requesting the card signature. A separate signing presentation is required on NFC. The portrait stays in the preview. Only the explicitly placed handwriting travels with the queued PDF in memory and is embedded in the signed file. Another card clears the placement. Android and Windows share the same image policy: Android reads over IsoDep or a local CCID reader, Windows through the selected PC/SC reader.

## Android, Windows and GNOME

Android follows the same contract as the Apple apps, in Kotlin (`RomanianCEI.kt`, `CeiPace.kt`, `SigningService`, and in the app `NfcSignDocuments`, `CardAccessNumbers`, `AccessNumberField`, `RomanianCardDetails`). There is no switch, no country selector and no separate sign screen. A CEI in a USB reader or over NFC uses the ordinary Sign screen, queue, batch, PIN sheet (six to twelve characters in one field, plus the access-number row over NFC until the number is kept), saved cards, saved PIN, stamp editor and card-details dialog. Its PDFs carry no timestamp (reported as `PAdES-B-B`), other files are plain XAdES, and a queued XAdES with time or validation data becomes the plain one before anything is asked. The photo and handwritten signature are read over NFC, and with the method Reader through the USB reader as an attempt. An unannounced CEI over NFC takes two scans the first time: the first identifies it from public reads and sends no PIN, the sheet returns with the typed PIN and the access-number row, the second signs the whole batch over one PACE channel. The number is sealed with an Android Keystore key and forgotten when the card refuses it or the saved card is removed. A CEI is never listed to the bridge, the in-app browser's NFC identity or a paired computer. Its PACE transport accepts a status outside the protected answer that is success or repeats the protected one, as the Swift core does.

Windows follows the same contract in C# (`RomanianCEICard.cs`, `SigningService`, `BatchConsentSession`, `DocumentBatchSigner`, and in the app `ConsentCoordinator`, `PinWindow`, `CardDetailsDialog`, `PdfStampEditor`). The Settings switch, the country picker and the separate images page are gone. A CEI in a reader uses the ordinary Sign page, PIN window (six to twelve characters), saved cards, saved PIN, batch and stamp editor: one consent and one PIN entry sign a batch, with a reader session and VERIFY per document and no timestamp (the consent, the result and the activity record name `PAdES-B-B`); other files are plain XAdES, and the forms with time or validation data end before a PIN. The card details dialog reads the photo and handwritten signature through the reader with the access number, as an attempt; the handwritten signature can be kept as a custom stamp and placed on a PDF. The CLI asks "Signing PIN (6-12 characters)" for a CEI. The CLI works with whichever card is in the reader; file protection, `sign-hex`, `cms-for-hash`, `pin` and `card` stay Moldovan and end before any PIN for a CEI. The bridge, MCP and the phone as the card never list a CEI. One difference from Swift: the read-only probe runs only when the reader reports an answer to reset without the Moldovan marker, so a transport that reports none is treated as before.

GNOME uses the Swift core directly, so recognition, signing and validation are the core's. The app lost its switch, country selector, stored mode and the PDF-only format: decisions follow the selected card's certificate, the ordinary PIN dialog takes six to twelve characters as typed and can keep the PIN, a batch takes one PIN entry, a queued XAdES with time or validation data becomes the plain one for a CEI, and the step strip shows no timestamp step. The pictures dialog reads the photo and handwritten signature through the reader with the access number, as an attempt, and keeps them when asked; the entry in the PDF's menu places the kept handwritten signature. A local automation client's approval for a CEI names a PDF signature without a timestamp. Old settings files are read without failing; the two keys are ignored and no longer written.

The Android and Windows simulations share the fictional signed data groups in `spec/vectors/cei-images.json`. They exercise PACE, protected responses, the optional image, signature placement and rejection of a changed certificate. Camera recognition, USB travel-application access and the transition between applets still need physical acceptance. [PACE curve definitions for Java](https://github.com/bcgit/bc-java/blob/main/core/src/main/java/org/bouncycastle/asn1/teletrust/TeleTrusTNamedCurves.java), [PACE curve definitions for .NET](https://github.com/bcgit/bc-csharp/blob/master/crypto/src/asn1/teletrust/TeleTrusTNamedCurves.cs)

## HUB MAI login

The official login page links to the CEI help page, which describes a desktop workflow with IDPlugManager and a four-digit authentication PIN. The phone warning describes that workflow. The experimental Apple client implements the certificate exchange directly. The [action matrix](19-hub-mai-iphone-plan.md) covers USB, NFC and the browser session. [HUB login](https://hub.mai.gov.ro/site/login), [MAI CEI instructions](https://hub.mai.gov.ro/site/about-cei)

A public HTTP/1.1 GET to `https://cei-auth-hub.mai.gov.ro/site/autentificare-cei` negotiated TLS 1.2. After the request, the server sent a HelloRequest and a CertificateRequest during renegotiation. It advertised ECDSA/SHA-384 and named RO CEI MAI Sub-CA and RO CEI MAI Root-CA. Without a client identity it returned HTTP 302 to `https://cei-auth-hub.mai.gov.ro/index.php/site/about-cei`. This observation establishes the certificate challenge only.

LinuxSign launches Chromium with a dedicated PKCS#11 module for this endpoint. The contact implementations identify EF `CE81`, authentication key `81` and PIN reference `03`. The native driver checks the exact certificate again before the single VERIFY, then uses MSE SET for authentication and INTERNAL AUTHENTICATE on the 48-byte transcript digest. It verifies the resulting P-384 signature before returning DER to TLS. These are independent implementations used as protocol references. [LinuxSign HUB workflow](https://github.com/KiralyCraft/ArchROEIDSign/blob/638f394a1c862c5b9045f6e838b48c9d3042e04a/README.md#mai-hub-login), [LinuxSign authentication profile](https://github.com/KiralyCraft/ArchROEIDSign/blob/638f394a1c862c5b9045f6e838b48c9d3042e04a/scripts/build_rocei_pkcs11.py), [rocei_cli PKCS#11](https://github.com/hofill/rocei_cli/blob/7a7f1c8b378d926b4992097f76cfaf760e61d5fb/rocei_pkcs11/src/rocei_pkcs11.c), [ROCEIConnector contact driver](https://github.com/alxrxs/ROCEIConnector/blob/4f570e3040b9e75ce78a22ac89d24bb79d1f53f6/Shared/CEICard/CEICard.m)

The app checks the client certificate against the bundled MAI root and intermediate. The official archive SHA-256 matched the published Arch package checksum `b121c025d836fefadaf94c0dcfe0f24427c72b46b587de27ec2e77e0da115feb`. Extracted DER SHA-256 digests are listed below. [MAI certificate download](https://hub.mai.gov.ro/cei/info/descarca-cert), [Arch package](https://github.com/galagithub/ro-cei-cert-aur/blob/main/PKGBUILD)

- `RO-CEI-root.der` — `b7a766f52218c8083e936f9ab085e97c67671ecd4fd3069b641c638072e44b1d`
- `RO-CEI-sub.der` — `b512f92a6d156008d93ab5ff9690be874afc3401ce0306f477f187799593da80`

With a CEI in a reader or saved, open Browser → HUB MAI. The native action shows the reader and authentication identity before collecting the PIN. A dedicated OpenSSL client checks the server with Apple system trust and hostname validation before providing the client certificate. The key stays on the card. The contact references establish the USB path. NFC login needs evidence for the national authentication command inside PACE. [OpenSSL client certificate callback](https://docs.openssl.org/3.6/man3/SSL_CTX_set_client_cert_cb/), [OpenSSL verification callback](https://docs.openssl.org/3.6/man3/SSL_CTX_set_cert_verify_callback/)

The experimental handoff accepts one direct HTTP 302 or 303 Location on HTTPS hub.mai.gov.ro. WebKit loads that URL using its own session. The native client discards response cookies and bodies. Acceptance requires confirming the OpenSSL external-key callback on each Apple platform, the authenticated return format and the resulting signed-in HUB session. If the portal requires cookies or another step, capture the flow with the owner's consent before extending it. Keep credentials, personal data, session URLs and cookies out of logs.

## Platform map

Across the Apple scope and later platforms, there are **seven platform/transport candidates in total**: NFC on iPhone and Android phones, plus contact readers on macOS, iOS/iPadOS, Android, Windows and Linux. Three desktop contactless-reader paths could follow. These are implementation targets, not tested compatibility claims. Tablets depend on their actual reader/NFC hardware; iPad should use a reader or a paired phone. The following map is retained as research context, not an instruction to port this phase.

| Platform family | Contact reader | Phone NFC | External contactless reader | Existing surface to adapt |
| --- | --- | --- | --- | --- |
| macOS | Standard flow (PC/SC), simulated card only | Paired phone serves Moldovan cards only | Later, PC/SC plus PACE | Native app, CLI |
| iOS/iPadOS | Standard flow (CryptoTokenKit), simulated card only | Standard flow with CAN/PACE, simulated card only | No initial commitment | Native app, Share, HUB MAI login |
| Android | Standard flow (CCID), simulated card only | Standard flow with CAN/PACE, simulated card and radio only | Deferred | Native app |
| Windows | Standard flow (PC/SC), simulated card only | Paired phone serves Moldovan cards only | Later, PC/SC plus PACE | WinUI app, CLI |
| Linux | Standard flow through the Swift core (PC/SC), simulated card only | Paired phone serves Moldovan cards only | Later, PC/SC plus PACE | GNOME app, CLI |

Our existing transports make the contact-reader paths plausible. ROCEIConnector provides a native contact example on macOS; AmSemnat provides mobile NFC examples. Portability to our remaining platforms is an engineering inference and requires acceptance on each one. [Native contact implementation](https://github.com/alxrxs/ROCEIConnector/tree/4f570e3040b9e75ce78a22ac89d24bb79d1f53f6/Shared/CEICard), [Android national-applet session](https://github.com/am-semnat/am-semnat-android-sdk/blob/83ba171f1fe97523172a4272521d3382eda060d8/sdk/src/main/kotlin/ro/amsemnat/sdk/internal/AppletSession.kt), [iOS signer](https://github.com/am-semnat/am-semnat-ios-sdk/blob/6fe9a56d95e070b00b23687fe131f0e5dfecba9e/Sources/AmSemnat/Internal/Vendored/SigningReader.swift)

The existing miniLector POCKET EVO is a contact reader. Desktop NFC needs a separate compatible ISO-DEP contactless reader, its OS driver and an APDU path; a USB connection alone does not establish contactless capability. Our `isLocalReader` property does not distinguish contact from contactless and cannot make that decision for a RO session.

## Workflow map, including deferred integrations

Counts below describe workflows, separately from the platform/transport count above.

| # | Workflow | Feasibility and work needed |
| --- | --- | --- |
| 1 | PDF signing and visible stamps | First end-to-end target. Reuse the PDF reader/update/placement machinery; add EC CMS, RO credential access and country-aware document defaults. Start with explicitly labelled baseline signing; timestamps need a separately selected and validated service. |
| 2 | XML/XAdES signing | Feasible extension after the shared algorithm work. Add ECDSA/SHA-384 and XML signature encoding; test against an independent XMLDSig implementation. RO receiving-service acceptance is separate. Do not carry MD middleware quirks into a generic RO profile. |
| 3 | PDF/XML verification | High-value work that needs no physical card: synthetic EC signatures, mixed MD/RO documents, separate integrity/trust/revocation/timestamp results. Bundle RO roots only after verifying their official provenance. |
| 4 | Read identity and save a card | Split public signing-certificate discovery, eDATA personal fields and eMRTD portrait/data into independent capabilities. eDATA uses the authentication PIN; eMRTD uses its own access and document-authentication path. Keep consent and saved-copy protection. |
| 5 | Phone as the computer's signer | Feasible after a versioned algorithm-capability extension to our paired link. Keep CAN/PIN/card access on the phone; build documents and obtain timestamps on the computer. Old RSA-only peers must reject RO signing. |
| 6 | CLI, desktop MCP and OS actions | Reuse local document pipelines after the core supports RO. CLI can select the country explicitly; MCP keeps the desktop app's method and native approval. Share/Shortcuts use the same mobile operation and foreground NFC session. |
| 7 | Website document signing | Conditional on each site's API and acceptance rules. The MoldSign localhost protocol is an MD integration, not an established Romanian standard. Keep exact origin policy and native approval; no blanket Romanian-domain allow-list. |
| 8 | Browser/system authentication | A separate integration using the authentication certificate and four-digit PIN. macOS CryptoTokenKit token exposure is plausible; Windows certificate-provider and Linux browser/PKCS#11 integration need their own implementation. Our signing bridge does not provide TLS client authentication. |

Rows 1–4 cover local workflows, starting with PDF signing and verification. Row 5 now includes paired iPhone access from Mac. Rows 6–7 remain deferred. Row 8 now has an experimental iPhone path for HUB MAI only. An Expo/React Native package would be a future distribution wrapper around our own mobile API, not another card-access protocol or an existing eSemnBun surface.

Do not promise qualified signatures from the default card certificate. MAI describes the included certificate as advanced and treats later qualified-certificate provisioning separately. Likewise, no RO card decryption or PUK-unblock capability is established here. The official instructions state that the issued CEI has no user PUK. [MAI certificate and PIN guidance](https://hub.mai.gov.ro/aplicatie-cei)

## What each reference actually supplies

These repositories were inspected as references. Our state machines and adapters are implemented from the protocol contract and standards, without copying their source or adding these SDKs as dependencies.

| Reference and reviewed revision | What it teaches us | Boundary |
| --- | --- | --- |
| [AmSemnat Android](https://github.com/am-semnat/am-semnat-android-sdk/tree/83ba171f1fe97523172a4272521d3382eda060d8) | Android ISO-DEP, PACE through JMRTD/SCUBA, a fresh national-applet PACE session, eDATA and EC signing. | Own code is Apache-2.0; its dependency tree also contains LGPL JMRTD/SCUBA. Inspect `AppletSession.kt`, `SigningReader.kt`, `CardReader.kt` and `ATTRIBUTION.md`. |
| [AmSemnat iOS](https://github.com/am-semnat/am-semnat-ios-sdk/tree/6fe9a56d95e070b00b23687fe131f0e5dfecba9e) | Core NFC session ownership, CAN access and national signing applet selection. | Apache-2.0 wrapper, vendored MIT passport-reader fork, OpenSSL dependency. Inspect `SigningReader.swift`, `PassportReader.swift`, `CardSigner.swift` and `ATTRIBUTION.md`. |
| [AmSemnat Expo/RN](https://github.com/am-semnat/am-semnat-expo-sdk/tree/7bf09488070e8d177619db6813c6b3453a05b471) | Events, cancellation and native SDK packaging. | Apache-2.0 wrapper over the two native SDKs, with their dependencies. It does not create a new NFC implementation. |
| [open-eid NFC Android](https://github.com/open-eid/nfc-Android-lib/tree/c0056ef5c16c281010c04162d78a58adc46a9bd8) | IDEMIA PACE/secure-messaging structure, error handling and synthetic replay tests. | LGPL-2.1-or-later. Current factory recognizes Estonian/Latvian profiles, not RO. `IdemiaWithPace` supports a restricted PACE suite/curve set; do not treat vendor similarity as compatibility. |
| [JMRTD](https://jmrtd.org/) | ICAO/PACE building blocks, `PACEKeySpec`, `PACEProtocol`, `PACEInfo`, secure-messaging wrappers and LDS decoding. | LGPL. Much broader than a CAN handshake library, but does not supply the Romanian national signing applet. AmSemnat Android pins 0.7.42; do not confuse that with the current upstream version. [Scope](https://jmrtd.org/), [license](https://jmrtd.org/license.shtml) |
| [ROCEIConnector](https://github.com/alxrxs/ROCEIConnector/tree/4f570e3040b9e75ce78a22ac89d24bb79d1f53f6) | Public certificate files, PIN/key roles, native contact APDUs and CryptoTokenKit key exposure. | AGPL-3.0-only. Current revision speaks APDUs itself and says it contains no IDEMIA code; an older description of a PKCS#11 wrapper is stale. Contact only. |
| [CEI PDF Signer](https://github.com/sudondream/cei-pdf-signer/tree/d77252ae50f12c2ca7ca8feff58ddb152ec6450f) | A working design for contact-reader PDF signing through separately installed IDEMIA PKCS#11 and pyHanko; slow slot discovery and provider-call deadlines. | MIT app, external middleware still required. Its README's qualified-certificate wording must not override MAI's description of the default advanced certificate. Numeric slot IDs are not portable credential identity. |
| [OpenPACE](https://github.com/frankmorgner/openpace/tree/1108e8d867536f818a9cbadd8c96d1120576687a) | Standards-based PACE/EAC mechanisms and a possible interoperability reference. | Upstream documents GPLv3, not a blanket LGPL license. It supplies cryptographic mechanisms, not a complete PC/SC or Romanian signing driver. [Upstream scope and license](https://frankmorgner.github.io/openpace/) |
| ID Signer 1.6.13 (Graffino, Mac App Store; closed source) | What a program that works with real cards sends and shows: PIN rules, the order of signing commands, no timestamp, the photo over NFC only, the two authorities. | Examined as installed on the owner's Mac: its texts, bundled certificates and the commands of its token extension. No code, text or artwork was taken. |

AmSemnat's inspected signing APIs accept a PDF hash and return a certificate, signed attributes and a card signature. They do not accept and rewrite a complete PDF in those methods. eSemnBun should retain its own PDF/CMS layer. [Android signing result](https://github.com/am-semnat/am-semnat-android-sdk/blob/83ba171f1fe97523172a4272521d3382eda060d8/sdk/src/main/kotlin/ro/amsemnat/sdk/internal/SigningReader.kt), [Expo signing API](https://github.com/am-semnat/am-semnat-expo-sdk/blob/7bf09488070e8d177619db6813c6b3453a05b471/README.md)

## Similar card family, different profile

The following is a source-derived candidate profile, not a physical-card transcript from this project.

| Detail | Current MD implementation | RO candidate from reviewed sources |
| --- | --- | --- |
| National/IAS application | `A000000077030C60000000FE00000500` | Same AID appears in both mobile and contact references |
| Generic application | `E828BD080FD25047656E65726963` | Same AID; this does not distinguish countries |
| Signing certificate | EF `0001` | EF `CE8E` |
| Signing PIN reference | `03` | `05`; six to twelve ASCII characters (six digits as issued), padded to twelve bytes with `FF` |
| Signing key reference | `81` | `8E` |
| Key/signature input | RSA-4096, encoded DigestInfo | P-384 ECDSA, SHA-384 digest; do not send RSA DigestInfo |
| Card signature result | 512 RSA bytes | 96 bytes, fixed-width `r || s`, in the reviewed profile |
| Authentication role | Existing MD policy | Separate certificate EF `CE81`, key `81`, PIN ref `03`; four to twelve digits |
| Contact access | Existing MD mutual authentication and SM | Native contact example uses plaintext APDUs without CAN/PACE |
| Contactless access | Existing MD flow | CAN-based PACE and a protected national-applet session |

RO mobile facts come from [Android `SigningReader`](https://github.com/am-semnat/am-semnat-android-sdk/blob/83ba171f1fe97523172a4272521d3382eda060d8/sdk/src/main/kotlin/ro/amsemnat/sdk/internal/SigningReader.kt) and [iOS `SigningReader`](https://github.com/am-semnat/am-semnat-ios-sdk/blob/6fe9a56d95e070b00b23687fe131f0e5dfecba9e/Sources/AmSemnat/Internal/Vendored/SigningReader.swift); contact/key-role facts come from [CEICard.h](https://github.com/alxrxs/ROCEIConnector/blob/4f570e3040b9e75ce78a22ac89d24bb79d1f53f6/Shared/CEICard/CEICard.h) and [CEICard.m](https://github.com/alxrxs/ROCEIConnector/blob/4f570e3040b9e75ce78a22ac89d24bb79d1f53f6/Shared/CEICard/CEICard.m). Public CAN and PIN lengths are documented by [DGEP](https://dgep.mai.gov.ro/aplicatia-mobila-ro-cei-reader-un-instrument-informatic-destinat-citirii-si-verificarii-datelor-stocate-in-cip-ul-cartii-electronice-de-identitate-cei/) and [the official PIN guide](https://carteadeidentitate.gov.ro/coduri/).

Two differences prevent turning that table directly into a production driver:

1. **Signing command selection differs.** AmSemnat uses an MSE authentication template with algorithm reference `FF200800`, then INTERNAL AUTHENTICATE. ROCEIConnector uses algorithm `04` and tries PSO COMPUTE DIGITAL SIGNATURE before INTERNAL AUTHENTICATE. These may reflect valid interface/profile alternatives; we have not established which. ID Signer, which works with real cards in a reader and over NFC, sends AmSemnat's form first on both and then two signature-template forms, each after a fresh VERIFY. The cores now send that sequence and end with ROCEIConnector's form ("What ID Signer does"). Do not normalize arbitrary digest lengths: the digest is 48 bytes.
2. **Pre-PIN identity ordering needs proof.** Both inspected mobile signers VERIFY before reading the signing certificate. Our app must bind the exact signing certificate before releasing a PIN. Test whether EF `CE8E` is readable after PACE and before VERIFY on a real card. If that is unavailable, this path stays blocked until an independently established pre-PIN binding satisfies the same guarantee. Do not weaken the guard or use a saved MD PIN.

## NFC implementation boundary

Read and bound EF.CardAccess, select an explicitly supported PACE mechanism/domain parameter set, establish the tunnel using the supplied CAN, then select the national signing application. AmSemnat separates the eMRTD access used to learn parameters from the national-applet session; a secure-messaging state from one application must not be carried into another by assumption. Its national-session helper makes the wrapper lifecycle explicit. [Android applet session](https://github.com/am-semnat/am-semnat-android-sdk/blob/83ba171f1fe97523172a4272521d3382eda060d8/sdk/src/main/kotlin/ro/amsemnat/sdk/internal/AppletSession.kt), [iOS bootstrap](https://github.com/am-semnat/am-semnat-ios-sdk/blob/6fe9a56d95e070b00b23687fe131f0e5dfecba9e/Sources/AmSemnat/Internal/Vendored/PassportReader.swift)

PACE's curve and cipher suite are not determined by the signing key's P-384 curve. Parse the advertised parameters and fail on unsupported combinations. The open-eid reference currently restricts its IDEMIA implementation to ECDH-GM/AES-256 with certain 256-bit curves; it is not a universal PACE engine. Use the published protocol as the implementation basis. [Reference restrictions](https://github.com/open-eid/nfc-Android-lib/blob/c0056ef5c16c281010c04162d78a58adc46a9bd8/libs/id-card-lib/src/main/java/ee/ria/DigiDoc/idcard/IdemiaWithPace.java), [BSI TR-03110](https://www.bsi.bund.de/dok/TR-03110-en)

Implement orchestration ourselves over maintained cryptographic primitives. Do not implement new elliptic-curve arithmetic. CryptoKit has P-384 signing/verification, but its ordinary key-agreement API alone does not supply the arbitrary point operations needed by a general PACE mapping. The working-tree implementation selects OpenSSL through `CEICrypto`; Apple framework packaging/linking remains to be validated. Other platforms' provider work is deferred. [Apple P384 API](https://developer.apple.com/documentation/cryptokit/p384)

The installed Xcode 27.2 iPhone SDK also exposes `.pace` polling (iOS 16+) and `supportsPACE` (iOS 26.4+). These concern discovery; no public handshake/secure-messaging implementation was found in the inspected CoreNFC/CryptoTokenKit headers. They do not remove our PACE implementation requirement. `.pace` polling needs the `PACE` entitlement and has version-specific combination rules; the current signing session uses `.iso14443`. Choose discovery deliberately without changing the MD path or raising the existing iOS 17 deployment target by accident. The app already declares the national, Generic and eMRTD AIDs; adding those same strings again is not the integration. [Apple supportsPACE availability](https://developer.apple.com/documentation/corenfc/nfciso7816tag/supportspace), [Apple polling options](https://developer.apple.com/documentation/corenfc/nfcpollingoption)

Keep the existing one-presentation-per-batch policy, cancellation ownership, bounded APDUs and terminal handling of lost replies. No automatic CAN/PACE/PIN/signature retry, no implicit BAC fallback for RO signing and no fallback to the MD driver. Whether a verified RO PIN/session can authorize several signatures is a hardware acceptance question; shared UI collection does not prove card-side batch authorization.

## Reuse and changes in this repository

The table inventories eventual port boundaries. The current implementation covers both Apple apps, the Windows WinUI contact driver and the GNOME contact path. The paired-phone protocol, Kotlin and CLI/MCP changes are deferred. Shared Swift changes still need regression coverage for their existing consumers.

| Boundary | Current code | Required adaptation |
| --- | --- | --- |
| Credential routing | Swift `Card/SigningCredential.swift`, `Services/SigningService.swift`; Kotlin `card/UsbSigningToken.kt`, `application/SigningService.kt`; C# `Services/SigningService.cs` | Introduce an explicit card profile/credential capability. Unrecognized eIDs currently fall into MD authentication; RO must be recognized and selected before that branch. Keep token profiles independent. |
| Card protocol | Swift `Card/Card.swift`, Kotlin `card/CosmoXCard.kt`, C# `Card/CosmoXCard.cs` | Preserve these as MD drivers. Add separate RO contact and PACE session handling over existing transports. |
| PAdES/CMS | Swift `Formats/Signing.swift`, Kotlin `formats/PadesCmsSigner.kt`, C# `Signing/PadesSigner.cs` | Replace the RSA-only signature callback with a typed algorithm/digest request. Add SHA-384, EC verification, canonical attributes and ECDSA CMS encoding. Preserve append-only PDF and ByteRange rules. |
| XML | Swift `Formats/XAdES.swift`, Kotlin `formats/XadesDocumentSigner.kt`, C# `Signing/XadesSigner.cs` | Separate document digest, signature algorithm and encoding. XMLDSig ECDSA uses fixed-width `r || s`; CMS uses DER INTEGER pairs. [XMLDSig ECDSA](https://www.w3.org/TR/xmldsig-core1/#sec-ECDSA), [ECDSA identifiers](https://datatracker.ietf.org/doc/html/rfc5758#section-3.2) |
| Trust | Swift `Formats/ChainCerts.swift`, `Formats/Validation.swift`, `Network/TrustServices.swift`; Kotlin `formats/OfflineValidator.kt`, `network/MdTrustServices.kt`; C# `Signing/Validator.cs`, `Signing/TrustServices.cs` | Chain selection from the signer, explicit anchors and issuer revocation endpoints. Remove MD chain/service assumptions from the generic path; retain the MD profile. Reuse TOK-04/TOK-05 rather than create competing implementations. |
| Mobile orchestration | Apple `Apps/iOS/Services/NFCSigningSession.swift`; Android `app/.../nfc/NfcSignDocuments.kt` | Country-specific inputs: CAN plus signing PIN for RO; perform exact identity binding inside the one NFC connection. Include the required AID declarations and profile/session state. |
| Identity/photo | Swift `Card/TravelDocumentReader.swift`, `IdentityDocument.swift`, `IdentityDocumentIntegrity.swift` and corresponding Kotlin/C# identity modules | MD travel access currently uses BAC and an `MDA`/IDNP holder rule. Add RO CAN/PACE, `ROU`/CNP rules and a separately established link to the signing identity. Do not relabel an MD saved preview. |
| Phone relay | `spec/phone-signer.md`; Swift `PhoneSignerMessages.swift`, Kotlin/C# `PhoneSignerDigestPolicy` | Present protocol accepts only RSA SHA-1/SHA-256 DigestInfo and verifies with RSA. Add negotiated, versioned ECDSA/SHA-384 capability and typed inputs; do not reinterpret an old field as a bare hash. |
| Settings | Apple `AppPreferencesStore`/`AppPreferences`; Android settings preferences/`AppSettings.kt`; GNOME `Domain/AppSettings.swift`; Windows `DesktopPreferences.cs` and both Settings pages | Implement the [country-profile contract](../spec/country-profiles.md), migrations, in-flight-operation behavior and localized country/credential wording. |
| Windows compatibility | `windows/legacy/Core/MoldSign.Legacy.Core.csproj` | It links shared card/signing sources and supplies legacy crypto backends. Source compatibility is not sufficient: test net461, x86/x64, actual Framework runtime and provider support before advertising parity. |

The original iPhone integration points were `MobileSettingsView.swift` and `AppModel` for country selection, `ReaderMonitor.swift` for USB discovery, `NFCSigningSession.swift`/`NFCDocumentSigner` for the one NFC connection, and `CoreDocumentSigner.swift` for document/output dispatch. `PINCoordinator.swift`/`PinRequest.swift` need a credential-role policy: the existing eID prompt accepts 4–8 numeric characters, which is not the RO six-ASCII-digit contract. Do not mark the RO eID as an experimental USB token to reuse a token PIN prompt.

`NFCDocumentSigner` currently calls the MD-only `ContactlessCertificateReader`, then creates a new `SigningService` for each document on the shared connection. A RO integration must preserve the PACE channel and SSC inside the batch's credential session; it cannot restart PACE for each document as an incidental consequence of service construction. Preserve exact identity checks for every use and stop after an uncertain command outcome.

The apps show one "PDF signature" choice; what it holds follows the card: with a timestamp for a Moldovan card, without for a CEI, and no label claims a timestamp for the latter. Both NFC and USB use the same algorithm, format and timestamp policy.

CMS must encode the algorithm appropriate to the signer certificate, including ECDSA AlgorithmIdentifier parameter rules and raw/DER conversion. A card's signature algorithm, an issuer certificate's signature algorithm and the RFC3161 token's algorithm are distinct. Check all three independently. [RFC 5758](https://datatracker.ietf.org/doc/html/rfc5758#section-3.2)

## Trust, timestamps and country presentation

Two Romanian trust domains must remain separate: the CEI signing-certificate chain and the ICAO CSCA/Document Signer chain used for chip data. The SDK documentation identifies their different roles and official publication points. Obtain and fingerprint public anchors from those official sources before bundling; do not promote a root found inside a signed document to trust. The MAI authorities bundled for HUB client authentication are scoped to that operation. PDF and chip-data trust policies remain open. [AmSemnat trust-domain notes](https://github.com/am-semnat/am-semnat-expo-sdk/blob/7bf09488070e8d177619db6813c6b3453a05b471/README.md), [MAI signing-chain download page](https://hub.mai.gov.ro/aplicatie-cei), [DGP CSCA publication](https://pasapoarte.mai.gov.ro/csca.html)

Do not use the MD TSA for a RO signature: it is the Moldovan authority's service, and Romanian and European validators do not trust its tokens. RO signatures are the baseline profile, without a timestamp, as ID Signer's are. A timestamp profile would need a selected provider, a validated token signature and chain and a matching message imprint. A timestamp cannot change an advanced signer certificate into a qualified one. XAdES-C needs the actual issuer's revocation data, rather than the MD endpoints and duplicated vendor OCSP behavior.

Country is the card's issuing-country preference, not UI language, physical location or trust proof. RO output uses a neutral reason and omits inferred location. The Swift text appearance uses a navy rule. The handwritten appearance uses only the chip image. The existing MD `/Location(Moldova)` and emblem defaults must not leak into new RO output. Verification inspects every signature independently of the selected country, including a PDF signed by both MD and RO identities.

## Delivery order and acceptance

The work is tracked as RO-01…RO-20 in [PLAN.md](../PLAN.md). Steps 1 to 3 and the platform part of step 6 are done with simulated cards (RO-20); steps 4 and 5 wait for a card. The sequence as planned:

1. Define the iPhone country/profile/capability behavior, then implement Swift EC CMS/verification and explicit trust/format policy with synthetic MD/RO fixtures. This can progress without a card. Produce fixtures with independent cryptographic tools, including negative and mixed-signature cases.
2. Implement a separate RO driver and simulated card, with explicit contact and contactless session policies. Add contact discovery over `TKSmartCardTransport` and CAN/PACE over `NFCISO7816Transport`. Select an evidenced signing command path per interface; do not guess between the references' different MSE/signature paths.
3. Done on Apple: the ordinary PIN sheet carries the CEI's rules and the CAN row in the existing NFC/reader choice. Bind the certificate before one VERIFY in either method. Retain one NFC presentation and one owned PACE channel for the batch. Incomplete actions explain their status before collecting credentials.
4. With a CEI available, confirm public discovery/contact signing and NFC CardAccess/national-app transition/pre-PIN certificate access on the iPhone. Then the owner performs successful PDF signing through **both NFC and USB**, with independent CMS/tamper checks. Record real batch behavior separately. Do not deliberately submit a wrong PIN. An RF failure after a PIN/signature command is an unknown outcome and is not retried.
5. Accept shared saved-card/Face ID behavior across reader and NFC, preserve MD data and test a Moldovan and a Romanian card side by side (two readers, and one after the other in one reader). Validate Share/Open With and any enabled Shortcuts through the same local pipeline. XML and eDATA/eMRTD reading are later iPhone increments with their own checks.
6. Extend the shared profile and contact driver to Mac, then negotiate paired iPhone support. Windows and GNOME use local USB readers. CLI/MCP, desktop contactless readers and general website authentication remain outside the first phase.

Required automated acceptance includes wrong-country/profile rejection before PIN, role isolation, no MD-account migration to RO, bounded malformed CardAccess/certificate/SM inputs, unsupported PACE suites, single-use signature callbacks, cancellation/lost-response handling, EC signature encodings, independent verification, timestamps, mixed certificates and preservation of the existing MD PDF/bridge/vector behavior. Use original synthetic fixtures and the existing MD simulator; do not use the physical MD card to experiment with RO commands.

State on 2027-01-01: every platform recognises the card and serves it through the ordinary flow, checked by the simulated-card suites and by builds of all five apps. No physical CEI has been used on any platform; what only a card can settle is listed under "Not known without a card".

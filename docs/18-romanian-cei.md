# Romanian CEI: feasibility and integration

The experimental profile covers **iPhone NFC and USB, Mac USB, Windows WinUI USB and GNOME USB**. The owner has no Romanian CEI yet. The tests use fictional certificates and virtual card transports. The native clients implement the protocol independently of the reference SDKs. OpenSSL supplies Swift cryptographic primitives and .NET supplies the Windows primitives.

The target is the new Romanian electronic identity card (CEI) issued from 2025. The official middleware page explicitly distinguishes it from the earlier Cluj pilot. Pilot cards need a separate profile and evidence; the plastic identity card without a chip is outside this work. [MAI middleware and generation guidance](https://hub.mai.gov.ro/aplicatie-cei)

## Apple scope and iPhone paths

The first phase now covers **macOS and iOS**. The [Apple parity matrix](20-romanian-cei-apple.md) covers Mac USB, paired iPhone access and CAN scanning. Mac uses PC/SC for local contact readers. The first milestone is Settings → Card country (MD/RO), certificate discovery, PDF signing and independent verification through both methods. NFC and reader choice remain available with a reader attached. Android, CLI/MCP and general system authentication are deferred. The owner also requested a dedicated HUB MAI login.

| iPhone method | Existing transport to retain | RO-specific work | Inputs for signing |
| --- | --- | --- | --- |
| NFC | `NFCTagReaderSession` → `NFCISO7816Transport` | CAN/PACE, national-app session, pre-PIN signing-certificate binding | Six-digit CAN plus six-digit signing PIN |
| USB contact reader | `TKSmartCardSlotManager` → `TKSmartCardTransport` | Native RO certificate/key/PIN APDUs; no MD mutual-authentication fallback | Six-digit signing PIN; no CAN for the evidenced contact profile |

Both methods feed one Swift RO credential/document pipeline. A macOS CryptoTokenKit token extension and a desktop PKCS#11 binary are not the iPhone integration mechanism. The existing app already uses CryptoTokenKit reader slots; the RO contact protocol can be implemented over that same raw APDU transport, subject to physical acceptance. [Apple smart-card slots](https://developer.apple.com/documentation/cryptotokenkit/tksmartcardslotmanager), [Apple NFC APDUs and application selection](https://developer.apple.com/documentation/corenfc/nfciso7816tag)

USB-C and Lightning are separate hardware checks. A USB-C iPhone needs a reader recognized by iOS; a Lightning iPhone may need the powered camera adapter used by the current reader flow. Existing MD acceptance does not prove the RO card/reader/power combination. Verify the actual iPhone, iOS version, adapter and reader without installing any desktop middleware.

Four candidate iPhone workflows are PDF signing, XML signing, document verification and identity reading/saved cards. PDF signing and verification come first; XML and identity reading follow separately. Share/Open With and Shortcuts are entry points to those workflows. Each must return to the foreground app for NFC; Core NFC is unavailable inside app extensions. [Apple Core NFC scope](https://developer.apple.com/documentation/corenfc/)

## Working-tree implementation

- Settings has an off-by-default **Romanian eID support (experimental)** toggle. Enabling reveals the MD/RO selector; disabling restores MD through the existing country-change transition and hides the selector. An older stored RO country cannot activate the feature while the toggle is off. The choice remains independent of language and method. An operation freezes its country; changing country clears transient identities/authorizations and rejects old discovery callbacks while preserving saved MD data.
- `RomanianCEICard` is an original driver. iPhone USB uses the existing local CryptoTokenKit transport and the contact reference's PSO path. NFC bootstraps EF.CardAccess, selects the national application, establishes CAN/PACE, reads the signing certificate inside that tunnel and uses the mobile reference's INTERNAL AUTHENTICATE path. There is no automatic command/profile fallback.
- `PACE` and `PACESecureTransport` implement ECDH Generic Mapping, supported AES-128/192/256 suites, parameter IDs 12/13/15/16, token verification, SSC/IV/MAC handling and bounded protected responses. `CEICrypto` wraps OpenSSL primitives, validates points/keys and owns ephemeral EC scalars. Card protocol/session code stays in Swift.
- The existing PDF update writer has a reusable internal document-building path. A separate RO CMS builder creates SHA-384/P-384 baseline output, verifies the returned signature, omits inferred location and MD certificates/services, and uses neutral stamp defaults. The validator handles mixed RSA/SHA-256 and ECDSA/SHA-384 signers independently; RO chain trust remains false until a trust policy is configured.
- The iPhone flow freezes one PDF's bytes, collects a manual six-digit signing PIN and, for NFC, a scanned or manually entered CAN with editable review; binds the certificate before VERIFY; signs once and writes a new output. Backgrounding/cancellation ends the operation. USB and NFC have separate access steps and share the RO document profile. RO PINs are not saved in this first increment. Website document signing, computer integrations, PIN changes, identity reads, XML and batches stay unavailable under RO.
- New synthetic tests cover original contact and encrypted NFC peers, public discovery, exact PIN rules/roles, binding before VERIFY, rejected PINs, unsupported PACE data, bad tokens/MACs, EC encodings, PDF tampering, mixed signatures and neutral stamps. The test certificate is original and uses the intentionally public P-384 scalar 1; no private-key file is retained.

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

The experimental setting defaults to MD. Enable Romanian eID support and select Romania to use CEI. Windows and GNOME offer baseline PDF signing without a visible stamp. GNOME limits each approval to one PDF. Hardware acceptance, physical pre-PIN certificate access and RO signing-chain trust remain open.

## HUB MAI login

The official login page links to the CEI help page, which describes a desktop workflow with IDPlugManager and a four-digit authentication PIN. The phone warning describes that workflow. The experimental Apple client implements the certificate exchange directly. The [action matrix](19-hub-mai-iphone-plan.md) covers USB, NFC and the browser session. [HUB login](https://hub.mai.gov.ro/site/login), [MAI CEI instructions](https://hub.mai.gov.ro/site/about-cei)

A public HTTP/1.1 GET to `https://cei-auth-hub.mai.gov.ro/site/autentificare-cei` negotiated TLS 1.2. After the request, the server sent a HelloRequest and a CertificateRequest during renegotiation. It advertised ECDSA/SHA-384 and named RO CEI MAI Sub-CA and RO CEI MAI Root-CA. Without a client identity it returned HTTP 302 to `https://cei-auth-hub.mai.gov.ro/index.php/site/about-cei`. This observation establishes the certificate challenge only.

LinuxSign launches Chromium with a dedicated PKCS#11 module for this endpoint. The contact implementations identify EF `CE81`, authentication key `81` and PIN reference `03`. The native driver checks the exact certificate again before the single VERIFY, then uses MSE SET for authentication and INTERNAL AUTHENTICATE on the 48-byte transcript digest. It verifies the resulting P-384 signature before returning DER to TLS. These are independent implementations used as protocol references. [LinuxSign HUB workflow](https://github.com/KiralyCraft/ArchROEIDSign/blob/638f394a1c862c5b9045f6e838b48c9d3042e04a/README.md#mai-hub-login), [LinuxSign authentication profile](https://github.com/KiralyCraft/ArchROEIDSign/blob/638f394a1c862c5b9045f6e838b48c9d3042e04a/scripts/build_rocei_pkcs11.py), [rocei_cli PKCS#11](https://github.com/hofill/rocei_cli/blob/7a7f1c8b378d926b4992097f76cfaf760e61d5fb/rocei_pkcs11/src/rocei_pkcs11.c), [ROCEIConnector contact driver](https://github.com/alxrxs/ROCEIConnector/blob/4f570e3040b9e75ce78a22ac89d24bb79d1f53f6/Shared/CEICard/CEICard.m)

The app checks the client certificate against the bundled MAI root and intermediate. The official archive SHA-256 matched the published Arch package checksum `b121c025d836fefadaf94c0dcfe0f24427c72b46b587de27ec2e77e0da115feb`. Extracted DER SHA-256 digests are listed below. [MAI certificate download](https://hub.mai.gov.ro/cei/info/descarca-cert), [Arch package](https://github.com/galagithub/ro-cei-cert-aur/blob/main/PKGBUILD)

- `RO-CEI-root.der` — `b7a766f52218c8083e936f9ab085e97c67671ecd4fd3069b641c638072e44b1d`
- `RO-CEI-sub.der` — `b512f92a6d156008d93ab5ff9690be874afc3401ce0306f477f187799593da80`

Enable Romanian eID support, choose Romania, then open Browser → HUB MAI. The native action shows the reader and authentication identity before collecting the PIN. A dedicated OpenSSL client checks the server with Apple system trust and hostname validation before providing the client certificate. The key stays on the card. The contact references establish the USB path. NFC login needs evidence for the national authentication command inside PACE. [OpenSSL client certificate callback](https://docs.openssl.org/3.6/man3/SSL_CTX_set_client_cert_cb/), [OpenSSL verification callback](https://docs.openssl.org/3.6/man3/SSL_CTX_set_cert_verify_callback/)

The experimental handoff accepts one direct HTTP 302 or 303 Location on HTTPS hub.mai.gov.ro. WebKit loads that URL using its own session. The native client discards response cookies and bodies. Acceptance requires confirming the OpenSSL external-key callback on each Apple platform, the authenticated return format and the resulting signed-in HUB session. If the portal requires cookies or another step, capture the flow with the owner's consent before extending it. Keep credentials, personal data, session URLs and cookies out of logs.

## Platform map

Across the Apple scope and later platforms, there are **seven platform/transport candidates in total**: NFC on iPhone and Android phones, plus contact readers on macOS, iOS/iPadOS, Android, Windows and Linux. Three desktop contactless-reader paths could follow. These are implementation targets, not tested compatibility claims. Tablets depend on their actual reader/NFC hardware; iPad should use a reader or a paired phone. The following map is retained as research context, not an instruction to port this phase.

| Platform family | Contact reader | Phone NFC | External contactless reader | Existing surface to adapt |
| --- | --- | --- | --- | --- |
| macOS | Strong candidate | Through paired phone | Later, PC/SC plus PACE | Native app, CLI, desktop MCP |
| iOS/iPadOS | Candidate through CryptoTokenKit | iPhone candidate | No initial commitment | Native app, Share, Shortcuts, phone signer |
| Android | Candidate through our USB CCID transport | Strong candidate | No initial commitment | Native app, Share/shortcuts, phone signer |
| Windows | Strong candidate | Through paired phone | Later, PC/SC plus PACE | WinUI app, CLI, desktop MCP; WPF compatibility build separately |
| Linux | Strong candidate | Through paired phone | Later, PC/SC plus PACE | GNOME app, CLI, desktop MCP |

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

AmSemnat's inspected signing APIs accept a PDF hash and return a certificate, signed attributes and a card signature. They do not accept and rewrite a complete PDF in those methods. eSemnBun should retain its own PDF/CMS layer. [Android signing result](https://github.com/am-semnat/am-semnat-android-sdk/blob/83ba171f1fe97523172a4272521d3382eda060d8/sdk/src/main/kotlin/ro/amsemnat/sdk/internal/SigningReader.kt), [Expo signing API](https://github.com/am-semnat/am-semnat-expo-sdk/blob/7bf09488070e8d177619db6813c6b3453a05b471/README.md)

## Similar card family, different profile

The following is a source-derived candidate profile, not a physical-card transcript from this project.

| Detail | Current MD implementation | RO candidate from reviewed sources |
| --- | --- | --- |
| National/IAS application | `A000000077030C60000000FE00000500` | Same AID appears in both mobile and contact references |
| Generic application | `E828BD080FD25047656E65726963` | Same AID; this does not distinguish countries |
| Signing certificate | EF `0001` | EF `CE8E` |
| Signing PIN reference | `03` | `05`; six ASCII digits, padded to twelve bytes with `FF` in the references |
| Signing key reference | `81` | `8E` |
| Key/signature input | RSA-4096, encoded DigestInfo | P-384 ECDSA, SHA-384 digest; do not send RSA DigestInfo |
| Card signature result | 512 RSA bytes | 96 bytes, fixed-width `r || s`, in the reviewed profile |
| Authentication role | Existing MD policy | Separate certificate EF `CE81`, key `81`, PIN ref `03`; four digits |
| Contact access | Existing MD mutual authentication and SM | Native contact example uses plaintext APDUs without CAN/PACE |
| Contactless access | Existing MD flow | CAN-based PACE and a protected national-applet session |

RO mobile facts come from [Android `SigningReader`](https://github.com/am-semnat/am-semnat-android-sdk/blob/83ba171f1fe97523172a4272521d3382eda060d8/sdk/src/main/kotlin/ro/amsemnat/sdk/internal/SigningReader.kt) and [iOS `SigningReader`](https://github.com/am-semnat/am-semnat-ios-sdk/blob/6fe9a56d95e070b00b23687fe131f0e5dfecba9e/Sources/AmSemnat/Internal/Vendored/SigningReader.swift); contact/key-role facts come from [CEICard.h](https://github.com/alxrxs/ROCEIConnector/blob/4f570e3040b9e75ce78a22ac89d24bb79d1f53f6/Shared/CEICard/CEICard.h) and [CEICard.m](https://github.com/alxrxs/ROCEIConnector/blob/4f570e3040b9e75ce78a22ac89d24bb79d1f53f6/Shared/CEICard/CEICard.m). Public CAN and PIN lengths are documented by [DGEP](https://dgep.mai.gov.ro/aplicatia-mobila-ro-cei-reader-un-instrument-informatic-destinat-citirii-si-verificarii-datelor-stocate-in-cip-ul-cartii-electronice-de-identitate-cei/) and [the official PIN guide](https://carteadeidentitate.gov.ro/coduri/).

Two differences prevent turning that table directly into a production driver:

1. **Signing command selection differs.** AmSemnat uses an MSE authentication template with algorithm reference `FF200800`, then INTERNAL AUTHENTICATE. ROCEIConnector uses algorithm `04` and tries PSO COMPUTE DIGITAL SIGNATURE before INTERNAL AUTHENTICATE. These may reflect valid interface/profile alternatives; we have not established which. Select one evidenced command path per profile. Do not reproduce the fallback loop or normalize arbitrary digest lengths.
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

`SignFormat` exposes `padesB` for CEI and `padesT` for MD; do not silently produce a non-timestamped PDF while displaying PAdES-T. Both NFC and USB must use the same algorithm, format and timestamp policy.

CMS must encode the algorithm appropriate to the signer certificate, including ECDSA AlgorithmIdentifier parameter rules and raw/DER conversion. A card's signature algorithm, an issuer certificate's signature algorithm and the RFC3161 token's algorithm are distinct. Check all three independently. [RFC 5758](https://datatracker.ietf.org/doc/html/rfc5758#section-3.2)

## Trust, timestamps and country presentation

Two Romanian trust domains must remain separate: the CEI signing-certificate chain and the ICAO CSCA/Document Signer chain used for chip data. The SDK documentation identifies their different roles and official publication points. Obtain and fingerprint public anchors from those official sources before bundling; do not promote a root found inside a signed document to trust. The MAI authorities bundled for HUB client authentication are scoped to that operation. PDF and chip-data trust policies remain open. [AmSemnat trust-domain notes](https://github.com/am-semnat/am-semnat-expo-sdk/blob/7bf09488070e8d177619db6813c6b3453a05b471/README.md), [MAI signing-chain download page](https://hub.mai.gov.ro/aplicatie-cei), [DGP CSCA publication](https://pasapoarte.mai.gov.ro/csca.html)

Do not use the MD TSA automatically for a RO signature. First implement an explicit baseline profile, then a timestamp profile with a selected provider, validated token signature/chain and matching message imprint. A timestamp cannot change an advanced signer certificate into a qualified one. XAdES-C needs the actual issuer's revocation data, rather than the MD endpoints and duplicated vendor OCSP behavior.

Country is the card's issuing-country preference, not UI language, physical location or trust proof. RO output should initially use a neutral stamp and reason and omit inferred location; retain the user's custom artwork/text choices. The existing MD `/Location(Moldova)` and emblem defaults must not leak into new RO output. Verification inspects every signature independently of the selected country, including a PDF signed by both MD and RO identities.

## Delivery order and acceptance

The Apple work is tracked as RO-01…RO-14 in [PLAN.md](../PLAN.md). Recommended sequence:

1. Define the iPhone country/profile/capability behavior, then implement Swift EC CMS/verification and explicit trust/format policy with synthetic MD/RO fixtures. This can progress without a card. Produce fixtures with independent cryptographic tools, including negative and mixed-signature cases.
2. Implement a separate RO driver and simulated card, with explicit contact and contactless session policies. Add contact discovery over `TKSmartCardTransport` and CAN/PACE over `NFCISO7816Transport`. Select an evidenced signing command path per interface; do not guess between the references' different MSE/signature paths.
3. Wire Settings → Card country, RO role-aware PIN prompts and CAN collection into the existing NFC/reader choice. Bind the certificate before one VERIFY in either method. Retain one NFC presentation and one owned PACE channel for the batch. Incomplete actions explain their status before collecting credentials.
4. With a CEI available, confirm public discovery/contact signing and NFC CardAccess/national-app transition/pre-PIN certificate access on the iPhone. Then the owner performs successful PDF signing through **both NFC and USB**, with independent CMS/tamper checks. Record real batch behavior separately. Do not deliberately submit a wrong PIN. An RF failure after a PIN/signature command is an unknown outcome and is not retried.
5. Accept shared saved-card/Face ID behavior across reader and NFC, preserve MD data and test switching country with an attached reader. Validate Share/Open With and any enabled Shortcuts through the same local pipeline. XML and eDATA/eMRTD reading are later iPhone increments with their own checks.
6. Extend the shared profile and contact driver to Mac, then negotiate paired iPhone support. Windows and GNOME use local USB readers. CLI/MCP, desktop contactless readers and general website authentication remain outside the first phase.

Required automated acceptance includes wrong-country/profile rejection before PIN, role isolation, no MD-account migration to RO, bounded malformed CardAccess/certificate/SM inputs, unsupported PACE suites, single-use signature callbacks, cancellation/lost-response handling, EC signature encodings, independent verification, timestamps, mixed certificates and preservation of the existing MD PDF/bridge/vector behavior. Use original synthetic fixtures and the existing MD simulator; do not use the physical MD card to experiment with RO commands.

This change now includes the experimental implementation and original synthetic tests described above. No application builds, test execution or hardware checks were run. The owner runs builds/tests under the standing working rules.

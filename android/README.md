# eSemnBun for Android

The public name is **eSemnBun** (docs/10 §0.2b, UX-12): launcher label, home title, bridge notification, About, and
the packaged files `eSemnBun-<version>.apk` / `.aab` (`scripts/package-android.sh`; without a release key they keep a
`-debugsigned` / `-unsigned` suffix). The codename stays in code: applicationId and packages `md.moldsign.*`, module
names, `Theme.MoldSign`, DataStore / Keystore aliases. "MoldSign" also stays where it means the vendor (the STISC
suite, the bridge protocol).

Gradle project for the Android port (PLAN.md **F-12**, then the **AND-\*** items). It follows the
contracts in [`docs/09-architecture.md`](../docs/09-architecture.md) (layers, `ApduTransport`,
`CosmoXCard` flow, error taxonomy, PinVault, bridge origin policy) and the screen spec in
[`docs/10-design-system.md`](../docs/10-design-system.md) §4.5. The Swift `MoldSignKit` is the reference;
this is a line-by-line port gated by [`spec/vectors/card-crypto.json`](../spec/vectors/card-crypto.json).

## Modules

| Module | Kind | Package | Contents |
|---|---|---|---|
| `:core` | Kotlin/JVM library, no Android deps | `md.moldsign.core` | `Hex`, `Aes` (javax.crypto ECB/CBC, NoPadding), `Cmac` (RFC 4493), `Iso9797`, `Sha`, `DigestInfo`, `SecureChannel`, `CosmoXCard` (incl. the identity guard), `ApduTransport`, `CardError` (incl. `CardChanged`), `BridgeOriginPolicy`, `BridgeServer` (loopback HTTP/1.1), `SigningService` / `CardSigningService` (per-reader sessions), `Wallet.kt` (`ReaderSlot`, `CardGenerations`, `WalletState`, `StatusLight`), models, the format signers (`PadesCmsSigner`, `XadesDocumentSigner`), `MdTrustServices` (TSA / CRL / OCSP over HTTP, one retry for the gateways' idle 502s), `OfflineValidator` + `Verdict`, and the browser bridge (`BridgeTls`, `SigningBridgeRoutes`) |
| `:transport-usb` | Android library | `md.moldsign.transport.usb` | `Ccid` (pure framing + class-descriptor parser), `CcidTransport : ApduTransport` over USB bulk endpoints, `UsbReaderMonitor` (every attached reader: attach/detach, permission, slot polling, card generations → `StateFlow<List<ReaderSlot>>`; sessions routed by reader id), `res/xml/device_filter.xml` |
| `:app` | Compose + Material 3 app | `md.moldsign.app` | Design v2 (docs/10 §0): theme from the design tokens (dynamic color, brand fallback), edge-to-edge `Scaffold` with `TopAppBar` + status light chip + `NavigationBar` (Semnează · Verifică · Browser · Card), card wallet, document list + FormatChip, `ExtendedFloatingActionButton`, keyboard-aware PIN dialog, ConnectionGuide, `BridgeService` (foreground `connectedDevice`, notification = status light), `PinVault` (Keystore AES-GCM + BiometricPrompt), ro/en/ru keyed resources, debug-only demo mode |

The bridge allow-list is not copied: `:core` packages `../spec/bridge/allowed-origins.properties` into its jar
(`md/moldsign/core/allowed-origins.properties`, loaded by `BridgeOriginPolicy.bundled()`).

## Build and test

Requirements: Android SDK at the path in `local.properties` (`sdk.dir=…`, gitignored, create it per machine)
and a JDK 17 installed. `gradle/gradle-daemon-jvm.properties` selects a JDK 17 daemon. If Gradle
cannot find one, or the launcher's default Java is unsupported, set `JAVA_HOME` to JDK 17.

```bash
cd android
./gradlew :core:test                    # vectors, card simulator, origin policy, HTTP server (JVM)
./gradlew :transport-usb:testDebugUnitTest  # CCID framing + descriptor parsing (JVM)
./gradlew :app:assembleDebug            # app/build/outputs/apk/debug/app-debug.apk
./gradlew :app:lintDebug
```

Toolchain: Gradle 9.9.2, AGP 9.5.3, Kotlin 2.4.21 (Compose compiler plugin 2.4.21), Compose BOM 2026.11.01
(Material 3 1.4.0), minSdk 26, compile/target SDK 36. Versions are in `gradle/libs.versions.toml`.

### Optimized releases and edge-to-edge

Release builds enable R8 shrinking, optimization and obfuscation using
`proguard-android-optimize.txt`, plus R8's optimized resource shrinking. AGP 9 enables the integrated
code/resource optimizer by default, and `android.r8.optimizedResourceShrinking=true` records the
release policy explicitly. Android modules use AGP's built-in Kotlin; only `:core` applies the
Kotlin/JVM plugin, and both compiler paths target JVM 17. Debug stays unminified. AndroidX/Compose
consumer rules cover their dynamic entry points; avoid package-wide keep rules that defeat optimization.
The bridge allow-list and TLS identity use absolute classpath paths to survive class/package renaming.

Build the optimized artifacts with `./gradlew :app:assembleRelease :app:bundleRelease :app:lintRelease`.
Keep `app/build/outputs/mapping/release/mapping.txt` with the exact build for crash retracing.
Inspect the final Release APK/AAB rather than only Debug: check localized screens, launcher/splash,
widget, USB device filter, notifications, document/PDF stamp assets, and embedded-browser/TLS resources.
Keep R8/resource-shrinking metadata and compare it with the previous artifact; Play's advisory applies
to an uploaded version and cannot clear merely because local configuration changed.
For distribution use `../scripts/package-android.sh` and the existing upload key. Before rollout,
exercise startup, saved PIN/biometrics, reader/NFC signing, browser authentication, PDF stamps,
file protection, document sharing and the widget in the optimized Release APK. Debug checks alone
do not prove R8 compatibility. Inspect the uploaded AAB's DEX percentages in Play Console; the source
configuration alone does not establish that the minimum scores have been met.

### AppGallery edition

Both Android editions offer **In app** and **External browser**. Users can sign in to MPass with
their eID inside eSemnBun using NFC or a connected card reader. Both builds compile
`app/src/embeddedBrowser`, link `androidx.webkit` and run the same browser tests. The app keeps
its WebView profile across launches. Upgrading cannot restore cookies or site data that an earlier
release deleted, so users may need to sign in again.

The packages share the application ID, version code and signing key. Gradle selects an edition
marker from `app/src/standard/assets` or `app/src/appgallery/assets`. The default build produces
the standard APK and AAB for distribution. Use `-PappGallery=true` for the Huawei APK. Its build
outputs and R8 mapping stay under `app/build/appgallery/`. From the `android/` directory, run
the same browser and login checks as CI before inspecting the unsigned APK.

```bash
./gradlew -PappGallery=true :app:testDebugUnitTest \
  --tests 'md.moldsign.app.ui.BrowserAndLayoutUiTest' \
  --tests 'md.moldsign.app.ui.DesktopLoginUiTest' \
  --tests 'md.moldsign.app.infrastructure.DesktopLoginPolicyTest'
./gradlew -PappGallery=true :app:assembleRelease
python3 ../scripts/android_edition.py --expect appgallery app/build/appgallery/outputs/apk/release/app-release-unsigned.apk
```

`scripts/package-android.sh` checks both editions before and after signing. The package inspector
`scripts/android_edition.py` reads `assets/esemnbun-edition.txt` (`base/assets/esemnbun-edition.txt`
in an AAB), requires a `WebView.loadUrl` reference in the DEX code and checks the bridge resources.
Only the standard edition can pass the AAB check. For Huawei, use the signed APK at
`dist/android/appgallery/eSemnBun-<version>-appgallery.apk` and retain its own R8 mapping.
`scripts/appgallery.py` rejects a standard package even if the file has been renamed.

`MainActivity` uses `WindowCompat.setDecorFitsSystemWindows(window, false)` and `adjustResize`.
Transparent system bars are configured in themes rather than deprecated runtime color setters;
icon appearance follows the actual Compose light/dark theme. API 26 retains a dark navigation-bar
surface because it cannot display dark navigation icons. API 27+ supports transparent navigation;
API 29+ keeps platform contrast protection for three-button navigation; API 30+ uses `ALWAYS`
for cutouts. API 28/29 retain the platform's default cutout policy. The root Material 3 Scaffold
uses safe-drawing insets and applies/consumes its content padding once around the rail and destinations.

Both Activity 1.12.3's convenience helper and Core 1.17.0's `enableEdgeToEdge` still emit the
deprecated color calls/`SHORT_EDGES` compatibility branch. Merely switching helpers does not
clear that binary finding. Check the optimized DEX as well as actual runtime bounds.

The in-app browser reaches the bridge by its name through a relay in the app, whatever the network answers
for that name (AND-16, docs/04 "The bridge's name where the router drops it"). The on-device suite loads a page
in a real WebView and asks the bridge by name, first without the relay as the control:

```bash
adb shell am instrument -w -r -e suite bridge-name md.esemnbun.app.test/md.moldsign.app.FileProtectionInstrumentation
```

The in-app browser is otherwise a plain phone web view (AND-18): sites with a human check refuse one that claims
to be a desktop browser. Only MPass's list of sign-in methods is asked for as a desktop page, because MPass lists
the identity card for desktop browsers only (`DesktopLoginPolicy`, `DesktopBrowserMode`). The on-device suite
checks in a real WebView that the mode tells one story while on and leaves the web view as it was:

```bash
adb shell am instrument -w -r -e suite browser-identity md.esemnbun.app.test/md.moldsign.app.FileProtectionInstrumentation
```

The normal `test-journeys.sh` batch requires the `edge-to-edge` instrumentation suite, including
light/dark system icon appearance, full-window content, safe control bounds and PIN/IME actions.
For the larger local matrix, install the current Debug app and Android-test APK on a dedicated
emulator, then run:

```bash
python3 android/scripts/test-edge-to-edge.py emulator-5580 /absolute/fresh/evidence-directory
```

Run from the repository root with `adb` on PATH (or set `ADB`). The matrix verifies phone/tablet,
gesture/three-button navigation, portrait/landscape, light/dark and a phone cutout, retaining
workspace/keyboard screenshots. It restores display overrides, navigation/cutout overlays and
rotation/keyboard settings. Use Android 15/16 for enforced edge-to-edge acceptance and include
Android 14 or older when changing compatibility behavior.

## Design v2/v3: card wallet and status light (UX-01, UX-02, UX-05, UX-09…UX-12)

* **Several readers, several cards** (docs/09 §3.1b). `UsbReaderMonitor` keeps one slot per attached CCID reader
  (USB device path = reader id; identical readers get a " #2" suffix). `CardGenerations` gives each inserted card a
  generation that changes when a card is present after it was absent or the reader is (re)attached with a card.
  `AppContainer` reconciles its `WalletState` with every snapshot (same rules as the Apple `AppModel.apply`): an
  unchanged generation keeps the certificate; a new card or generation is read once, PIN-less; "Recitește cardul"
  forgets and re-reads all of them. A late read for a replaced card is dropped (generation check).
* **Signing uses the selected card.** `SigningService` calls take `reader` (routes the CCID session) and
  `expectedCertificateSha1`. **Identity guard**: the session reads EF 0001 and compares SHA-1 before the PIN sheet
  opens and before VERIFY (`CosmoXCard.checkIdentity` / `prepareForSigning`); a different card throws
  `CardError.CardChanged`, the app re-reads the wallet and says "Cardul din cititor s-a schimbat…". Several
  documents share one PIN entry (`BatchConsent`); a wrong PIN still stops at the first one.
* **Card face, v3** (`ui/components/IdCardFace.kt`, docs/10 §0.2b UX-09): a stylized illustration of the Moldovan
  identity card drawn in one `drawWithCache` pass (Canvas + `TextMeasurer`, every size a fraction of the card width):
  pastel paper gradient, 12 guilloche sine waves (hue rotated ±20° by the first certificate SHA-1 byte) and a rosette,
  bilingual "REPUBLICA MOLDOVA / REPUBLIC OF MOLDOVA" and "CARTE DE IDENTITATE / IDENTITY CARD" (scaled to fit left of
  the chip), a **neutral** shield outline (never the coat of arms), the gold chip at the right-center, a grey portrait frame with
  a silhouette, fields Numele/Surname, Prenumele/Given name(s), Valabil până la/Valid until (`dd MM yyyy`, certificate
  notAfter) and Emitent/Issuer, and a status strip (green "Pregătit pentru semnare", amber "Se citește cardul…" with
  placeholder bars, red problem text; reader caption on large sizes). Surname / given names come from the
  certificate's SN / GN (`CertificateSummary.nameParts`), else the CN split at the first space (first word = surname).
  The Sign screen adds a portrait and document expiry only for an unlocked, matching identity.
* **Horizontal wallet carousel (ADJ-02).** Swipe to a card or use its position dot. Wide layouts also have
  arrow buttons. The Sign screen merges saved profiles and live USB cards by exact certificate bytes.
  A saved card without a reader can be viewed, but signing waits for that card. An active USB connection
  is required to change its PIN. NFC starts the list with **Another card**, followed by registered profiles.
  Swiping changes the temporary Sign selection when the gesture settles. It leaves the preferred card and
  browser and computer selections unchanged. Empty wallets keep the connection guide.
  Use the Debug `saved-cards` scenario in reader mode to preview one connected and two saved identities.

* **Documents and formats.** Empty: the large "Alege documentele" tile; with documents, the list and a smaller
  "Adaugă documente" tile under it. Every row has a format chip: a PDF offers PAdES-T (default), XAdES-BES, XAdES-T
  and XAdES-C (a detached `.xml` over the PDF bytes); other files offer XAdES only. Each option shows the file it will
  produce (`SignFormat.outputName`: `<name>-semnat.pdf|xml`). The chosen format goes to the core unchanged
  (`SigningService.sign(input, format, …)`; PAdES on a non-PDF is refused before the card is touched).
* **Sign FAB.** The ExtendedFAB "Semnează" is shown only with documents and a ready, idle selected card; otherwise the
  Semnează screen says why under the list (no accent button that cannot work).
* **Activitate** (5th destination, `ActivityLog` + core `ActivityHistory`): signed / verified documents (shown only
  while the file is still reachable: persisted read permission + the document still answers a query, re-checked on
  start and whenever the screen resumes) and browser requests (always kept), newest first, max 100. "Golește lista"
  asks for confirmation. Pickers take a persistable read permission so entries survive restarts.
  Browser signatures add a "Semnat · PAdES-T" / "Eșuat" entry named after the site.
* **Status light** (`StatusLight` in core, `StatusLightChip` in the top app bar): green = card ready, amber = reader
  only / reading / USB access, blue = signing (pulses), red = error, none = idle; chip text + full accessibility label.
* **Tray = bridge notification, two states** (`WalletState.tray()`, UX-11): green accent + "Card conectat · {holder}"
  while any card is inserted and not in error (reading, ready or signing); gray + "Niciun card conectat" (or the
  error's one-liner) otherwise. Strings for a Quick Settings tile are ready (`qs_tile_label`, `tray_*`).

### Browser and bookmarks

The phone and tablet Browser destinations open on saved tiles, including MSign, EVO, eVMS, MPay and MPass.
Each built-in tile uses its bundled website artwork. Choose **In app** or **External browser**, then tap a
tile or submit an HTTP(S) address in **Enter or paste an address**. The compact destination selector remembers
the choice. **Browser service** independently starts and stops the foreground signing listener. If it is off
when opening a site, **Start and open** waits for the secure listener before navigating to the selected address.
Returning to Browser home leaves the service running.

Tap the NFC or Reader indicator in the navigation bar to open browser authentication. Its attention badge
applies to the selected method. Choose/read an NFC identity or connect a reader and select an inserted card.
With a site open, **Bookmarks** offers the saved sites, **Save this page** (or **Edit this bookmark**), and
**Manage bookmarks**. Saving the page pre-fills its loaded title and address and returns to the page. Add from
Manage opens a fresh form. Removing a bookmark requires confirmation. The external browser maintains its own
bookmarks; copy its page address into the eSemnBun Add bookmark form to create a launcher tile.

### Demo mode (debug builds only)

`src/debug/kotlin/md/moldsign/app/DemoMode.kt` injects fake readers and cards (fictional holders, made-up SHA-1s); `src/release` compiles a no-op, so
neither the fake data nor the intent extra exist in release builds.

```bash
./gradlew :app:installDebug
adb shell am start -n md.moldsign.app/.MainActivity --es demo cards   # 2 ready cards
# other scenarios: one · reading · error · empty · permission · noreader
# every scenario also seeds a fictional activity list (files in the app cache, one missing → pruned)
```

The demo stops following the USB monitor until the process restarts; "Recitește cardul" re-reads the fake cards.

## Sign on a computer: Android as the phone (PS-09)

A paired computer (macOS, Windows, GNOME) sends a DigestInfo over Bluetooth LE; the phone shows what is asked,
takes the PIN, signs with the card and returns the signature. Contract: [spec/phone-signer.md](../spec/phone-signer.md).

| Where | What |
|---|---|
| `:core` `md.moldsign.core.phonesigner` | Kotlin port of the contract: messages, the DigestInfo policy, P-256 + HKDF + AES-256-GCM handshakes and channel, the pairing offer, the record link, and `PhoneSignerPhoneSession.serve` (the phone's rules of §5). No Android types |
| `:app` `phonesigner/PhoneSignerPhone` | The phone's model: paired computers, the connection sheet's steps, when the radio is on (a computer is paired or being paired, and the app is on screen; never in demo mode) |
| `phonesigner/ComputerSigning` | One request: refused before asking when busy, without a card or for another card; one sheet and PIN per batch (computer, batch, card), kept in memory for at most 300 s and dropped on any failure or when the app leaves the screen; the exact certificate is compared before authentication and again before VERIFY; one VERIFY, nothing retried |
| `phonesigner/PhoneSignerGattLinks` | GATT conversations without the radio: a subscribed computer's writes become one record link, answers leave one notification at a time cut to the negotiated MTU, at most 8 conversations per connection |
| `phonesigner/AndroidPhoneSignerPeripheral` | `BluetoothGattServer` + LE advertiser (service UUID only, no device name), adapter state, permissions |
| `phonesigner/PhoneSignerKeyStore` + `KeystoreSeal` | The phone's long-term key and its computers in `noBackupFilesDir/phone-signer`, both sealed with an AES-256-GCM key in the Android Keystore; forgetting the last computer discards the key. A key that computers depend on is never replaced silently |
| `phonesigner/PairingCodeDecoder` + `PairingCodeCamera`, `ui/screens/PairingScanner` | In-app scanner for the computer's QR code: Camera2 frames, brightness plane only, decoded with ZXing core; nothing is stored |
| `ui/screens/ComputerSigningScreen` | Settings › "Sign on a computer": status, the card used, computers (Forget), "Connect a computer"; the connection sheet (confirm, six digits, done or failed) |

- **The card** is the one chosen for signing on the phone: the NFC identity (read with "Read the card" or learned
  earlier) or the card in the selected reader. Computers hear at once when it changes.
- **The sheet** is the app's PIN sheet with the computer (and the site it relays) as the requester and every
  document of the batch. "Remember" is not offered; a saved PIN is used through the biometric prompt as usual.
- **Permissions**: `BLUETOOTH_ADVERTISE` + `BLUETOOTH_CONNECT` (Android 12+, "Nearby devices"; `BLUETOOTH` /
  `BLUETOOTH_ADMIN` up to Android 11) and `CAMERA` for the in-app scanner only. Each is asked after the screen
  says what it is for, and only when the owner goes on. No location permission; the phone never scans.
  Bluetooth and camera hardware are declared optional (`required="false"`), so store availability is unchanged.
- **Link**: `esemnbun://pair?…` opens the app (the phone's Camera, or any QR app); the in-app scanner hands the
  same text to the same check.
- **Dependency**: `com.google.zxing:core` 3.5.4 (Apache-2.0, pure Java, no Play services: works on Huawei).

Not verified on a device yet: advertising and the GATT server, the Keystore seal, the camera preview and a
signature for a real computer. See the checklist below.

## What the tests cover

`spec/vectors/card-crypto.json` (all byte-for-byte): constants, KDF, EXTERNAL AUTHENTICATE ciphertext + CMAC,
response decode (CMAC + challenge), session keys, the IV for `ssc_initial`, **every** `sm.wrap` case from a
fresh channel, `sm.unwrap`, all three NIST CMAC cases (including the empty message), ISO 9797 padding, DigestInfo.

`CosmoXCardTest` drives `authenticate()`, `readCertificate()`, `verifyPin()` and `sign()` against a simulated
card that keeps its own SSC and checks every command MAC. It also checks GET RESPONSE chaining, Le=00, and the
mapping 63Cx → `WrongPin`, 6983 → `PinBlocked`, 6985 → `CardStateStuck`, 6988 → `SmOutOfSync`.
`IdentityGuardTest` serves two different (public, CA) certificates from the simulator as "card A" and "card B": a
swapped card fails with `CardChanged` before VERIFY (no `SM:20` in the APDU log, retry counter untouched, consent never
asked); the matching card signs; sessions go to the requested reader. `WalletStateTest` covers generations, one read
per insertion, late reads for replaced cards, selection fallback, re-read and the status light.
`BridgeOriginPolicyTest` / `BridgeServerTest` cover the allow-list, the CORS + `Access-Control-Allow-Private-Network`
preflight, 403 without CORS headers, and a real-socket round trip. `SigningBridgeRoutesTest` covers the portal flow
(certificate list, `201` + absolute `Location` + empty body, the long-poll, PIN sessions per origin and card, XAdES
with the requested digest) and `BridgeTlsTest` the HTTPS listener with the vendor identity.
`:app` unit tests run on Robolectric (SDK 34 on the JDK 17 test runtime; the framework jar is a verified Gradle
dependency used offline; CI provides it from a local Maven folder, see `ROBOLECTRIC_LOCAL_REPOSITORY` in
`settings.gradle.kts`) with the Compose UI test rule. They render every destination, sheet and dialog in the
debug fixture states (cards, reader states, documents, batches, PIN, verification verdicts, file protection,
browser window, dark theme, tablet and short landscape), drive the real non-demo app against fake reader and
card adapters (pickers answered like the system, the PIN sheet, results, verification, protection), and test
`MainViewModel`, the NFC reader-mode gate and controller, the bridge service, widget and storage adapters. NFC
screens also run through Robolectric's `NfcAdapter` (`NfcUiTest`): PIN before the antenna, the scan dialog, reader
mode held after a card was seen until the activity pauses, and an immediate release when no card was seen.
`:transport-usb` tests drive `CcidTransport` and `UsbReaderMonitor` against a simulated CCID reader.
Coverage: `../scripts/gradle-ci.sh -PsonarCoverage=true :core:jacocoTestReport :transport-usb:createDebugUnitTestCoverageReport :app:createDebugUnitTestCoverageReport`.

Sign on a computer (PS-09): `PhoneSignerVectorTest` reproduces `spec/vectors/phone-signer.json`;
`PhoneSignerPhoneSessionTest` serves a computer that follows the contract over an in-memory link cut into 20-byte
pieces (signature round trips, busy and cancel, invalid requests, unknown computers, replay, timeouts, pairing with
wrong codes and withdrawals). In the app, `ComputerSigningTest` signs for a computer over NFC against the simulated
card (shared with the core through `:core`'s test fixtures: `TestEidCard`, `TestComputer`) and in a faked reader:
one sheet per batch, one VERIFY, another card never receives the PIN, a lost connection is not retried;
`PhoneSignerPhoneTest`, `PhoneSignerGattLinksTest`, `PhoneSignerKeyStoreTest` and `PairingCodeDecoderTest` cover the
model, the GATT conversations, the files and QR frames drawn by the test; `ComputerSigningViewModelTest` and
`ComputerSigningUiTest` run the real app (non-demo) from a scanned code to a signature returned to the computer,
including the Bluetooth and camera explanations and refusals. The radio, the Keystore and the camera are replaced by
fakes: Robolectric has none.

`XadesDocumentSignerTest` validates BES / T / C / enveloping output with the JDK's XML-DSig engine (an independent
canonicalizer); `OfflineValidatorTest` signs with a software key and a test CA / root, then checks valid, tampered,
re-timestamped, counter-signed and detached-without-document cases; `MdTrustServicesTest` runs the PKI client against a
local server (OCSP request, the one retry, unusable answers).

## Real vs stub

| Area | Status |
|---|---|
| Crypto, secure messaging, card flow (`CosmoXCard`) | **Real**: port of `Card.swift` / `SecureChannel.swift`, vector-tested; never run against a physical card from Android yet |
| `CardSigningService.certificate()` / `signDigestInfo()` | **Real**: process-wide card lock, progress steps, consent callback |
| Sign on a computer (PS-09): phone core, key store, GATT conversations, pairing and approval UI | **Real**, tested against an in-memory link and a simulated card. Run on the owner's Android 14 phone with the Mac (2026-12-10): pairing with the in-app scanner, the card announced, a document and a website request signed over NFC. Not run: a USB reader on the phone, Android 11, a Huawei phone |
| CCID transport + reader monitor (several readers, card generations) | **Real code, unverified on hardware** (AND-02, AND-03) |
| Card wallet, status light, identity guard, per-reader signing | **Real**; wallet/light/guard logic unit-tested in `:core`, UI checked on the emulator with the demo mode |
| `BridgeOriginPolicy` + `BridgeServer` (HTTP 18480 + HTTPS 18443 with the vendor `localhost.cts.md` identity, OPTIONS/CORS/PNA) | **Real**, verified on a phone with curl (valid public chain) |
| `SigningBridgeRoutes`: `GET /certificates`, async `POST /sign/data` + long-poll, PIN sessions | **Real for PAdES-T** (signed with the real card from a simulated portal request, Swift validator + iText: valid); XAdES content answers an error until ported; `/sign/pdf`, `/sign/file`, verify routes answer 501 (file paths of the desktop suite) |
| `BridgeService` foreground service, ongoing notification with **Oprește**, consent heads-up notification | **Real** (AND-04/05); signed from msign.gov.md in Chrome on a phone 2026-10-25; the Local Network Access prompt still to document (AND-08) |
| `PinVault` | Wired into local reader/NFC signing: biometric retrieval, save after success, common certificate account and disconnected-card deletion (AND-06). |
| PAdES-T (`PadesCmsSigner`), MDQTSA client (`MdTrustServices.timestamp`), CRL GET, chain certs (`ChainCerts`) | **Real** (AND-01): cross-checked with `openssl cms -verify`, the Swift validator and iText 9 + BouncyCastle (the portal's stack); **signed with the real card and PIN on a phone 2026-10-25** (Swift validator: valid, chain trusted; iText `verify()=true`) |
| XAdES BES/T/C (`XadesDocumentSigner`: detached or enveloping, SHA-256 or the portal's SHA-1), native OCSP request, CRL / OCSP metadata for XAdES-C | **Real** (AND-01): signatures validated by the JDK's XML-DSig engine, `Probe3` and the Swift validator; the OCSP request is byte-identical to `openssl ocsp`; live OCSP / CRL / MDQTSA answers parse (CRL number checked against openssl). A failing CRL / OCSP / TSA fails the signature (the Swift signer silently drops the reference). **Not yet signed with the real card on a phone** |
| `OfflineValidator`: PAdES (ByteRange, CMS, RSA, chain, time-stamp imprint) and XAdES (references, SignedInfo, chain, time-stamp imprint) | **Real** (AND-01), same verdicts as the Swift validator on card-signed PDFs; the Verify screen shows the verdict, the signature cards and an inline picker for a detached signature's document. It does not check revocation or the time-stamp token's own signature |
| Save of `<name>-semnat.<ext>` (`SignedFileStore`) | **Downloads/eSemnBun** via MediaStore (Android 10+; app Documents folder below); Activity rows offer Open / Share / Save as… (system save dialog); the app is a share target for PDFs and other files (AND-07, checked on a phone) |
| NFC `IsoDep` | Single-session signing implemented; physical Android PAdES-T signature and timestamp integrity verified on 2026-11-16 (AND-09). See [Android NFC](../docs/17-android-nfc.md). |
| Romanian identity card (`RomanianCeiCard`, `ContactlessEid`, `NfcSignDocuments`, `CardAccessNumbers`) | **Real code, tested with a synthetic card only** (`TestCeiCard`, in memory): never run against a physical card, reader or phone from Android. See "Romanian identity card" below. |

The TODO markers in the code: `TODO(AND-02)` interrupt-endpoint
NotifySlotChange instead of polling, PPS to a faster Fi/Di, verify the power-cycle reset · `TODO(AND-03)` the bit4id
VID/PID · `TODO(AND-04)` start/stop with the reader, FGS prerequisite · `TODO(AND-06)` saved-PIN hardware acceptance, paste blocking ·
`TODO(AND-08)` Chrome Local Network Access · `TODO(AND-10)` optimized Release runtime/Play validation · `TODO(UX-01)` Quick Settings tile.

## Where the port differs from the Swift reference (on purpose)

1. **CMAC of an empty message** follows RFC 4493. `cpcsc.c` writes `M_last[16]` out of bounds for it. The card
   protocol never MACs an empty message, so card-facing output is identical.
2. **`readBinary` unpads once.** `Card.swift` calls `iso9797Unpad` again on data `SecureChannel.unwrap` has already
   unpadded, which truncates any 128-byte certificate chunk ending in `00` or `80`. The port appends the unwrapped
   data as is, so output is the same whenever the reference is correct. The simulator test has such chunks.
   **Fix the Swift side too** (then the two agree in every case).
3. **63Cx maps to `WrongPin` only on VERIFY.** Elsewhere it stays an `UnexpectedStatus`, so an EXTERNAL
   AUTHENTICATE 63Cx can never delete a stored PIN.

4. **PDF reader** (`PdfStructure`, X-14): object numbers above the limit are never written (Swift and C# now
   refuse the same way), bytes above `0x7F` in names and `/ID` go back unchanged, `java.util.zip.Inflater` is
   stricter than the Swift inflater on malformed Huffman tables, and SVG arcs can differ from Swift in the last
   printed digit (`StrictMath` against Darwin's libm; the coat of arms has no arcs and the vectors agree).
5. **Stamp date line** prints the zone as Java names it (`EET`), where Swift prints `GMT+2`.

Kept faithful even though they look odd: `authenticate()` ignores the SW of the plain SELECT MF (Swift re-checks the
AID's SW there), the SELECT EF 0001 SW is unchecked, and a response without tag `8E` is not MAC-checked.

## On-device checklist

- miniLector EVO over USB-C OTG: enumerates, permission dialog, `GetSlotStatus`: **done 2026-10-25** (Xiaomi
  22126RN91Y, Android 14, `adb` over Wi-Fi because the reader takes the only USB port). Still open: `device_filter.xml`
  launching the app on attach.
- The miniLector POCKET EVO is a **TPDU-level** CCID reader (`dwFeatures` 0x000100B6: auto ATR configuration, auto
  activation, no automatic parameter negotiation 0x40, 3 V only), not short-APDU as assumed. `CcidTransport` drives it with
  the host T=1 block layer (`T1`) after `PC_to_RDR_SetParameters` (protocol 1, LRC, BWI/CWI/IFSC from the ATR,
  default Fi/Di) and an IFSD negotiation to 254, the same as libccid. **Without SetParameters the reader stays in a
  T=0 default**: header-only commands "work", S/R blocks get an empty reply and every T=1 I-block gets `bError 0xFB`.
  Character-level readers are still refused.
- Insert card → automatic PIN-less certificate read → holder name: **done 2026-10-25** (mutual authentication and the
  1799-byte certificate over T=1, "Card ready"). The owner confirmed on 2027-01-01 that the eID in a reader was tested on Android. Not yet: PPS to a faster Fi/Di
  (now 9600 bps, so a certificate read takes a few seconds).
- Two readers on a USB-C hub: both cards in the wallet, the selected one signs; swap a card while the PIN sheet is
  open → `CardChanged`, no PIN sent; remove + re-insert within the 1 s poll is not detected (TODO(AND-02) interrupt endpoint).
- `BridgeService` starts on API 34+ (FGS `connectedDevice` prerequisite). Test without Chrome: `adb forward tcp:28443 tcp:18443` (the Mac app may hold 18443/18480), then `curl --resolve localhost.cts.md:28443:127.0.0.1 -H 'Origin: https://msign.gov.md' https://localhost.cts.md:28443/certificates`; a `POST /sign/data` shows the heads-up notification, tapping it opens the PIN sheet.
- Chrome on the phone: msign.gov.md → sign; `localhost.cts.md` resolves to 127.0.0.1, Chrome may ask for the Local Network Access permission (AND-08), the request shows as a heads-up notification.
- With a manual Android HTTP proxy such as Charles on another computer, the embedded browser copies the proxy endpoint and exclusions and adds a direct route for `https://localhost.cts.md:18443`. This keeps identity discovery on the handset. WebView providers without proxy override support, automatic proxy configurations (PAC), and external browsers use their own routing. For an external browser using the Wi-Fi manual proxy, add `localhost.cts.md` to the Wi-Fi proxy bypass list. A PAC configuration can return `DIRECT` for that hostname.
- XAdES on the phone: Sign tab → pick a text or XML file → XAdES-T (or -BES / -C) → PIN; the `<name>-semnat.xml` lands in Downloads/eSemnBun. Check it on the Mac with `esemnbun verify <sig.xml> <folder with the original file>` or on the phone's Verify tab (a detached signature asks for its document). XAdES-C needs the network (CRL + OCSP + MDQTSA); the OCSP gateway can take 13 s on the first request after an idle spell.
- Verify tab: pick a signed PDF or XAdES → verdict and signature cards appear at once; flip a byte of the PDF → "Invalid signature".
- Sign on a computer (PS-09), run once with the Mac on the owner's Android 14 phone (pairing, one document and one
  website request over NFC): Settings › Sign on a computer › Connect a computer →
  camera explanation and prompt → scan the code from the Mac, Windows or GNOME app → "Nearby devices" prompt →
  six digits → connected. Still to run from the computer: a batch over NFC and over the reader, XAdES, cancel
  on each device, turning the phone with the PIN dialog open and during the scan (nothing may be dismissed),
  leaving the app mid-request, Bluetooth off or refused, forgetting the computer on either side,
  a second computer, discovery time, Android 11 and 12+ permission paths, a Huawei phone (no Play services).
- NFC batch (AND-19): choose three documents → one PIN, one presentation, all three signed over the one connection;
  take the card away during the second one → the batch stops, the first stays signed, no second PIN attempt.
- Stamp options (X-15): chosen pages "1, 3", reason Approved, an SVG picture, the app line off → the signed file
  shows exactly the preview on those pages. The preview is the core's stamp PDF drawn by `PdfRenderer`: check the
  coat of arms and a person's SVG on a real phone.
- A place of its own on each page: chosen pages "1, 3", "Same place on every page" off, drag the stamp to the top
  left on page 1 and to the bottom right on page 3 → each page keeps its place while swiping between pages, in the
  editor opened again and in the signed file (one signature; page 2 shows nothing). Dragging with a finger on a real
  phone, and the same from a website's request, are not exercised yet: the tests drive the editor on Robolectric.
- Diagnostics (X-07): Settings → the log switch on, sign once, "Share log…" → a JSON Lines file without a name,
  a PIN, a file name; "Device report" with a card or a token in the reader → the report, shared or copied.
- Card recovery (X-06) over USB: nothing to do by hand; a card that refuses mutual authentication is powered off
  and on once (`CcidTransport.powerCycle`). Not exercised on a real reader yet.
- Never test with the real PIN in automated runs; a wrong PIN burns the retry counter (R-07).

## Tablets, architectures and batch signing (ADJ-13 / ADJ-14)

The activity supports rotation and resizable windows, and handles those changes itself (`android:configChanges`:
orientation, screen size and layout, keyboard, navigation): Compose lays the screen out again without a new
activity, so a PIN being typed, an NFC scan and a computer's request are not interrupted by turning the phone.
Changes that do recreate the activity (theme, language, font size) end nothing either (`isChangingConfigurations`
in `MainActivity`, docs/17). Expanded windows use a native Material3 navigation rail
and split signing workspace; compact windows keep phone navigation. Card selection remains centered and bounded
in width, with explicit gutters. The layout responds to available window width rather than device model.

The universal APK includes ARM32 (`armeabi-v7a`), ARM64 (`arm64-v8a`), x86 and x86-64 native dependency slices.
Play App Bundles split these by ABI. `python3 scripts/check-android-abis.py <apk-or-aab>` checks matching library
sets and actual ELF headers. Core signing/USB transport code is Kotlin/JVM and is shared across these targets.
Packaging verification is separate from device runtime evidence. The manual `Android x86-64 runtime smoke`
workflow exercises phone/tablet mock scenarios on an x86-64 emulator; local validation uses ARM64.

A frozen document batch displays its complete file/format list in one PIN sheet. `BatchConsent` keeps an
in-memory PIN copy scoped to that certificate/requester and approved filenames; each card operation gets its own
copy. Closing/cancellation/scope changes end the session; the batch stops at the first signing error. Another
batch asks again. Simulated tests never use real card PINs.

Mock capture defaults now include `documents` (one selected fictional PDF) and `batch` (three fictional PDF/text
inputs), alongside the seven wallet states. Every image has a JSON readiness sidecar. `MSIGN_CAPTURE_SCENARIOS`,
`MSIGN_CAPTURE_PAGES` and `MSIGN_CAPTURE_THEMES` can restrict a run. Readiness waits for a rendered requested page
and completed document loading. Warm intent transitions exercise card-list membership changes without restarting
the process; pager state is rebuilt when reader membership changes to prevent stale lazy-layout indices.

For tablet validation on a dedicated emulator, set `adb shell wm size 2560x1600` and `adb shell wm density 240`
capture, then use `wm size 1600x2560` for portrait. Restore with `wm size reset`
and `wm density reset`. Use `adb -s SERIAL` when more than one emulator is connected.

## Source responsibilities (31 October 2026)

`:app` keeps the Android composition entry points at its root, feature coordination and ports in
`application/`, UI state in `presentation/`, adapters in `infrastructure/`, and Compose code in `ui/`.
`DocumentAccess` isolates SAF permissions, metadata, reads and export copies from MainViewModel.
`ReaderGateway` isolates USB monitoring and transports from application orchestration; AppContainer accepts
reader and signing factories. Debug fixtures and release no-op entry points remain separate source sets.
`:core` groups application, card, crypto, formats, network and bridge implementations without Android imports.
The app packages match these responsibility folders. Core public package names remain stable for library API compatibility; manifest entry points remain at the app root.

Tablet amendment (31 October): expanded windows follow the desktop vertical signing hierarchy, with a
centered card above documents/picker and a compact signing button below. All destinations use a bounded
680dp reading column; native navigation remains a rail. Portrait and landscape share this hierarchy.

## Romanian identity card

There is no setting and no country to choose ([`spec/country-profiles.md`](../spec/country-profiles.md)): the card says
which card it is. In a reader the core recognises it from its answer to reset and a read-only question; over NFC from
the bytes Android hands over, else from what the card answers to public reads. A Romanian card (CEI) then goes through
the screens and the signing calls a Moldovan card uses:

- **Sign**: the same queue, batch and stamp editor. A CEI signs the plain forms only: a PDF gets a signature without a
  timestamp (`PAdES-B-B`; nothing is sent to the timestamp service, the signing time is the phone's clock), other files
  plain XAdES (BES). The choices are PDF signature or plain XAdES for a PDF and plain XAdES for another file
  (`SignFormat.options(isPdf, romanian)`); where "with time" or "with validation data" was chosen, the row shows plain
  XAdES and the queue is changed before anything is asked (`SignItem.fittedTo`). The core refuses both for a CEI before
  a PIN is asked for. No timestamp step shows in the progress. The stamp has the Romanian look without the Moldovan
  coat of arms; the card's handwritten signature is one more picture for it (document row menu and the editor's look
  sheet), kept only for the card it was read from.
- **PIN sheet**: the same sheet asks the signing PIN, 6 to 12 characters: six digits as the card is handed over, letters
  and signs once its holder changed it (printable ASCII; the field takes the ordinary password keyboard, because
  Android has none that opens on digits and still offers letters). The saved-PIN form follows the same rule. The card
  access number keeps its own: exactly six digits. Over NFC the sheet also has a row for the card access number
  (typed or scanned with the camera) while none is kept for the card. After the card signed, the number stays with the
  saved card (`CardAccessNumbers`: sealed with an Android Keystore key, in `noBackupFilesDir`, this device only) and is
  forgotten when the card refuses it or the saved card is removed. Saved PINs use the same account as Moldovan cards.
- **What the card is sent** (`RomanianCeiCard.signSha384`, the same in a reader and inside the NFC channel): the
  certificate is compared, the PIN is verified once (`00 20 00 05 0C`, ASCII filled to twelve bytes with `FF`), then
  the four known ways of choosing the key are tried in the order of `spec/country-profiles.md` ("What the card is
  sent"). A way the card refuses costs nothing and the next one is asked; the three that choose a signature key send
  the PIN the card has just accepted once more before the signature command. A PIN refused there, 96 bytes that are
  not the certificate's signature, or a lost connection end the operation; when the card takes none, its last status
  is reported. None of this was sent to a real card from Android.
- **A card nobody named over NFC**: the ordinary sheet and scan run; the card is identified from public files before any
  PIN, the scan ends, the sheet returns with the PIN kept and the access-number row, and the card is held once more. No
  PIN is sent in the first scan. Later signatures ask for the PIN and one scan.
- **Card details**: the badge and the saved-cards page open the same dialog; for a CEI it reads the photo, the data and
  the handwritten signature with the access number, without a PIN, and saves them behind the screen lock. The card is
  held to the phone, or read in the reader that holds it. Through a reader the read is one attempt (PLAN item RO-22):
  a card that refuses by status word to let its public access file be read, to start or continue the key agreement
  (except `63xx`, which stays its word about the number) or to select the travel application ends it with
  `RomanianCeiError.ContactlessOnly`. The dialog then shows one sentence in place of the form (`ro_images_nfc_only`,
  tag `card.romanianNfcOnly`) and a Done button; the number is not called wrong and a kept number is not forgotten.
  Every other failure shows what it showed before, and nothing is tried again by itself. Inside the channel an answer
  the card says is waiting (`61xx`, a reader that speaks T=0) is fetched with GET RESPONSE first; over NFC it is not.
- **The two stamps**: the standard stamp follows the card's country. The other is the holder's handwritten signature:
  once read (over NFC or through a reader) it is placed from the document row's menu or the editor's look sheet and
  signed with the card. Android keeps it with the card's saved details, not in a list of custom images.
- **Never**: a CEI is not listed to a website or a paired computer, its PIN is not changed here, and a card that says it
  is a CEI gets no Moldovan authentication and no travel-document key. Nothing is retried.

## Native USB tokens and saved PINs

Choose **Card reader or USB token** for a compatible STISC ePass2003 or SafeNet eToken with a supported
native IDPrime profile. These two native families use the stable **USB tokens** preference in
Settings → **Cards and devices** → **USB tokens**,
which defaults on. A previous saved USB opt-out remains off after promotion; native support is independent
of other experimental profiles. Other profiles remain unsupported; discovery never falls back to another signing driver.
Android's USB attach chooser can open the app for a matching CCID device. That user-selected launch
opens Sign with the USB method selected. USB access still follows Android's permission prompt, and
attaching a device never starts a signature or interrupts an operation already in progress.

The existing **Remember PIN** consent saves a token PIN only after successful local signing and an
Android biometric confirmation. Every retrieval uses the same authenticated Android Keystore/GCM
path as eID PINs. Token accounts bind the complete certificate SHA-256, native family and user/signature
PIN role; eID accounts keep their existing shared reader/NFC certificate SHA-1. Public token certificate
metadata lives separately from NFC/eID identities, so **Saved cards and tokens** can display and remove
a token's PIN while it is disconnected without offering the token as an NFC or default card.
The **USB tokens** page also lists those PINs by user/signature role and keeps removal available when
support is off. Records missing public certificate metadata remain removable by family, role and fingerprint.

SafeNet still asks for local approval for each document. User and signature PINs are separate accounts,
even when the issuer configured them with the same value. Wrong, blocked or uncertain PIN outcomes
clear only that credential's saved PIN, stop the token batch and never trigger an automatic retry.
Changing token PINs is outside this native path. For an eID in a reader, **Change card PIN** is a secondary
action in that selected card's options menu and remains available from its settings/details flow.

The embedded browser uses the existing MPass compatibility flow for native tokens too: only the genuine
HTTPS method-list page is requested once as desktop, then the normal mobile WebView settings are restored.
Selecting a usable connected token while that list is already rendered refreshes that same list once so MPass
can include its own **Semnatura Electronica** link. The app never creates/clicks an authentication link or
rewrites the portal's requested algorithm. The live bridge retains certificate/role binding and local approval.

The Debug-only `token-saved-documents` and `epass-saved-documents` fixtures show a fictional USB token,
a saved eID and one document. They exercise swiping to the saved card and back during document review;
the reader/token carousel stays mounted and a disconnected saved card cannot sign. These fixtures
have no certificate DER and never access USB, NFC or the PIN vault. Automated tests use synthetic
certificates and PINs. Actual token transport and Android Keystore/biometric acceptance are separate
device checks; do not use a real card PIN in automation.

## User-controlled demo mode

Open the settings gear on any screen, enable **Demo mode**, and confirm its disclaimer.
The preference survives cold launches in both Debug and Release. Switching at idle stops the old
reader/bridge, disposes its application scope, and starts a fresh Activity/task with the selected
composition. Switching is disabled while signing or a consent request is pending.

Demo mode initializes a hardware-free reader and signing adapter before any USB adapter is created.
It shows fictional cards and two sample PDFs; picked/shared real documents are ignored. It never
opens a physical transport, uses a PIN or vault entry, or starts the browser bridge. A banner stays
visible on every screen. Demo history uses its own preferences, separate from real activity.

The simulated batch produces one new **DEMO-…-NOT-SIGNED.pdf** per selected sample. These are fixed
fixture pages carrying **DEMO - NOT A VALID SIGNATURE** and **DEMO ONLY - UNSIGNED** watermarks,
with no cryptographic signature. They are written to app-private storage, never to Downloads/eSemnBun
next to real signed documents, and are listed only in the demo Activity for Open, Share and Save as.
The store inserts new files rather than overwriting inputs or previous outputs. Demo notices, DEMO
file names and fictional cards appear only while demo mode is on (`DemoIsolationTest`). The debug-only
screenshot fixtures (`--es demo …`) keep their fictional activity in memory and never replace the
persisted history or the widget.

Hardware-free verification:

```sh
./gradlew :app:assembleDebug :app:assembleRelease :app:lintDebug :app:testDebugUnitTest --no-daemon
python3 scripts/test-demo-mode.py emulator-5580 /absolute/screenshot/output
```

The native interaction script uses an English 1080×2400 mock phone emulator. It exercises the actual
settings, confirmation, cold-launch persistence, preview batch, system share chooser and exit from
demo. The rendered floating action is omitted from this emulator's UIAutomator hierarchy, so its
activation uses a native touch at the screenshot-verified position. For an explicitly installed,
locally signed Release validation APK, pass `--allow-release`. No physical device is accepted.

### Optimized card-detail regression on a phone

Use an explicit Android 14+ device serial and the isolated Release install. It has the
same R8 and resource shrinking as distribution, a separate `.nfctest` application ID
and a local test signature. The Play app and its saved cards remain intact.

```bash
./gradlew -PoptimizedTestInstall=true :app:assembleRelease :app:assembleReleaseAndroidTest
adb -s SERIAL install -r app/build/outputs/apk/release/app-release.apk
adb -s SERIAL install -r app/build/outputs/apk/androidTest/release/app-release-androidTest.apk
adb -s SERIAL shell am instrument -w -r \
  md.esemnbun.app.nfctest.test/md.moldsign.app.ReleaseIdentityInstrumentation
```

The Android-only driver navigates the actual app, types both dates a digit at a time,
opens/closes the back camera twice and supplies a generated TD1 image as the system
photo picker's result. It verifies the OCR fields without requesting a card read or PIN.
It never links against renamed app or Kotlin classes. This catches release-only OCR
initialization failures: ML Kit registrar classes need their reflective constructors
preserved in `app/proguard-rules.pro`. Test packages are not distribution artifacts.

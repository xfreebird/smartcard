# iOS NFC document signing

This guide records the Moldovan card path. The separate experimental Romanian CEI NFC/USB
implementation, CAN/PACE policy and pending checks are documented in [Romanian CEI integration](18-romanian-cei.md).

Status on 2026-11-16: signing a diagnostic document with the owner's Moldovan identity card over NFC is **verified** on iPhone 11 Pro / iOS 27.2. Core, app-policy and simulator UI checks passed. iOS 0.2.12 build 214 was submitted to App Review with physical NFC and reader recordings. The review submission and the independent diagnostic verification are recorded separately in [the release report](reports/nfc-store-submission-2026-11-16.md).

## Physical evidence and readable information

The separate `md.esemnbun.nfcprobe` app read the complete 1,799-byte signing certificate, established IAS/ECC mutual authentication and secure messaging, verified the owner's PIN once, and obtained one 512-byte RSA-4096 signature. The phone verified the signature. Independently, OpenSSL verified the detached CMS against the original diagnostic document and rejected altered content.

Observed certificate fields include holder name, subject identifier, country/state, issuer, validity, public key and certificate extensions (including content-commitment key usage). Do not assume identical fields on every card. The private signing key stays inside the card. The November probe did not test the portrait, fingerprints, travel data, PACE or other card generations. The December viewer check below covers the NFC portrait separately. No CAN or MRZ was needed for the tested signing route.

See the [physical probe report](reports/nfc-first-scans-2026-11-16.md) and [probe runbook](../probes/ios-nfc/README.md). Original reports, certificate-bearing CMS and verification artifacts remain in ignored `.local/nfc-fulltest-2026-11-16-D6iLgA/`. The probe's persistent one-attempt authentication lock remains in place. Never copy these personal artifacts into git.

This diagnostic proof does not establish application PDF/PAdES signing, timestamp availability, certificate trust/revocation or legal qualification. Those require separate acceptance checks.

See the [iOS NFC sequence diagram](https://esemnbun.md/img/developers/nfc-ios-sequence.svg) in the Developer Handbook.

## Signing experience

Sign starts with **NFC** on capable iPhones and keep **Card reader** one tap away. Connecting or disconnecting a reader never changes the choice. NFC remains selectable while another card is connected through a reader. Devices without Core NFC default to the reader option.

The mobile flow starts with one **Choose a document** action. After import, the illustration
collapses into a compact method/card choice and the screen asks the user to review the
file and **Continue**. The existing PIN sheet is next, followed by one NFC session. A short
hint beside Continue explains that order. The numbered instructions live in **How it works**,
not as a permanent configuration strip.

Sign uses neutral surfaces and compact native menus. NFC has a blue card illustration;
selecting Reader reveals the live reader card inline: connect the reader, insert the card,
reading/error state, or the connected identity. Multiple cards retain the swipe carousel and
an explicit selection hint. Reader help opens the connection guide. The default method remains
NFC. Card details and Saved cards open from secondary rows. Large text remains scrollable and
the primary Sign action stays above the tab bar. RO/EN/RU copy is included.

1. With **NFC** selected, choose documents and tap **Continue**. Choose **Card reader** instead when using a connected reader.
2. Confirm the PIN through the existing `PINCoordinator` and PIN sheet **before the NFC prompt opens**. On first use or after **Use another card**, enter the PIN for the card you intend to scan. No stored PIN is looked up without a known certificate. The iOS sheet keeps Cancel and Sign in a bottom safe-area bar, above the software keyboard; it does not depend on a keyboard toolbar appearing.
3. Bring the card to the top of the iPhone once and keep it there until final confirmation. Public certificate reading, secure-channel authentication, protected PIN verification and signing all use that one connection. There is no separate identification prompt asking you to remove and present the card again.
4. Cards are identified by the same signing-certificate fingerprint through both transports. The first registered signing certificate becomes the NFC default. Save its opaque account ID and check the exact registered certificate on restore. Later registrations leave the default in place. When upgrading without a recorded default, adopt a single confirmed registration and leave multiple existing cards unselected. Switching from Reader to NFC can reuse an explicitly selected reader card. Switching with an empty reader leaves automatic selection available. Forgetting the last registered card resets that selection. The compact card menu also offers other known identities. Its exact certificate must match the NFC scan before any PIN command. **Use another card** clears that selection and asks for a new PIN; this explicit choice survives switching methods.
5. After receiving the card's signature, the app releases the NFC sheet and finishes ordinary document processing. Results use the existing Documents flow. A batch collects the PIN once and signs every document over **one NFC sheet and one card connection**: the card stays on the phone until the last document's signature (the sheet says "Signed 1 of 3. Keep holding the card for the next document."). Each document still authenticates, compares the certificate and verifies the PIN on the card again. The first version opened a sheet per document; iOS refuses or drops a sheet that follows another too closely, which broke the second document ("The NFC connection ended"). `NFCBatchPlan` holds the rules: reuse the open connection; open a new sheet only before a document (after 35 s on a 60 s sheet, never during a document); wait 3 s after a sheet has closed before the next one; when the system refuses a sheet before any card was reached (Core NFC error 203), wait and ask once more. That retry opens a sheet and sends no card command; nothing is retried after a card answered.

The method, documents, credential and signer are frozen for a batch. A new NFC card's certificate is bound inside its first signing session; a known card is bound before it starts. Saved PINs are stored only after a successful document output, under that actual certificate. Reader updates are deferred during signing, and NFC never silently falls back to a reader.

Cancellation, connection loss, authentication error, incorrect/blocked PIN or card mismatch stops the NFC batch. Neither authentication nor PIN verification is retried automatically. Completed files remain available; unfinished files remain queued. A wrong saved PIN is removed through the existing error path. PIN retry hints are scoped to the certificate that produced them.

The info button on Sign opens the selected identity’s details. File-protection workflows retain their existing reader selection. The embedded browser has a separate on-demand NFC identity selection. See [browser NFC integration](reports/browser-nfc-integration-2026-11-17.md).

### Saved cards and upgrades

**Settings → Saved cards** lists cards even when disconnected. A successful NFC or reader signature registers the public signing certificate even if the owner declines to save the PIN. Signing never reads the photo or document fields. Reading the photo and details or explicitly identifying a card for NFC signing can register its certificate without a PIN.

On upgrade, `SavedCardIdentityStore` imports earlier PIN-linked metadata only if the PIN still exists or a saved copy matches the exact certificate digest. A failed lookup preserves the old record for a later check. Once registered, a certificate remains available without a saved PIN. `PinVault` keeps the original lowercase SHA-1 account for the certificate DER across both methods. Older PIN-only records remain manageable. An unidentified NFC card still requires manual PIN entry. Demo identities stay separate.

**Delete saved PIN** removes the PIN for both methods and leaves the card and any saved photo intact. **Forget card** removes the selected card’s local registration, PIN and linked copies. Signed documents remain intact. Upgrading leaves the protected records in place and reuses confirmed links.

## Implementation and protocol

- `SigningCardChoice` provides the source and known-card choices in Sign. `AppModel` deduplicates known certificates by their existing PIN account ID, while keeping NFC and reader transport selections separate. Stamp previews use the selected signing identity.
- `NFCSigningSession` owns one foreground `NFCTagReaderSession`. `NFCISO7816Transport` adapts asynchronous commands to the blocking `CardTransport` core. Signing runs off the main thread; callbacks run on the main queue. Pending commands have a 20-second bound and are released on invalidation/cancellation. Late callbacks cannot replace a failure.
- `ContactlessCertificateReader` performs only SELECT, READ BINARY and bounded GET RESPONSE. It selects Generic ADF directly, then EF `0001` with P2=`04`, validates DER length and reads at most 4,096 bytes in chunks of at most 128. It never authenticates or sends a PIN.
- `NFCDocumentSigner` creates a dedicated `SigningService` bound to that NFC session, reusing `CoreDocumentSigner`, PAdES/XAdES writers, trust services, security-scoped file access and output naming. It never changes the shared reader/bridge transport factory.
- Declare IAS `A000000077030C60000000FE00000500` first, then Generic ADF `E828BD080FD25047656E65726963` in Info.plist, with NFC `TAG` entitlement and localized usage description. The main app **md.esemnbun.ios** needs an NFC-enabled provisioning profile; the separate probe profile does not authorize it.
- Serial EF `D003` returns **18 bytes: skip 2, take 16**. Do not require the simulator's `04 10` prefix: the real card differed. Seed EF `D004` returns 16 bytes. MSE setup is `0022C1A4098004FF40108C830104`, then a 16-byte challenge.
- The shared core validates setup statuses/exact lengths, generates fresh terminal random/key material, and verifies response MAC plus challenge/terminal binding before accepting the channel. Protected responses require authenticated status/MAC and valid encryption padding. Bare `9000` is not secure-channel proof. Session keys and raw APDU payloads are not logged.
- Signing uses protected PIN ref `03`, MF/Generic ADF reselection, MSE `800102840181`, then INTERNAL AUTHENTICATE. `61xx` is response continuation, never a retry of authentication/PIN/signing. The real RSA response continued as 256 + 256 + 35 protected bytes, unwrapping to 512 signature bytes.
- Early movement produced Core NFC error 102 / nfcd 29 in research. Timeout/SELECT failure is inconclusive about general NFC capability or PACE support.

Apple documents entitlement, usage text and AID requirements in [NFCTagReaderSession](https://developer.apple.com/documentation/corenfc/nfctagreadersession), and initial AID selection order in [NFCISO7816Tag](https://developer.apple.com/documentation/corenfc/nfciso7816tag).

## Verification handoff

The owner explicitly authorized local builds, tests and installation for this change. Completed verification is recorded in [the integration report](reports/nfc-app-integration-2026-11-16.md). The relevant suites are:

- Core: `ContactlessCertificateReaderTests`, `SecureResponseValidationTests`, `ContactlessSigningTests`. Coverage includes bounded public reads, malformed inputs, mandatory MAC/padding, fresh terminal values, binding, setup failures, card swaps before PIN, one wrong-PIN attempt, and production XAdES signing with a simulated RSA-4096 card/chained responses. Existing core suites must also pass because physical readers share authentication/secure messaging.
- App policy: `BlockingCardCommandTests`, `NFCSigningIdentityTests`, `NFCSessionDiagnosticsTests`, `SavedCardIdentityStoreTests` and `NFCBrowserTransportTests` (the browser's Core NFC transport closes its session exactly once with the first error; bridge workers wait for main-actor results), plus existing batch policies. Coverage includes metadata restoration/deduplication, deletion isolation, account/certificate mismatch and legacy entries. Cancellation, timeout and late callbacks must not turn failure into success.
- iOS UI: `NFCSigningChoiceUITests`, included in the native mock batch, exercises both choices with two synthetic reader cards, NFC without a reader and hardware-free demo signing. `PINActionsUITests` requires the software keyboard and checks the PIN action bar and submission in portrait and landscape, using synthetic digits in the isolated fixture. `SharedCardPINUITests` checks common reader/NFC PIN deletion, an explicit other-card choice and disconnected account management. These suites do not prove RF or real PIN behavior.

```sh
swift test --package-path swift/MoldSignKit
swift test --package-path apple
python3 -m unittest scripts.ci.test_apple_ui_batch scripts.ci.test_workflow_contracts
xcodebuild -project apple/eSemnBun.xcodeproj -scheme eSemnBun-iOS \
  -configuration Debug -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath .local/nfc-app-integration/DerivedData CODE_SIGNING_ALLOWED=NO build
```

Use the project's supported Xcode. Run `apple/scripts/run-mock-ui-tests.sh ios APP_PATH SIMULATOR_UUID FRESH_OUTPUT_DIRECTORY` on an explicitly selected, booted phone simulator, then a tablet. For a focused NFC UI run, set `MSIGN_UI_TEST_SOURCE` to the absolute path of `apple/Tests/InteractionUITests/NFCSigningChoiceUITests.swift` and use `apple/scripts/run-carousel-ui-tests.sh APP_PATH SIMULATOR_UUID FRESH_OUTPUT_DIRECTORY`. Review RO/EN/RU, large text, portrait/landscape and light/dark.

For device installation, build with an explicit device destination, verify main-app NFC entitlement/profile, and upgrade-install without removing app data. The owner enters the real PIN only on the phone. Automatic signing needs an Xcode account for team H86U5Z8HYB (or its development profiles for `md.esemnbun.ios`, `.share` and `.widgets`) on the building Mac; without them `xcodebuild -destination id=UDID DEVELOPMENT_TEAM=H86U5Z8HYB` stops with "No profiles for 'md.esemnbun.ios'" before compiling. Check `xcrun devicectl device info apps --device UDID --bundle-id md.esemnbun.ios` first: a Store/TestFlight install of the same identifier would be replaced.

Physical acceptance remains: PDF/PAdES-T through the new app with independent content/signature and timestamp/trust checks; XAdES; both choices with a reader connected; another NFC card with its own PIN; card swap before PIN (must stop before VERIFY); cancellation/card removal; batch prompts and saved-PIN/Face ID. Do not deliberately submit a wrong PIN to a real card or reset the research probe's lock.

## Development diagnostics

Debug builds record bounded, per-session JSON in `Library/Caches/NFCDiagnostics`. Each report includes build/version, a random session ID, workflow steps, APDU instruction number, secure/plain indicator, response byte count, status word and NFC/underlying error domains/codes. It excludes command/response bodies, PINs, keys, certificate contents, card identifiers, document names/content and error descriptions. Release builds do not enable this recording.

Use `bash apple/scripts/collect-nfc-diagnostics.sh DEVICE_UDID FRESH_OUTPUT_DIRECTORY` to collect only this directory into a fresh ignored `.local/` evidence directory after the owner tests. Keep previous copies and hashes. The original uninstrumented app failure cannot be reconstructed from a later screenshot; a fresh instrumented scan is required. Distinguish `identityRead`, `step.verifyingPIN`, `step.signing`, `cardStepComplete` and `documentWritten`: obtaining a card signature does not prove the timestamp or output-file write succeeded.

## Card photo and details on iPhone (December 2026 review)

**Settings → Saved cards → Read card** and the plus button open the foreground viewer outside Signing.
Each card has its own page for the saved copy, PIN status, signing certificate and removal. Opening a
page does not select a different signer. Each saved copy appears as a card even if the signing
certificate is unavailable. Unlocking the copy can show the holder’s name for this foreground session.
To add a missing certificate, open the card and choose **Link to card**. If the exact copy is
already unlocked, the app can fill in the document number, birth date and expiry date without
another scan of the back. Reading the same document requires no signing PIN. A different card
cannot take over the chosen copy.

The viewer has a local NFC / Card reader choice, independent of the app's signing method and PIN store. Scanning the back with the rear camera or choosing a photo fills three fields locally. The user can also type them from the illustrated front. Only the final Read action starts a chip operation.

- NFC uses one Core NFC sheet with no automatic authentication retries. On iOS 26.4 and later, request the travel application directly at discovery. On older systems select it once if needed. Keep the signing discovery order unchanged. Verify the chip data and require a Moldovan DG11 personal number. A scanned number must match it. The details transport does not use signing diagnostics.
- After the travel read, iOS 26.4 and later use Core NFC to poll for IAS on the same sheet while the user keeps the card still. Release the old tag, accept just one tag, connect and then check its nonempty identifier and selected application. Bound the optional step to seven seconds. Older systems and the dongle select IAS on the original connection.
- From IAS, select the Generic ADF and read the public certificate from EF0001. Consider it only if it parses and the holder matches the verified IDNP. Never issue a signing PIN command or request a second presentation.
- Contactless identifiers [can change on activation](https://www.icao.int/publications/documents/9303_p10_cons_en.pdf#page=13). Within the same uninterrupted sheet, accept a changed identifier without a second question when the holder matches and no document link, registered certificate or chosen account conflicts. A pre-existing certificate-keyed copy requires an exact unlocked document match. This assumes the user kept the same card in place. The holder number alone cannot distinguish two previously unseen cards belonging to one person.
- The review build shows a stage code for an incomplete certificate read. NFC-10 identifies direct selection or a missing first identifier, NFC-11 discovery, NFC-12 multiple or unsupported tags, NFC-14 connection, NFC-15 the read or holder check, NFC-16 an unexpected application and NFC-17 a missing second identifier. These last two replace the ambiguous NFC-13 check. Tag identifiers stay in memory for the current sheet.
- **Read card** and **+** can repair an existing saved copy. Match the exact document reference or the original certificate account, keep the protected payload and fill only an empty link. Show success only after reading back both the registration and its matching marker. A missing certificate on an ordinary read leaves the document visible and explains why PIN setup is unavailable. A targeted link request must match its chosen account.
- **Save PIN** is optional after registration and remains available on the card’s page. The user enters their existing signing PIN twice. Save only for the displayed certificate after rechecking its exact registration. Create a new, device-only Keychain item requiring user presence. Never replace another item. The chip checks the PIN only during signing.
- For a dongle, require a single 13-digit holder identifier in the selected certificate. Check it against the scanned identifier when available. Open a fresh, sensitive CryptoTokenKit session and select the travel application first. Require the signed DG11 personal number to match the selected holder. Then try to confirm the exact certificate on that same connection before linking the copy. If the OS resets the reader, the reader monitor can confirm the exact same certificate in that reader. Reject a different certificate. If confirmation is unavailable, the user can still save the photo and details without a certificate. Signing still checks the exact certificate before using a PIN.
- The shared document reader checks the document data and presents the chip portrait, the printed document expiry and the available fields. Success here is a read status. It makes no claim about a signing certificate's validity.
- Saving the portrait and details is optional. Each copy requires device-owner authentication and can be opened without the physical card. The device-only Keychain index holds an opaque copy reference and, when available, a certificate digest. Older v1 copies already use that digest as their account. Unlocking a v1 copy can restore the link for a v2 copy with the exact same document reference. A verified read of that document can also supply the matching certificate. Never infer a link from a name or a shared holder alone. **Delete saved copy** removes only that copy.
- After a fresh read, **Save card** sits above **Close**. Both buttons fill the footer width and stay at the bottom of the sheet while the user scrolls. A new scan stays in memory until Save card stores the protected portrait and fields and registers the matching certificate, when available. Check the persisted link before showing confirmation. Close discards an unsaved scan. Existing copies are linked in place and have one Close action. Offer field copying and photo export only on the saved result. Show PIN setup there only for a matching registered signing certificate without a saved PIN. The card’s own PIN settings remain independent of the photo.
- After a complete NFC signing batch, show **Add card details** if the exact signing certificate was registered and has no linked document. This starts a separate, optional read for that card only. Signing itself never requests document access.
- The viewer hides when inactive. App switching preserves manual input, scanned fields and fresh chip results only in memory. The camera pauses. Interrupted chip operations require an explicit new tap. Closing the sheet, losing protected data or terminating the process drops the draft.
- Backgrounding clears the unlocked Keychain copy and its prefilled fields, and cancels pending authentication. For an open saved result, retain only the account reference and request a fresh unlock for that exact account on return. The NFC card face and portrait already visible on the home screen can remain in the app switcher.
- A paired Mac can [request a saved copy](../spec/phone-signer.md) independently of signing. For each request, show the receiving computer’s name in the foreground and require approval and fresh device-owner authentication. Only the selected copy whose holder matches the current signing certificate may be sent. This uses no NFC session or signing PIN. Pairing, signing and browser authentication never request the portrait or open these items.
- The idle home screen checks the local index. With one saved copy, it requests device-owner authentication once per foreground session. A cancellation leaves an explicit unlock action. For several copies, an exact link to the selected certificate can identify one copy. Ambiguous matches require the user to choose one. **Use another card** suppresses the previous portrait and automatic unlock. A selected signing identity must match the saved holder before a portrait appears on that card. Opening the details sheet from this preview reuses the foreground unlock. A successful local authentication now opens all available saved copies with the same authenticated context. Switching between those cards reuses the foreground cache, with each card retaining its own document and certificate checks. Background, device lock and mode changes clear every cached copy. Phone-to-computer transfers still request fresh approval and authentication.
- Each saved document value or signing certificate value can be copied to the local clipboard for 60 seconds. Export photo sends a full-resolution PNG to Files or Photos. The system photo picker supplies only the selected image. Only exporting to Photos requests add-only permission. The export excludes metadata. The user controls the exported file.

### Device results

The iPhone 11 Pro returned NFC-13 during a two-stage read. On an earlier build that checked the selected application and asked about the card, the owner confirmed that **Save PIN** appeared. The automatic flow still needs a physical retest. This checks the combined read and the PIN option. It does not establish that a PIN was stored or tested on the device.

On 23 December 2026 the owner confirmed that the revised viewer displayed the portrait and document details on iPhone 11 Pro with iOS 27.3.1. The first attempt had reached the travel application selection error after reading the signing certificate. The successful build starts in the travel application. The owner also saved the result, closed the viewer and reopened the saved copy with the card away from the phone. The owner confirmed that Face ID unlocked the saved preview on the main screen and View details reused that unlock. The first dongle test failed to open the document. The owner confirmed that the updated dongle flow, which opens the travel application first, displayed the photo and details in a fresh read. No private captures are required.

### Owner acceptance on a physical iPhone

For the combined read, start from **Saved cards → +** with an existing document-only copy. Read the same card via NFC. Check that one card shows the saved photo, signing certificate and **Save PIN** without another tap or a same-card question. Open PIN setup and cancel. Reopen the card from Settings and check that the action remains available.

1. Open the viewer with Demo mode off. Scan the back, review the document number and both four-digit years, then tap Read via NFC. Keep the card at the top of the phone until the sheet finishes. Check that no signing PIN is requested.
2. For a new card, check that copy buttons, photo export and PIN setup are absent. Close without saving and check that no new registration appears. Read again, scroll down and tap Save card. Check that the same screen reveals copy buttons, photo export and, with a linked certificate and no stored PIN, PIN setup. Check for one saved card with both the certificate and photo. Close, reopen and cancel authentication. No photo should appear. Unlock again with the card away from the phone and check the saved-copy label. Background the app and return to verify the open copy cleared.
3. In Saved cards, choose Read card and Card reader. Try the manual path with a compatible dongle and the card inserted. Check for one progress indicator during the read and a single card in the list after saving it by both methods. A second eID should get a separate entry. Delete only a test copy that you intend to remove.
4. Return to the empty Sign screen with a single saved copy. Verify that owner authentication displays the saved card and View details opens it without another prompt. Cancel authentication on a new launch and confirm the manual unlock control remains.
5. Open a document directly for signing. There should be no photo read or authentication prompt for a saved copy in document review. There is no need to sign a document during this check.

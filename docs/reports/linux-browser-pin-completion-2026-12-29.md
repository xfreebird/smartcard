# Linux browser PIN saving and installed-client accounts

The GNOME source now completes the pending browser PIN-saving work for the supported native USB profiles and installed desktop clients. This follow-up starts from integration commit `54106f73`, with the working changes described below.

## Behavior

- Every USB browser request needs fresh local consent. An existing website trust grant cannot bypass this. A page-provided PIN is ignored for USB tokens.
- The PIN form offers saving. The PIN is stored only after the matching verified signing result, never merely after approval. A declined save, failed operation, mismatched result or duplicate completion cannot create a credential.
- Secret Service accounts bind the complete certificate SHA-256, provider and PIN role. Native ePass2003, native IDPrime user/signature, SAC MPass, installed SafeNet and installed CryptoMate64 credentials have separate account namespaces. An installed provider cannot read the native SafeNet user's PIN.
- Saved credentials require local confirmation after consent. Discovery enumerates public account metadata without unlocking or reading PINs. Disconnected token PINs remain manageable in USB-token settings.
- Forget, disable and shutdown revoke pending storage. If revocation races a write, or a Secret Service write throws with an uncertain outcome, the exact account is rolled back before successful metadata is published. Unrelated accounts remain untouched. A wrong or uncertain authentication invalidates only the selected provider/role account, with no automatic retry.
- Existing eID agent consent and storage behavior is preserved. The earlier token changes accidentally added token-specific confirmation/saving rules to that path; this is corrected.

## Validation

Fedora 44 aarch64, Swift 6.4.1, GTK/libadwaita, existing VM at 4 GB with **no USB passthrough**. All controller tests use synthetic certificates, a fake keyring and fake signing callbacks. No real token PIN was submitted.

- Native GNOME app build passed.
- The affected controller/browser/MPass/native-PIN/card-art/menu subset passed **121 tests, zero failures**. This included 80 controller tests, 15 native PIN tests, 7 browser PIN tests, 7 MPass policy tests, 9 card-art tests, one MPass PIN-dialog test and two token-menu tests.
- The final bounded rerun passed **11 tests, zero failures**. It contains all eight browser-save cases, the MPass PIN dialog and both token-menu cases. This adds the write-then-throw rollback case and uses the final save-revocation implementation. X11 was forced for valid screenshot capture.
- The final production-stylesheet recapture passed **3 tests, zero failures**, using one build worker. Screenshot fixtures now install `Style.css` before constructing widgets, matching application startup.
- Scoped `git diff --check` passed. The Fedora guest was shut down cleanly after collecting results, with no USB device attached.

The first source-wide focused run exposed stale no-save assertions and unrelated preexisting dialog-test instability. The final affected subset above passes. No full-project success is claimed, and no hosted CI was run.

Physical Secret Service unlock/reuse, issuer-installed provider signing and real MPass login remain hardware acceptance work. SafeNet desktop login still requires compatible separately installed software. This change does not supply mobile SafeNet MPass support.

## UI evidence

The GTK fixtures use fictional identities and no hardware or real keyring. Initial root-display captures were black and were rejected. Forcing `GDK_BACKEND=x11` made the widgets and captured display agree. A follow-up found that the fixture omitted the production stylesheet. Those initial unstyled images were superseded. The final three-test run installed the actual `Style.css` before constructing widgets. The following replacement originals were opened and inspected, including the white ellipsis and circular target in both themes. The black area outside each window belongs to the isolated Xvfb display.

1. **ePass2003 token options — good.** The ellipsis is on the face, the date uses the same spaced format as the ID card, and the disabled Change PIN entry explicitly says Not implemented. Opening the menu preserves certificate selection. The lower status and signer use separate lines.

[<img src="linux-browser-pin-completion-2026-12-29/native-pin-help-epass-menu-light.png" width="540" alt="Linux ePass2003 face with ellipsis options, consistent expiry, disabled PIN-change stub and separate status lines">](linux-browser-pin-completion-2026-12-29/native-pin-help-epass-menu-light.png)

2. **SafeNet token options, dark — good.** The same menu placement, disabled stub and separate guidance apply to the signature role. The card artwork and status remain readable.

[<img src="linux-browser-pin-completion-2026-12-29/native-pin-help-safenet-signature-menu-dark.png" width="540" alt="Linux SafeNet token menu in dark appearance with disabled Change PIN stub">](linux-browser-pin-completion-2026-12-29/native-pin-help-safenet-signature-menu-dark.png)

3. **MPass PIN with separate SAC credential — good.** The form names the installed client, shows the public certificate fingerprint and explains the credential may differ from PDF signing. Remember PIN is visible with its certificate, role and signing-method scope. The test checks the selected save value is returned.

[<img src="linux-browser-pin-completion-2026-12-29/mpass-sac-manual-pin-light.png" width="540" alt="Linux MPass PIN form with separate SafeNet Authentication Client identity and Remember PIN choice">](linux-browser-pin-completion-2026-12-29/mpass-sac-manual-pin-light.png)

These captures establish presentation for the shown English fixture states. Unit/widget checks cover labels, disabled actions, selection preservation and save-value behavior. They do not establish screen-reader announcements, full keyboard accessibility, every translated compact layout or physical protected credential reuse. No accessibility compliance claim is made. [Capture metadata](linux-browser-pin-completion-2026-12-29/capture-metadata.json) records hashes and setup.


## Illustrated saved-token settings follow-up

The latest native source rebuilt successfully and the exact three settings fixture tests passed with **zero failures**. The pass covers ePass2003 and SafeNet saved records, correct illustrations, shared expiry formatting, scoped PIN-role labels, shortened fingerprint with full tooltip, explicit confirmed deletion and preservation of an unrelated eID credential. The USB settings test preserves the separate native support and installed-client switches.

All six light/dark originals were opened and inspected. The saved records keep the illustration, holder, expiry, PIN role and credential scope readable, while deletion and fingerprint copying remain separate. The active support descriptions use neutral foreground text in both themes. The disabled MPass row is intentionally dimmed when native USB support is off. The images use fictional identities, a fake vault and the production stylesheet, with no real PIN or device command. No screen-reader compliance or physical keyring acceptance is claimed. Fedora shut down cleanly after collection.

[<img src="linux-browser-pin-completion-2026-12-29/usb-token-settings-disconnected-epass-light.png" width="540" alt="Linux saved ePass2003 record showing token illustration, holder, expiry, PIN role and explicit delete/copy controls">](linux-browser-pin-completion-2026-12-29/usb-token-settings-disconnected-epass-light.png)

[<img src="linux-browser-pin-completion-2026-12-29/usb-token-settings-disconnected-safenet-dark.png" width="540" alt="Linux saved SafeNet signature-PIN record in dark appearance">](linux-browser-pin-completion-2026-12-29/usb-token-settings-disconnected-safenet-dark.png)

[<img src="linux-browser-pin-completion-2026-12-29/stable-usb-preferences-light.png" width="540" alt="Linux USB support settings with readable neutral descriptions">](linux-browser-pin-completion-2026-12-29/stable-usb-preferences-light.png)

[All capture metadata and theme variants](linux-browser-pin-completion-2026-12-29/settings-capture-metadata.json). See [the settings implementation report](linux-token-settings-records-2026-12-29.md).

# GNOME saved-token records and readable settings descriptions

This follows the owner's USB-token settings screenshots. It updates the existing GNOME settings and saved-PIN record, preserving the device/credential distinction.

- USB-token settings descriptions use the theme's foreground color at 85% opacity. They do not inherit a link tint. The change applies to the main USB-token settings entry, support switches, installed-client descriptions and saved records.
- A saved ePass2003 or SafeNet record reuses its existing device illustration. The holder is the headline, followed by family or installed provider and the certificate expiry in the shared `dd MM yyyy` format. Long holder names may use two lines.
- The credential section identifies the PIN role and states only that the PIN is saved in GNOME Keyring. There is no persisted validation flag, so the view makes no verified/unverified assertion and adds no protocol operation.
- SHA-256 is secondary monospace metadata, showing 16 hex characters. Its complete value remains available through the tooltip, accessible label and explicit copy button. It is not presented as a PIN.
- Deletion remains a separate trash button with its existing confirmation. Clicking the record itself does not delete a PIN or activate a device. USB device PIN-change stubs remain separate from saved credentials.

Swift syntax and scoped whitespace checks pass. The native Fedora 44 aarch64 build passed with Swift 6.4.1, followed by **three focused GTK fixture tests, zero failures**. The tests retain the exact account on confirmed deletion, preserve unrelated accounts and verify the illustrated record and full fingerprint tooltip. They use synthetic identities and a fake vault, with no USB passthrough or real PIN/device operation. Fedora was shut down cleanly afterward.

The six light/dark originals use production `Style.css`, loaded before widget construction. The following three exact captures were opened and inspected in this follow-up.

1. **ePass2003 saved record — good.** The token image, holder, spaced expiry, user role, storage description, fingerprint and separate delete/copy controls are visible. The record remains manageable with USB support off.

[<img src="linux-browser-pin-completion-2026-12-29/usb-token-settings-disconnected-epass-light.png" width="540" alt="GNOME ePass2003 saved PIN record with actual token illustration, separate role and storage text, compact fingerprint and explicit delete/copy buttons">](linux-browser-pin-completion-2026-12-29/usb-token-settings-disconnected-epass-light.png)

2. **SafeNet saved record, dark — good.** The matching token illustration and signature role distinguish this credential. Active descriptions use readable theme foregrounds; the disabled MPass setting above is intentionally dimmed while USB support is off.

[<img src="linux-browser-pin-completion-2026-12-29/usb-token-settings-disconnected-safenet-dark.png" width="540" alt="GNOME SafeNet saved PIN record in dark appearance with token illustration, signature role and readable storage description">](linux-browser-pin-completion-2026-12-29/usb-token-settings-disconnected-safenet-dark.png)

3. **USB-token settings, light — good.** Support and installed-client descriptions remain readable in the active state. PIN guidance sits with device support, separate from the saved-PIN section.

[<img src="linux-browser-pin-completion-2026-12-29/stable-usb-preferences-light.png" width="540" alt="GNOME USB-token settings with readable support and client descriptions and separate saved-PIN section">](linux-browser-pin-completion-2026-12-29/stable-usb-preferences-light.png)

[Capture metadata and all six hashes](linux-browser-pin-completion-2026-12-29/settings-capture-metadata.json) record the native environment and selected tests. The black area outside the windows belongs to the isolated Xvfb display. Physical storage, screen-reader announcements and every translated or compact layout remain separate acceptance work. These screenshots do not establish accessibility compliance.

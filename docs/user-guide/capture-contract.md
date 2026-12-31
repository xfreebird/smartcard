# Guide pictures: what every platform captures

One set of screens for all apps, so one text can describe them. Files go to
`website/static/img/guide/<asset>/<en|ro|ru>/<scene>.png`, where `<asset>` is `macos`, `windows`, `windows7`, `linux`,
`iphone`, `ipad`, `android-phone` or `android-tablet`. A scene an app does not have is left out and listed, never faked.

## Rules

- The current source of this branch, a Debug build, the native interface in each language. Light theme.
- Screenshot capture mode, so no demo banner or demo wording is visible (`MSIGN_SCREENSHOT_CAPTURE=1`, Android `store_capture`).
- Fictional people only: Popescu Ion, Rusu Ana. Sample document: `docs/user-guide/samples/contract-<language>.pdf`, shown as `contract.pdf`.
  Names of real people, hosts, computers, networks and file paths of a real account never appear.
- No real card, token, PIN, account or website. No PIN digits in clear.
- Whole window (desktop) or whole screen (phone, tablet), native pixels, active-window look, no cursor, no other window,
  no cropped button, no tooltip, no loading state unless the scene is about it. Clock 9:41 on phones.
- One window size per app for main pages: Windows and Linux about 1280 by 860 points. Dialogs may be captured inside the main window.
- The issuer reads `MDQSign`, not a demo label, in every place it shows.

## Scenes

| Scene | What it shows |
| --- | --- |
| `connect` | Sign page before a reader or card is connected |
| `sign-empty` | Sign page, card ready, no document yet |
| `sign` | Sign page, card ready, `contract.pdf` added |
| `sign-signers` | The same, `contract.pdf` already signed by two people |
| `sign-token` | Sign page with a USB token (ePass2003) selected and `contract.pdf` added |
| `sign-phone` | Desktop: Sign page with a connected phone. Phone or tablet: not captured |
| `nfc-sign` | Phone: Sign page set to NFC. Phones only |
| `phone-scan`, `phone-code` | Desktop: connection dialog with the QR code, then with the digits. Phone: scanning step, digits step |
| `stamp` | Stamp editor with the stamp switched on, on the sample contract |
| `pin` | PIN prompt for `contract.pdf`, filled in (dots), Sign active. The digits exist only in the capture copy |
| `progress` | Signing in progress |
| `success` | The signed document with its actions |
| `sign-failure` | Signing stopped by a network or timestamp problem |
| `verify-empty` | Verify page before a file is chosen |
| `verify` | A valid signature |
| `verify-details` | The same with the signature details open |
| `verify-invalid` | A changed document |
| `documents` | Documents page with signed files |
| `details` | One saved document opened |
| `browser` | Browser start page with the bookmarks |
| `browser-consent` | A website asks for a signature |
| `browser-settings` | Browser connection settings |
| `cards` | Saved cards |
| `card-details` | The details of one saved card |
| `tokens` | USB token settings with one token and its saved PIN |
| `pin-change` | Change PIN form filled in (dots), all rules met |
| `pin-changed` | PIN changed |
| `protect-password`, `protect-decrypt` | Protect a file with a password, open it |
| `settings` | Main settings page |
| `stamp-settings` | Stamp settings |
| `mcp`, `mcp-review` | Desktop: local automation settings, and a request to approve |

## Record

Each platform writes `docs/user-guide/evidence/<asset>.json`: source commit, build, language, scene, pixels, SHA-256, and the
position of every visible label when the platform can report it (`labels`: text and its box in percent of the picture).

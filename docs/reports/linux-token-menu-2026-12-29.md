# Linux USB token menu and layout

This follow-up starts at draft PR #44, commit `54106f73`. It changes the GNOME presentation only. No PIN change, reset, unblock, initialization or real-device command is added.

## Implemented

- A visible, keyboard-focusable ellipsis sits on the selected USB token face. The GTK button is a sibling overlay, so opening options does not also activate the card or change the chosen certificate. The button has a localized **Token options** label and tooltip, a visible focus outline and a 32-point target. It is disabled while navigation is busy. Existing right-click, long press, Menu and Shift+F10 access remain available.
- The token illustration and title reserve room beside the options target in large and compact wallets. The existing native GTK context menu remains the only menu; there was no duplicate below-token menu to remove on GNOME.
- Each connected USB-token menu includes disabled **Change PIN — Not implemented**. Its action is permanently disabled and has no handler. Existing role-specific PIN guidance and saved-PIN management remain separate. The operational eID PIN-change action is unchanged.
- Token expiry already shares `Format.cardDate`, using `dd MM yyyy`. The footer can stack status and expiry if they cannot fit on one line instead of shrinking status text. Reading and error states retain their own status instead of displaying Ready to sign.
- The workspace/browser reader status keeps connected counts together and lets a long signer name wrap onto two lines. The full text remains available to accessibility and tooltips.

## Validation

Swift syntax parsing and scoped whitespace checks passed on the Mac. Existing fixture tests were extended to open the actual ellipsis, preserve the selected certificate, show the disabled stub and prove it opens no PIN form or signing request.

Native GNOME build passed on Fedora 44 aarch64 with Swift 6.4.1. The affected 121-test subset passed with zero failures, including both token-menu cases and nine card-art tests. Both menu cases passed again in the final bounded 11-test run. The tests open the ellipsis, assert unchanged certificate selection, check the Not implemented stub and prove it opens no PIN form or signing request.

[Inspected native fixture captures](linux-browser-pin-completion-2026-12-29.md#ui-evidence) show the token-face ellipsis in its circular target, menu content, consistent expiry and separated status lines. The initial unstyled images were superseded after finding the fixture omitted the application stylesheet. Screenshot mode now loads the actual `Style.css` before constructing widgets. The final bounded recapture passed exactly **3 tests, zero failures** with one build worker. Accepted replacement originals show the white ellipsis in both light and dark appearance, matching production startup styling. Accessibility announcements, physical hardware and Secret Service acceptance remain open.

## Files

- `linux/Sources/MoldSignGnome/Presentation/DesignSystem/CardItem.swift`
- `linux/Sources/MoldSignGnome/Presentation/DesignSystem/CardArt+USBToken.swift`
- `linux/Sources/MoldSignGnome/Presentation/DesignSystem/ReaderStatusIndicator.swift`
- `linux/Sources/MoldSignGnome/Presentation/DesignSystem/Style.swift`
- `linux/Sources/MoldSignGnome/Presentation/Views/CardWallet.swift`
- `linux/Tests/MoldSignGnomeTests/PageTests.swift`
- `linux/Tests/MoldSignGnomeTests/Support/GTKTestSupport.swift`

Shared localized keys are exported from `localization/catalog.json` by the coordinating change.

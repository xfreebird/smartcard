# Apple token options and compact layout

The shared production card selector now places USB-token options on the token face on macOS and iOS. The eID options keep their existing placement.

- The upper-right native Menu uses a visible ellipsis, a 44-point target, the localized Token options label, and the existing `reader.options` accessibility identifier. It is a sibling of the token's combined accessibility element, so the face's display label does not absorb the control.
- The header reserves room for the menu and reduces only the token artwork width in that presentation. Holder, organization, issuer and expiry remain outside the action target.
- Token options below the carousel are removed. The shared selector covers Sign, reader/Home and settings presentations that use it. The selected reader value is captured by the menu. Busy or non-selected token pages cannot open it.
- The menu and USB-token settings include a disabled Change PIN — Not implemented entry. Its closure is empty. It cannot connect to a token, submit a PIN, change a credential, reset or initialize anything. Existing read-only PIN guidance remains available.
- Token dates continue to use the same `IdentityCardContent.certificateExpiryDate` formatter as ID cards, producing `29 12 2027`. Footer fitting now measures status and expiry together. Compact layouts replace the expiry wording with the calendar icon and keep every date digit visible.

Changed production files

- `apple/Apps/Shared/DesignSystem/USBTokenFace.swift`
- `apple/Apps/Shared/Screens/Components/CardSelector.swift`
- `apple/Apps/Shared/Screens/USBTokenSettingsView.swift`

Localization uses the shared `token_pin_change_not_implemented` key supplied by the canonical localization export.

## Validation and capture support

Swift parser and whitespace checks passed. The focused macOS hosted run passed 2 of 2 tests, with zero skips or failures, after building the actual shared/macOS screens. The final result is `/tmp/esemnbun-token-options-20261229-02.xcresult`. No hardware operation occurred in this work stream. The main integration stream owns the physical iPhone build and final checks.

`TokenSettingsFixtureTests.testTokenFaceOptionsAndCompactDatesFixtures` mounts the production selector with fictional long personal and organization names, ePass2003 and SafeNet profiles, widths 288 and 400, and EN/RO/RU. Its attachments capture the closed card and native menu button. A bitmap from a hosted view cannot establish that a system popup opens correctly. Opening the native popup, keyboard interaction, VoiceOver announcement and accessibility focus need separate live interaction checks.

All twelve final hosted captures were saved and inspected. The first capture pass exposed macOS borderless Menu styling replacing the custom button with tiny black dots. The final button style preserves the visible white ellipsis and circular surface. The reserved header keeps it clear of artwork, holder and issuer. Long holder names truncate inside their own row and organization names wrap, preserving status and the full date. Romanian and Russian use the compact calendar/date footer when the wording does not fit.

The fixture asserts selection stability, unchanged full dates, disabled native token PIN change and absence of PIN/consent requests. It uses an isolated in-memory vault and a transport factory that fails if called. No real token or identity is involved.

For a generated macOS screen-test project, run the offline scheme and select
`-only-testing:ScreenTestsmacOS/TokenSettingsFixtureTests/testTokenFaceOptionsAndCompactDatesFixtures`.
The existing `scripts/ci/test-apple-screens.sh` shows the source list and isolated scheme environment, but does not expose a focused-only argument. Use a private generated project for the focused local run. No hosted CI is required.


## Final hosted appearance

These are unmodified screenshots of native SwiftUI hosted views with fictional data, not the installed app or real hardware. They show the closed menu control only. All variants are in [the Apple capture folder](token-menu-followup/apple/).

[<img src="token-menu-followup/apple/epass-288-en.png" width="296" alt="Compact ePass2003 face, long fictional names, full date and circular options control">](token-menu-followup/apple/epass-288-en.png)

[<img src="token-menu-followup/apple/safenet-288-ru.png" width="296" alt="Compact SafeNet face in Russian, full date and options control clear of artwork">](token-menu-followup/apple/safenet-288-ru.png)

[<img src="token-menu-followup/apple/epass-400-ro.png" width="360" alt="Wide ePass2003 face in Romanian">](token-menu-followup/apple/epass-400-ro.png)

No VoiceOver announcement recording or native-popup interaction capture is included. Screenshot inspection does not establish accessibility compliance.


## iOS hosted acceptance

The same two focused tests ran on the dedicated **eSemnBun Permission Review**, iPhone 11 Pro simulator, iOS 27.2, UDID `E17CAE7F-47EA-4616-8EB4-E52D4CF9F2F3`. The final run passed **2/2**, zero skips or failures. Result `/tmp/esemnbun-token-options-ios-20261229-04.xcresult` records execution, not an empty successful selection. The simulator was initially shut down and was shut down again after this run. No other simulator or installed app was changed.

The first iOS build caught a fixture calling the macOS-only signing-source selector. The fixture now uses the mobile signing-method selector on iOS. The existing private capture host also needed a minimal SwiftUI scene and generated scene manifest to launch under the iOS 27.2 SDK. Those `/tmp` host changes are test harness maintenance, not app implementation. An intermediate run passed but its artificial short window cropped the card bottom after the phone safe area was applied. Those images were rejected. The final fixture height includes that safe area.

Four final compact iOS captures, ePass2003 and SafeNet in English and Russian, were saved unchanged and inspected. The complete card, menu circle and expiry date are visible. The fixtures use fictional long holder and organization names and the production native SwiftUI selector. They do not establish physical USB connectivity, PDF signing, protected storage or real app presentation.

[<img src="token-menu-followup/ios/epass-288-en.png" width="296" alt="iOS hosted ePass2003 face with complete card, full date and circular options control">](token-menu-followup/ios/epass-288-en.png)

[<img src="token-menu-followup/ios/safenet-288-ru.png" width="296" alt="iOS hosted SafeNet face in Russian with complete card and compact full expiry date">](token-menu-followup/ios/safenet-288-ru.png)

A hosted-view bitmap cannot include an opened system Menu popup. No popup interaction or VoiceOver recording is claimed, and no additional UI automation harness was added.

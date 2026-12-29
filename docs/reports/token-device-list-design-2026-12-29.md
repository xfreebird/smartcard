# Apple USB-token settings and saved credentials

The user's two iPhone screenshots exposed low-contrast explanations, a long unillustrated saved-credential list and the unavailable PIN-change action mixed into saved records. The screenshots remain private. The evidence below uses only fictional certificates and existing product artwork.

## Changes

- The USB-token entry in iOS Settings and Mac device settings keeps the original blue key icon, a neutral-gray disclosure chevron, a clear title and explicit theme-aware primary text. Product illustrations appear inside saved-token records. The entry keeps its existing action and accessibility identifier. Its description cannot inherit blue accent tint from the Button.
- Native USB support explains itself in a single controlled label layout with primary text. It adapts to light and dark appearance.
- Saved-token rows show a product illustration, family and owner first. Role, built-in or installed-client scope, an abbreviated SHA-256 fingerprint and stored status follow in a readable order.
- The Saved badge describes storage only. An entry without a successful recorded check additionally says Not checked. Nothing claims that a disconnected token is ready, that the current PIN will work or that a physical check took place during presentation.
- Remove saved PIN retains its destructive role, visible label, captured account and confirmation alert. Only its button is disabled while an operation is busy. Reading the row remains possible.
- The unavailable Change PIN action and read-only help live in a separate Device options section. They no longer resemble saved credentials. The action remains disabled and its closure remains empty.
- Existing eID records, native token operations, provider binding, account keys and storage lifecycle are unchanged.

## Focused native checks

`TokenSettingsFixtureTests.testSavedTokenPINRowsReadabilityFixtures` renders actual production views with an in-memory vault, synthetic public certificate and an unavailable transport. It checks that the expected native and installed-client accounts remain distinct and that rendering changes neither their identities nor the consent/PIN state. The Mac capture includes ePass2003, SafeNet signature PIN and a separate SafeNet Authentication Client MPass record.

| Check | Result |
|---|---|
| Mac baseline fixture | 1 passed, zero failures/skips |
| Final Mac fixture after updated private host strings | 1 passed, zero failures/skips |
| Mac EN/RO/RU, light/dark source views | Captured and inspected |
| New iOS settings fixture | Interrupted during compilation to relieve host memory pressure, no test pass claimed |
| Native device interaction, biometric storage or real signing | Not performed here |

Mac final result is `/tmp/esemnbun-token-list-after-20261229-02.xcresult`. The initial after-capture host had a stale private localization copy and showed raw keys. Those captures were rejected. The app's catalog was current; refreshing only the private capture host fixed the evidence.

The latest iOS settings run is `/tmp/esemnbun-token-list-ios-after-20261229-01.xcresult`, with build log `.local/token-menu-followup/apple-list-ios-after-01.log`. It was explicitly interrupted before test execution when the integration host ran short of memory. The owned eSemnBun Permission Review simulator was shut down. No other simulator or the physical app was stopped. Earlier 2/2 iOS menu/date results in the Apple token-menu report predate this saved-list styling and do not validate it.

## Native hosted comparison

These are unmodified bitmaps of native SwiftUI hosted views, with fictional records and inactive native window controls. They establish presentation only. Delete actions, screen-reader announcements and focus order were not exercised. No accessibility-compliance claim is made.

| Before | After |
|---|---|
| [<img src="token-device-list-design/apple/before-saved-token-list-en-light.png" width="320" alt="Before, unillustrated saved PIN rows with repeated full warnings">](token-device-list-design/apple/before-saved-token-list-en-light.png) | [<img src="token-device-list-design/apple/after-saved-token-list-en-light.png" width="320" alt="After, illustrated saved token entries with role, scope and stored status">](token-device-list-design/apple/after-saved-token-list-en-light.png) |
| [<img src="token-device-list-design/apple/before-saved-token-list-en-dark.png" width="320" alt="Before, saved-token list in dark appearance">](token-device-list-design/apple/before-saved-token-list-en-dark.png) | [<img src="token-device-list-design/apple/after-saved-token-list-en-dark.png" width="320" alt="After, saved-token list with readable dark appearance">](token-device-list-design/apple/after-saved-token-list-en-dark.png) |

Romanian and Russian variants are in [the evidence folder](token-device-list-design/apple/). Artwork is decorative and hidden from accessibility. Family/owner and credential details form separate readable groups, with deletion outside those groups. These are implementation properties, not recorded VoiceOver results.

## Main-menu icon follow-up

After the native list capture, the owner requested the original blue key icon in the main USB settings entry. The final source restores `key.horizontal`, keeps description text primary and forces the disclosure image to neutral `Color.secondary` using the same default image style as the other device rows. Product artwork remains in saved-device records. Parser and whitespace checks passed for this small follow-up. No further build or simulator was started in this work stream. The integration owner handles the updated physical iPhone build.

The saved-record comparisons above still apply. Files named `*token-settings-entry*` in this report's evidence folder show the intermediate illustrated main-menu entry and are superseded by this correction. They are not evidence for the final main-menu icon.

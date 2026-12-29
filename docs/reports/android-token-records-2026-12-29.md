# Android USB token records and settings entry

Follow-up to [the token-face menu changes](android-token-menu-2026-12-29.md), implemented in the current integration worktree. Unpublished.

USB settings now separates connected devices from saved PIN records. Both reuse the existing ePass2003 and SafeNet artwork. Each record presents the family, manufacturer and built-in signing scope, holder when metadata is available, PIN role and short SHA-256 certificate fingerprint. Saved records use a neutral lock and **PIN saved** label. The UI makes no verification claim and does not query or test the PIN.

The USB settings entry places its description below its title and uses the theme's foreground text color. Support descriptions use the same readable foreground. Material theme surfaces and text adapt to light and dark appearance. Records have separate boundaries and spacing. The destructive delete action has its own 48 dp target and still requires confirmation with the exact account's description. The record itself is not clickable and does not load a credential.

The connected-device options menu offers public details, a disabled **Change PIN — Not implemented** stub and existing guidance. The stub is not presented as a saved credential. This page only observes the existing wallet and public metadata. It adds no device commands, PIN lookup, signing, unlock, reset or initialization operation.

## Current visual review

These current-run captures were inspected. They use fictional Robolectric public metadata and opaque storage fixtures. They do not show a physical token or prove Android Keystore or biometric behavior.

| Step | State | Result |
|---|---|---|
| 1 | USB settings entry, light appearance | Healthy. Title and dark neutral description remain distinct and readable. |
| 2 | USB settings entry, dark Russian 320 dp | Healthy. Theme foreground text wraps without clipping the USB entry. Existing bottom-navigation abbreviation remains outside this token-list change. |
| 3 | Connected and saved records, light appearance | Healthy. Artwork, scope, role and fingerprint distinguish the records. Delete stays separate from identity content. |
| 4 | Saved ePass2003 and SafeNet records, dark Russian 320 dp | Healthy. Product, holder, user/signature role, fingerprint and saved state remain readable with separated record boundaries. |

[<img src="token-settings-android-2026-12-29/entry-light-en-phone.png" width="280" alt="Current USB settings entry with readable dark description in the light Android theme">](token-settings-android-2026-12-29/entry-light-en-phone.png)
[<img src="token-settings-android-2026-12-29/entry-dark-ru-320.png" width="280" alt="Current dark narrow Russian USB settings entry with theme foreground description">](token-settings-android-2026-12-29/entry-dark-ru-320.png)

[<img src="token-settings-android-2026-12-29/saved-light-en-phone.png" width="280" alt="Current illustrated connected and saved token records in light appearance">](token-settings-android-2026-12-29/saved-light-en-phone.png)
[<img src="token-settings-android-2026-12-29/saved-dark-ru-320.png" width="280" alt="Current dark narrow Russian saved token records with separate role, fingerprint and removal action">](token-settings-android-2026-12-29/saved-dark-ru-320.png)

## Verification

The final focused run passed **9 tests, zero failures**.

- `TokenSettingsRecordsUiTest` passed both new light and dark/narrow cases. They check illustration and built-in scope presence, role and fingerprint visibility, non-clickable record content, 48 dp delete targets, account-specific confirmation and cancellation preserving the account. No signing-service PIN-change calls occur.
- The two selected `TokenPinDesignUiTest` checks passed, covering the support switch and disconnected saved roles/removal.
- `TokenPinChangeHelpUiTest` passed all 5, retaining the earlier on-face menu, no-write stub, role-specific help, saved-PIN navigation and eID behavior.

The first local run exposed the framework's smaller default icon-button bounds. Explicit 48 dp targets fixed that finding before the passing rerun. Source whitespace checks passed. No CI, APK installation, real USB/PIN operation or release was performed.

Private final log: `.local/android-token-settings-final.log`. Captures establish presentation and Compose semantics. Native TalkBack announcements, physical keyboard interaction, real device transport and protected credential storage remain separate acceptance work.

Changed source includes `UsbTokensScreen.kt`, `SettingsScreen.kt`, the shared `ChoiceRow` optional caption style/order parameters in `SigningMethodPicker.kt`, and the native support description in `ui/features/AppSettings.kt`. Existing callers retain their default caption behavior.

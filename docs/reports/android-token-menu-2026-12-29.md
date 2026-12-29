# Android token options and layout follow-up

Implemented on `feature/usb-token-integration`, following checkpoint `54106f73`. These changes are not published.

The token's horizontal **…** button now sits on its upper right corner. Its circular visual is 32 dp inside a 48 dp touch target. The title and artwork reserve space for the target, with a measured gap between the product name and artwork. The existing token menu retains details, reread and PIN-change guidance. The duplicate below-token control is removed. eID options and its supported local PIN-change action remain available.

**Change PIN — Not implemented** is a disabled menu entry for USB tokens. It has no operation callback and never invokes a PIN change, reset, unlock or initialization. EN/RO/RU translations use `token_pin_change_not_implemented` from the shared catalog. The browser's reader wallet also places its token menu on the face, with the same no-write entry. Selection, insertion generation, certificate and busy state close or disable the relevant menus.

Expiry remains consistent with the ID card's `dd MM yyyy` format. Status and expiry retain separate groups. Long holder and organization names stay separate from issuer information.

## Current visual review

All images below were captured from the current code in this follow-up and inspected. They are fictional Robolectric native-graphics fixtures, not photographs or hardware acceptance. Menu captures show the exact popup window separately from its underlying screen.

| Step | State | Result |
|---|---|---|
| 1 | SafeNet on the Sign screen | Healthy. Options are on the selected token face, clear of the artwork. No duplicate menu below it. |
| 2 | SafeNet options opened | Healthy. Details, reread and PIN guidance remain available. PIN change is visibly disabled and marked not implemented. |
| 3 | ePass2003 on a 320 dp Russian phone with 1.5× text | Healthy for the token and its menu. The 48 dp target remains inside the face. The separate bottom navigation's truncated labels at this large font setting remain outside this change. |
| 4 | Long holder, organization and issuer on a narrow Russian face | Healthy. Product and artwork do not overlap, holder wraps, status and full expiry remain separate. |
| 5 | Tablet component | Healthy. Full expiry, aligned status and on-face menu remain readable. |

[<img src="token-menu-android-2026-12-29/token-face-safenet.png" width="300" alt="Current synthetic SafeNet token on Android Sign with upper right options button">](token-menu-android-2026-12-29/token-face-safenet.png)
[<img src="token-menu-android-2026-12-29/token-menu-safenet.png" width="300" alt="Current SafeNet popup including disabled Change PIN — Not implemented">](token-menu-android-2026-12-29/token-menu-safenet.png)

[<img src="token-menu-android-2026-12-29/token-face-epass2003.png" width="280" alt="Current ePass2003 token and options target in the narrow Russian Sign fixture">](token-menu-android-2026-12-29/token-face-epass2003.png)
[<img src="token-menu-android-2026-12-29/token-menu-epass2003.png" width="280" alt="Current Russian ePass2003 menu at large text size with disabled PIN change">](token-menu-android-2026-12-29/token-menu-epass2003.png)

[<img src="token-menu-android-2026-12-29/ru-320.png" width="280" alt="Current narrow Russian token component with long public fixture names and consistent expiry">](token-menu-android-2026-12-29/ru-320.png)
[<img src="token-menu-android-2026-12-29/tablet.png" width="500" alt="Current tablet token component with the same status, date and options layout">](token-menu-android-2026-12-29/tablet.png)

## Verification

The final focused local run passed **15 tests, zero failures, zero skips**.

- `ComponentsUiTest` passed 6, including existing wallet selection behavior.
- `TokenStatusLayoutUiTest` passed 4, including phone, 320 dp Russian, tablet, long device name and certificate count. New assertions check product text overflow, product/art separation, artwork/menu separation and options bounds.
- `TokenPinChangeHelpUiTest` passed 5. New assertions check that the menu is on the face, its target is at least 48 dp, PIN change is disabled, and no fake signing-service PIN-change calls occur. Existing role-specific guidance, eID options and saved-PIN navigation remain covered.

The command used `:app:testDebugUnitTest`, only these three classes, two workers and a 2 GB Gradle heap. No CI run, APK installation, hardware operation or release was performed. The private log is `.local/android-token-menu-final.log`.

Compose semantics verify labels, clickability, disabled state and bounds. Native TalkBack focus/announcements, physical keyboard navigation and real Android device interaction have not been measured. Screenshots establish presentation only and do not prove signing or protected PIN storage.

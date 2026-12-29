# Windows token face options and date consistency

Current integration branch, 2026-12-29. No USB device, credential, PIN change or reset was used for this work.

Implemented

- The selected USB token has its own ellipsis button in the wallet. The button is a sibling of the face button, with its own keyboard focus, localized accessible name and automation ID. The footer reserves room for it. An unselected token has no active menu, and a token awaiting certificate selection has a disabled menu button.
- The Sign page uses the existing certificate-specific menu on the face and hides the duplicate below it. The eID options remain below the eID face. Card and tray surfaces use a shared, read-only token menu. Actions recheck the reader, selected certificate, PIN role and busy state before proceeding.
- A disabled **Change PIN — Not implemented** entry appears for USB tokens. It has no device or provider callback. Existing eID PIN-change eligibility is unchanged. Issuer help and saved-PIN settings remain available separately.
- USB expiry uses the same `dd MM yyyy` formatter as the ID-card face. The modern Card details panel and legacy certificate details/approval panel now use that format too.
- The modern token face renders a company on its own line instead of appending it to the holder's two-line field. Its details group is bounded above the footer. Long holder, issuer and expiry values have tooltips. The legacy face already separated the company.
- Debug-only fictional token scenarios allow the current wallet to be inspected without a physical reader or PIN vault.

Checks completed

- Portable Windows token-presentation tests passed 11/11, including shared expiry formatting and separate long holder/company fields.
- Legacy WPF net461 app compiled for x86 and x64 on the Mac with cached reference assemblies, zero warnings and errors.
- Native WPF fixture execution passed all 24 combinations with exit zero, including independent keyboard focus and stale-selection denial.
- A focused native WPF fixture mode, `--app-ui-token-menu`, was added. It exercises the actual Sign page, all four token families, three languages and two widths. It checks on-face placement, independent focus, disabled PIN-change stub, duplicate suppression and rejection of a removed selection. Any device, network or protected-store access fails the fixture.
- Three resource files contain the localized disabled stub. Whitespace checks pass.

Native acceptance

The existing Windows 11 ARM64 guest was started without USB at 4 GB RAM and two virtual CPUs. A new `C:\ESBTokenMenuValidation\source` contains the current Windows/spec source. The earlier validation checkout remains untouched. The guest's approved localhost TLS bundle was retained privately. The native legacy fixture build and the initial WinUI ARM64 Debug build passed. Guest SSH was intermittently slow during the build. QMP answered `running`; a one-second process sample did not establish the cause. No VM disk reset or power kill was performed. The final navigation/Debug-fixture and stale-menu-dismissal followups also passed native WinUI ARM64 Debug compilation. The focused WinUI menu fixture passed all six combinations, two token profiles across EN/RO/RU, with exit zero. The strengthened current WPF fixture passed all 24 combinations, including dismissal of an already open menu when the card is removed.

The native WPF menu fixture passed all 24 combinations. The inspected English ePass2003 and Russian IDPrime narrow renders show the full date, separate footer and on-face menu with no visible overlap. These RenderTargetBitmap captures show the face after the popup closes. The separate ContextMenu is covered by native interaction checks, not those images. Six current WinUI menu screenshots and their proof JSON were captured privately under `.local/windows-token-menu-qa/modern-before/`. The English long-company capture was inspected. It confirms the on-face menu and disabled localized stub, and also shows the crowded body layout described below. The existing report must not be read as Windows 7 hardware acceptance. No CI or release was started.


Fictional native WPF face renders

These images show the wallet and independent ellipsis button. The separate ContextMenu popup is not included in a Window RenderTargetBitmap. Native menu opening, disabled-stub state and selection checks are exercised by the fixture.

[<img src="token-face-options-windows/before/legacy-token-menu-en_epass2003_narrow.png" width="300" alt="Fictional ePass2003 face in narrow English WPF layout with separate date and on-face options">](token-face-options-windows/before/legacy-token-menu-en_epass2003_narrow.png)
[<img src="token-face-options-windows/before/legacy-token-menu-ru_idprime_narrow.png" width="300" alt="Fictional SafeNet face in narrow Russian WPF layout with full date and on-face options">](token-face-options-windows/before/legacy-token-menu-ru_idprime_narrow.png)

Accessibility limits

The fixture checks a localized menu-button accessible name, independent keyboard focus, visible bounds and the disabled state of the PIN-change entry. These checks do not establish Narrator speech, every high-contrast theme or full accessibility conformance.


Deferred at the owner's wrap-up request

- Windows token-face spacing remains pending. The current face still uses a constrained body Viewbox and a two-line footer. The crowded long-holder/company arrangement has been identified but was not changed. The two WPF captures in `token-face-options-windows/before/` and the six private WinUI captures are before references for that next change.
- Illustrated connected-device/saved-PIN rows, primary-color USB-settings descriptions and any associated device-options grouping remain pending on Windows. No late row or spacing implementation was applied. The original main USB-settings entry icon and standard chevron remain unchanged.
- The Windows VM shut down cleanly after the successful checks. The QEMU process is no longer running. No power kill or disk reset occurred. Two completed, manually triggered QA scheduled tasks still need removal after a future boot. Their names and the failed cleanup attempt are recorded only in the private validation workspace. They have no automatic trigger.

No CI, release, real token command or PIN operation was started for this follow-up.

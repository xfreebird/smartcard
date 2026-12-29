# Post-fix Android visual verification

The carousel correction passes the exercised native flow: SafeNet → disconnected saved eID → SafeNet, on both the phone in dark appearance and the tablet layout in light appearance. The document stays queued; the saved card keeps insertion guidance and disables Continue, while returning to the token enables Continue. The existing eID PIN-change action now appears inside the selected card's options menu.

All nine screenshots below were captured from the supplied Debug integration APKs on 2026-12-29 and inspected. [Metadata](capture-metadata.json) records the exact APK hashes, dimensions and actions. This is fictional-data UI evidence, not physical signing or PIN-storage acceptance.

| Step | Action and observed result | Health | Capture |
| --- | --- | --- | --- |
| 1 | Open generated PDF review with SafeNet selected | Ready; token face and next action remain clear | [Phone](01-phone-safenet.png) |
| 2 | Native left swipe to disconnected ANA RUSU saved eID | **Passed:** pager/dots remain; Continue disabled | [Phone](02-phone-saved-after-swipe.png) |
| 3 | Native reverse swipe to SafeNet | **Passed:** token selected again; same PDF; Continue enabled | [Phone](03-phone-safenet-return.png) |
| 4 | Open connected eID Sign entry | **Passed:** standalone Change PIN removed; common method label fits | [Phone](04-phone-eid-entry.png) |
| 5 | Open that selected eID's Card options | **Passed:** Card details, Re-read the card and Change card PIN grouped together | [Phone](05-phone-eid-options.png) |
| 6 | Open SafeNet review in tablet/light layout | Fits; full reader/token method label visible | [Tablet](06-tablet-safenet.png) |
| 7 | Native left swipe to saved eID | **Passed:** pager and insertion guidance remain; Continue disabled | [Tablet](07-tablet-saved-after-swipe.png) |
| 8 | Native reverse swipe to SafeNet | **Passed:** same PDF remains; Continue enabled | [Tablet](08-tablet-safenet-return.png) |
| 9 | Open empty fictional SafeNet user-PIN request | **Passed for heading/role/layout; Save verification blocked by demo-vault isolation** | [Phone](09-phone-token-pin-demo.png) |

## Phone selection before and after

[<img src="../baseline/03-saved-eid-carousel-disappeared.png" width="300" alt="Before: selecting the saved eID removed the whole carousel">](../baseline/03-saved-eid-carousel-disappeared.png)
[<img src="02-phone-saved-after-swipe.png" width="300" alt="After: saved eID remains in the carousel beside SafeNet, with insertion guidance and disabled Continue">](02-phone-saved-after-swipe.png)

The saved eID now remains a visible page with the connected token beside it. The reverse native swipe returned to SafeNet and restored the enabled Continue state without replacing or dropping `contract.pdf`.

[<img src="03-phone-safenet-return.png" width="300" alt="Native reverse swipe returned to SafeNet with the queued document and enabled Continue">](03-phone-safenet-return.png)

## Selected-card actions before and after

[<img src="../baseline/01-reader-with-saved-eids.png" width="300" alt="Before: a large standalone Change card PIN action sat below the card pager">](../baseline/01-reader-with-saved-eids.png)
[<img src="04-phone-eid-entry.png" width="300" alt="After: a small Card options button replaces the standalone PIN-change action">](04-phone-eid-entry.png)
[<img src="05-phone-eid-options.png" width="300" alt="Opened eID options menu groups Card details, Re-read the card and Change card PIN">](05-phone-eid-options.png)

This follows the owner's placement rule. The menu was opened and inspected; Change PIN itself was not invoked. The common **Card reader or USB token** label fits on this phone entry screen.

## Tablet selection before and after

[<img src="../baseline/07-tablet-carousel-disappeared-light.png" width="720" alt="Before on tablet: the saved card selection collapsed to compact rows">](../baseline/07-tablet-carousel-disappeared-light.png)
[<img src="07-tablet-saved-after-swipe.png" width="720" alt="After on tablet: the saved card, neighboring token and pager remain available">](07-tablet-saved-after-swipe.png)

The tablet retains the same selection affordances as the phone. The reverse native swipe restored the token and enabled Continue; [the returned state](08-tablet-safenet-return.png) and [initial tablet state](06-tablet-safenet.png) preserve the queued PDF.

## Token PIN form

[<img src="09-phone-token-pin-demo.png" width="300" alt="Empty fictional token PIN sheet shows Token PIN heading and SafeNet user PIN role, with visible Cancel and Sign">](09-phone-token-pin-demo.png)

The heading is now **Token PIN**, while the field still explicitly identifies **SafeNet user PIN (4–16 digits)**. The empty field, numeric keyboard, Cancel and disabled Sign fit without cropping. The new fixture uses one generated PDF; the baseline PIN fixture used three fictional document names, so this comparison establishes the heading and role treatment rather than identical request-context spacing.

**Save PIN is not visually verified here.** The Debug demo deliberately disables vault access, so its token request cannot display or prove the real-mode saving/reuse behavior. That isolation was preserved. No PIN value was entered, stored or sent, and no biometric prompt was exercised. Real-mode synthetic automated tests are separate evidence; they do not turn this screenshot into native vault acceptance.

## Limits and cleanup

The accepted captures establish visible UI and native swipe outcomes. The saved hierarchy confirms the pager/selection targets remain and records Continue's enabled state, but no TalkBack announcements, keyboard focus continuity or contrast measurements were performed. There is no post-fix ePass-specific native capture in this run, and no physical token/card signing, PIN persistence, biometric reuse or insertion-launch acceptance.

The subsequent stable **USB tokens** Settings control, its default-on behavior and preservation of an explicitly saved off preference are outside this captured acceptance. Optional experimental/provider controls were not visually checked here.

The dedicated AVD required recovery during capture. Blank frames and failed/null-root hierarchy reads were rejected; accepted screenshots were saved and inspected after the accelerated renderer recovered. Only this audit's emulator was stopped afterward. Its QEMU process was gone and `adb devices` was empty, releasing the machine for the separate Windows acceptance work.

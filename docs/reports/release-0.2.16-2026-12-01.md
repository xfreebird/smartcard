# eSemnBun 0.2.16 delivery (macOS only)

On 1 December 2026 the owner reported that the two startup switches on the Mac app's first-launch screen were not aligned, asked for the same check on Windows and Linux, and then asked to release only the affected app, without UI tests. The work ran from the MacBook Air.

Application source is `2bb931f73c8f58104c6f0fe06e0561da256137e2`, tagged `v0.2.16`. Apple build is **219**. The fix is `bf592d83` (`apple/Apps/macOS/OnboardingView.swift`); `2bb931f7` sets the Apple marketing version and the macOS release notes. Windows, Linux, Android and iOS were not rebuilt and stay on 0.2.15.

## The defect and the check on other platforms

The welcome sheet's own "Start at sign-in" toggle stretched its label to the full width. The shared `ReaderActivationToggle` did not, and outside a `Form` nothing pushed its switch to the trailing edge: it sat mid-row in English and about 7 pt short of the edge in Romanian, where the title was also truncated. The sheet now applies one toggle style to every toggle it hosts (wrapping full-width label, native switch on the trailing edge). Settings is unchanged.

| Platform | Result | How it was checked |
| --- | --- | --- |
| macOS | Reproduced, fixed | Debug demo capture (`MSIGN_CAPTURE_SHEET=onboarding`) before and after, Romanian and English, light and dark |
| Windows | Not affected | Debug ARM64 build of this tree in the Windows 11 VM, isolated `MSIGN_QA_ONBOARDING` preview, Romanian and English. Both rows come from one `OptionCard` grid; the switch tracks start and end at the same x in both rows on each capture |
| Linux | Not affected | Debug build of this tree in the Fedora 44 VM, real first launch with a new profile on a private D-Bus session, Romanian and English. Both rows are `AdwSwitchRow`s in one boxed list |

No switch was clicked on any platform: on macOS and Windows that would register real login items.

## Delivery state

| Destination | Result observed on 1 December 2026 |
| --- | --- |
| GitHub/direct downloads | [0.2.16 published](https://github.com/xfreebird/smartcard/releases/tag/v0.2.16) with the notarized macOS DMG and the macOS CLI tarball. Both match `SHA256SUMS.txt` and GitHub's asset digests. |
| Mac App Store | 0.2.16 build 219 **WAITING_FOR_REVIEW** (submission `3c1b7311-4445-4f22-8b25-9767b28a72fe`), automatic release after approval. What's New set for en-GB, en-US, ro and ru. Before the upload, 0.2.15 (218) was `READY_FOR_DISTRIBUTION` with no open submission. |
| Website | Downloads (EN/RO/RU) offer the macOS 0.2.16 DMG and keep the 0.2.15 Windows, Linux and Android files. `/updates/macos.json` advertises 0.2.16; `/updates/windows.json` and `/updates/linux.json` stay on 0.2.15. The DMG served by the website has the release's SHA-256. |
| CLI package feeds | Unchanged. `cli-packages.yml` found the latest release incomplete and built nothing; the website keeps the 0.2.15 APT/RPM repositories (checked online) and package definitions, so the Homebrew formula stays on 0.2.15. The CLI source did not change. |
| iOS, Google Play, Huawei, Microsoft Store | Not touched. |

## Build and publishing evidence

- CI [46733930324](https://github.com/xfreebird/smartcard/actions/runs/46733930324) on `2bb931f7`: the macOS job (every app variant, policy and integration tests) passed before the release was dispatched. Apple UI journeys stayed paused (`APPLE_UI_TESTS` unset) and no UI suite was run locally. The catalog change routed the push to every native job, including the Android, Linux and Windows mock UI suites; the release did not wait for them. The whole run, `CI result` included, passed afterwards.
- Apple TestFlight [46734014866](https://github.com/xfreebird/smartcard/actions/runs/46734014866) (`platform=macos`, build 219): uploaded, then processed **VALID**.
- Release [46735341082](https://github.com/xfreebird/smartcard/actions/runs/46735341082) (`only=macos`, build 219): tag reserved on `2bb931f7`, macOS job and GitHub Release succeeded, every other platform skipped.
- Apple App Review: `status` [46733305545](https://github.com/xfreebird/smartcard/actions/runs/46733305545) (0.2.15 baseline), `status` [46737150244](https://github.com/xfreebird/smartcard/actions/runs/46737150244) (219 `VALID`, no version yet), `submit` [46737280790](https://github.com/xfreebird/smartcard/actions/runs/46737280790) (`submitted`).
- CLI packages [46736942123](https://github.com/xfreebird/smartcard/actions/runs/46736942123) and Website [46737005872](https://github.com/xfreebird/smartcard/actions/runs/46737005872) followed the release on their own.

| Artifact | SHA-256 |
| --- | --- |
| macOS DMG | `308ad74edccdc46d60312e185e83e60a3bcbde6b97e07f126f5b42bf39208a27` |
| macOS CLI tarball | `ee11b4365ac1f09aa519779ab04cf435c3b46769dc3cf12797e68a44b7e51763` |

The downloaded DMG was checked on the Air: `shasum -c SHA256SUMS.txt` passes; the app is 0.2.16 (219), universal, hardened runtime, `codesign --verify --deep --strict` valid, `spctl` reports "Notarized Developer ID", and `stapler validate` accepts the DMG. The binary contains the new toggle style's symbol.

## A release with one platform

This is the first version published for a single platform. Before dispatching, a simulated macOS-only `v0.2.16` release was run through `generate-downloads.py` and `generate-update-manifests.py`: only macOS moved, the other downloads kept their 0.2.15 entries, and `fetch-site-repositories.py` falls back to the last complete package release. The live result matched.

Only the Apple `MARKETING_VERSION` is 0.2.16. `windows/Directory.Build.props`, the Android `versionName` and the Linux metainfo keep 0.2.15, so the handbook's "identical on every platform" rule is suspended until the next full release sets all four. The Xcode project shares the version across targets, so an iOS build from `main` would also be 0.2.16; none was uploaded.

## Follow-ups

- Mac App Store review is asynchronous; submission does not establish approval. Read it with `apple-app-review.yml` `operation=status`.
- The weekly `cli-packages.yml` run reports "waiting" while the latest release is macOS-only. That is expected and changes no feed.
- The Linux `MSIGN_QA_ONBOARDING` preview cannot show the first-run dialog, because the demo settings store marks onboarding as completed (`MemorySettingsStore`). Not changed here.

No credentials, tokens or private keys were printed or committed.

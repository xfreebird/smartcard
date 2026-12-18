# eSemnBun 0.2.19 delivery

The owner asked to merge PR #26 and to publish 0.2.19 to every store, replacing the Huawei build under review. Version 0.2.19 makes the built-in browsers find the card on networks whose router blocks the bridge's name (DNS Rebind Protection), tells the user what to change for other browsers, lets Cloudflare's check finish in the built-in browsers and fixes the Windows bookmark layout in a wide window.

The release source is `87b32333` on `main`, tagged `v0.2.19`. The Apple and Windows build number is 222. The Android version code is 1793624708. CI ([50160886164](https://github.com/xfreebird/smartcard/actions/runs/50160886164)), SonarQube coverage and code scanning passed on that commit before the runs below were dispatched.

## Runs

| Lane | Run | Result |
| --- | --- | --- |
| Release, `only=desktop`, `build_number=222`, `submit_windows_store=true` | [50167394059](https://github.com/xfreebird/smartcard/actions/runs/50167394059) | macOS, Linux, Flatpak and Windows built; MSIX submitted to the Microsoft Store; GitHub Release created |
| Apple TestFlight, `platform=both`, build 222 | [50167398665](https://github.com/xfreebird/smartcard/actions/runs/50167398665) | iOS and macOS uploaded |
| Android build | [50167403551](https://github.com/xfreebird/smartcard/actions/runs/50167403551) | APK, AAB and the AppGallery edition APK, version code 1793624708 |
| Google Play, `operation=production`, `expected_version=0.2.19` | [50168732302](https://github.com/xfreebird/smartcard/actions/runs/50168732302) | `submitted` |
| CLI package repositories, after the Release | [50169290764](https://github.com/xfreebird/smartcard/actions/runs/50169290764) | Built from the files as the Release run left them |
| CLI package repositories, after the Certum signing | [50170153688](https://github.com/xfreebird/smartcard/actions/runs/50170153688) | Chocolatey package, Scoop definition and repository archive rebuilt around the signed executable; checksums refreshed |
| Apple App Review, `operation=submit` | [50170350931](https://github.com/xfreebird/smartcard/actions/runs/50170350931) | iOS and macOS `WAITING_FOR_REVIEW` |
| Website | [50170426095](https://github.com/xfreebird/smartcard/actions/runs/50170426095) | Downloads, update feeds and package mirrors deployed with the signed files and the APK; two earlier runs were superseded |
| Homebrew and Scoop updater (`xfreebird/homebrew-utils`) | [50171104708](https://github.com/xfreebird/homebrew-utils/actions/runs/50171104708) | Formula and bucket at 0.2.19; its install tests on macOS, Windows and Fedora passed |

## Verified

- [The release](https://github.com/xfreebird/smartcard/releases/tag/v0.2.19) was published on 17 December 2026. Its 11 files matched `SHA256SUMS.txt` after download. The list was regenerated over 15 files after the APK was attached and the Windows files were replaced with the Certum-signed copies, and all 15 match after the package run.
- macOS: the DMG is stapled and Gatekeeper accepts it and the app as Notarized Developer ID; the app reports 0.2.19 (222). `esemnbun` and `esemnbun-mcp` from the CLI archive are Notarized Developer ID, team H86U5Z8HYB. DMG SHA-256 `16512783aa4edecc91f97b068c4fd473d825a3b00ffc20903f87d1244fd9b094`.
- Android: both packages are `md.esemnbun.app`, version 0.2.19, code 1793624708, signed with the upload certificate `0bd6c7ce…24cf`. `scripts/android_edition.py` confirms the standard edition for Google Play and the download, and the edition without the in-app browser for Huawei. APK SHA-256 `69e6fb693a4c5f02818ef997ced5a84a95d5939a5faa093e292b9920b74e1e9a`, AAB `edc0d8b8c9a8f817c9d4c7b2b789418d2bc924a74e4ba80c4e7bd5e0afb520bc` (the hash Google returned), AppGallery APK `8ca8483150c4eac175790ec6f845c6147143d8e847e7d7a3a486507b7058cf56`.
- Feeds on esemnbun.md: the three update feeds and the downloads page show 0.2.19; the APT index lists `esemnbun-cli 0.2.19-1` with the release's SHA-256; the mirrored Windows CLI ZIP and Chocolatey package are byte-identical to the release. The Scoop bucket carries the signed ZIP's hash.

## Certum signing of the Windows files

The Release run's MSI carried the project's self-signed certificate and `esemnbun.exe` in the CLI ZIP was unsigned. The owner connected SimplySign Desktop on the MacBook Air, and copies of the exact published files were signed there with Jsign and an RFC 3161 timestamp from Certum. The cloud certificate matched the recorded publisher before signing: `Open Source Developer Nicolae Ghimbovschi`, SHA-256 `8D08A4CC3503AF961C09A7FCB642C50D4582E6323E026583E0016151737D6CBD`. No private key was exported.

| File | Before | After signing |
| --- | --- | --- |
| `eSemnBun-0.2.19-x64.msi` | `35191ed1a1357978ccd852f020a8b3f89d9490f90365eeb168e941e50f89bfb8` | `8e3e33a742eec69f9e9221b9fc761985a68acdc5a16428846fa0ed37e878e566` |
| `esemnbun-cli-0.2.19-windows-x64.zip` | `3b8f1a2688acd02f5bf8b8b641088f59a202320245c545df9212e419363ceedc` | `62a701615a715bb257cfdc0e81781a9d2eddc0d3c08326eeec587fdabf3c4a88` |
| `esemnbun.exe` inside it (CLI and MCP modes) | `4920df7027c43f97222d61f5031e2333d17dce0301d1ace23c4b5d7a2506359a` | `656cbc57100bff897b3c993d1f89bc79f0c93de92b918286da7d46bb7d987caf` |

- On the Mac, `osslsigncode verify` with Homebrew's CA bundle succeeded for both files: signature, timestamp, chain and CRL, one signature each. The MSI's self-signed signature was replaced, not kept beside the new one. The MSI signature covers the installer; files inside it are as built.
- On Windows 11 (the ARM64 test VM), `Get-AuthenticodeSignature` reports `Valid` for both, signer thumbprint `A888E140E811BE3E3B4007129FE38CF69F858454`, timestamp by Certum Timestamp 2026. The transferred files had the hashes above, and the signed `esemnbun.exe` starts there. The signed MSI was not installed.
- The ZIP was rebuilt with only `esemnbun.exe` replaced: same two entries, order, times and attributes; `LICENSE` is byte-identical.
- The signed executable is the one inside the release ZIP, the Chocolatey package (`tools/esemnbun.exe`, package `91485ab96ef3a035f7cc0b27bcafc2d22ae87c2ed4bb79253ab6805ef3d7f081`) and the repository archive's ZIP.

## Store state

Read back on 17 December 2026 around 22:15 UTC.

| Store | State read back |
| --- | --- |
| App Store (iOS) | 0.2.19 (222) `WAITING_FOR_REVIEW`, submission `5c396a90-ff13-49c1-9ed0-6343f1665f38`, released after approval. What's New set for en-US, ro, ru. 0.2.18 was live with no open submission before |
| Mac App Store | 0.2.19 (222) `WAITING_FOR_REVIEW`, submission `4472af20-3263-4dd9-9067-4cc31cad0962`, released after approval. What's New set for en-GB, en-US, ro, ru. 0.2.18 was live with no open submission before |
| Google Play | Production holds 0.2.19 (1793624708), release status `completed`, notes in en-US, ro-RO and ru-RU. In Google's review (Console, submission 25); 0.2.18 stays published until it passes |
| Microsoft Store | Pending submission `1152921505702752009` with `eSemnBun-0.2.19-x64.msix`, version 1.2.222.0, status `PreProcessing`, published immediately after certification. 0.2.18 stays published until then |
| Huawei AppGallery | In review: state 5 for 1793624708 (0.2.19, AppGallery edition), with 0.2.15 (1793624705) still on the shelf. It replaced the 0.2.18 build, whose review was cancelled at the owner's request |

Read again on 18 December 2026 around 06:15 UTC (Apple status run [50238004567](https://github.com/xfreebird/smartcard/actions/runs/50238004567)):

- App Store (iOS): 0.2.19 (222) `READY_FOR_DISTRIBUTION`: approved and released.
- Mac App Store: still `WAITING_FOR_REVIEW`.
- Google Play: the public listing shows 0.2.19.
- Microsoft Store: submission `1152921505702752009` is `Published`.
- Huawei AppGallery: still in review (state 5); 0.2.15 on the shelf.

Read again on 18 December 2026 around 22:07 UTC, after the owner reported the release (Apple status run [50398405716](https://github.com/xfreebird/smartcard/actions/runs/50398405716)):

- Mac App Store: 0.2.19 (222) `READY_FOR_DISTRIBUTION`: approved and released. No open submission.

### Huawei: replacing the build under review

- Huawei does not take a new build while one is in review, and its Publishing API has no call that cancels a review: the API reference lists none, and Huawei's guide describes cancelling only as the "Cancel review" button of a version in AppGallery Connect. In November the 0.2.0 review was cancelled there too.
- The owner asked for the replacement; around 22:20 UTC the API reported state 11 (release canceled) for 0.2.18. The 0.2.19 AppGallery edition APK (hash above, no in-app browser) was then attached as a draft with `scripts/appgallery.py --draft`, the what's-new text was set from `distribution/huawei/listings/` for en-US, ro and ru and read back (description, name and summary unchanged), and the draft was submitted with the same script: the state moved from 7 to 5.

## Open

- Review outcome: Huawei AppGallery, in review when last read on 18 December. Apple (iOS and macOS), Microsoft and Google Play have released 0.2.19.
- Huawei's note on 0.2.17 asked for the privacy tag configuration, which is filled in AppGallery Connect and is not visible through the publishing API. If it is still missing, this review can end the same way.
- Google Play: the Console's Submission activity lists submission 25 (Production) as sent on 17 December at 22:05 UTC, the time of the publishing run, with status In review, and Publishing overview lists production 0.2.19 (1793624708) under "Changes in review" with nothing waiting to be sent. The Console home page showed "Changes not yet sent for review" for the app at the same time; that label was not backed by either page.
- A whole sign-in with a card through MPass in the Android browser was not run (AND-18); the phone signer's acceptance on devices (PS-07) is open as before.

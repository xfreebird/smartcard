# eSemnBun 0.2.18 delivery

The owner asked for a new version on every channel through to production, released from `main` once its checks were green. Version 0.2.18 adds signing on a computer with the card at a paired phone, the experimental USB token switch (off by default) and the AppGallery edition of the Android app.

The release source is `370c2d85e` on `main`, tagged `v0.2.18`. The Apple and Windows build number is 221. The Android version code is 1793624707. CI, SonarQube coverage and code scanning passed on that commit before the runs below were dispatched, except that code scanning for the last commit (a date in the Linux metadata) finished, green, while the builds ran.

## Runs

| Lane | Run | Result |
| --- | --- | --- |
| Release, `only=desktop`, `build_number=221`, `submit_windows_store=true` | [49957252862](https://github.com/xfreebird/smartcard/actions/runs/49957252862) | macOS, Linux, Flatpak and Windows built; MSIX submitted to the Microsoft Store; GitHub Release created |
| Apple TestFlight, `platform=both`, build 221 | [49957256740](https://github.com/xfreebird/smartcard/actions/runs/49957256740) | iOS and macOS uploaded |
| Android build | [49957260817](https://github.com/xfreebird/smartcard/actions/runs/49957260817) | APK, AAB and the AppGallery edition APK, version code 1793624707 |
| CLI package repositories | [49958843385](https://github.com/xfreebird/smartcard/actions/runs/49958843385) | APT and RPM repositories, Scoop and Homebrew definitions, Chocolatey package |
| Website | [49959855625](https://github.com/xfreebird/smartcard/actions/runs/49959855625) | Downloads, update feeds and package mirrors deployed after the APK was attached |
| Google Play, `operation=production`, `expected_version=0.2.18` | [49959956488](https://github.com/xfreebird/smartcard/actions/runs/49959956488) | `submitted` |
| Huawei AppGallery draft | [49959961573](https://github.com/xfreebird/smartcard/actions/runs/49959961573) | Draft attached, not submitted |
| Apple App Review, `operation=submit` | [49960004867](https://github.com/xfreebird/smartcard/actions/runs/49960004867) | iOS and macOS `WAITING_FOR_REVIEW` |
| Homebrew and Scoop updater (`xfreebird/homebrew-utils`) | [49960414368](https://github.com/xfreebird/homebrew-utils/actions/runs/49960414368) | Formula and bucket at 0.2.18; its install tests on macOS, Windows and Fedora passed |
| CLI package repositories, after the Certum signing | [49980898788](https://github.com/xfreebird/smartcard/actions/runs/49980898788) | Chocolatey package, Scoop definition and repository archive rebuilt around the signed executable; checksums refreshed |
| Website, after those package feeds | [49981176678](https://github.com/xfreebird/smartcard/actions/runs/49981176678) | Package mirrors and download metadata redeployed with the signed files |
| Homebrew and Scoop updater, after the signing | [49981724887](https://github.com/xfreebird/homebrew-utils/actions/runs/49981724887) | Scoop bucket carries the signed ZIP's hash `a889ab4c…c72f`; its install tests on macOS, Windows and Fedora passed |
| Apple App Review, `operation=status`, second read | [49982186470](https://github.com/xfreebird/smartcard/actions/runs/49982186470) | iOS and macOS still `WAITING_FOR_REVIEW` |

## Verified

- [The release](https://github.com/xfreebird/smartcard/releases/tag/v0.2.18) was published on 17 December 2026. All files matched `SHA256SUMS.txt` after download; the list was regenerated over 15 files when the APK was attached, and again after the Windows files were replaced with the Certum-signed copies (below).
- macOS: the DMG is stapled and Gatekeeper accepts it and the app as Notarized Developer ID; the app reports 0.2.18 (221). `esemnbun` and `esemnbun-mcp` from the CLI archive are Notarized Developer ID, team H86U5Z8HYB. DMG SHA-256 `7c4ec56955dfa5022380fdb84c2704878d86e44dadcbc15c0f13536eef088b97`.
- Android: both packages are `md.esemnbun.app`, version 0.2.18, code 1793624707, signed with the same upload certificate as the 0.2.17 APK. `scripts/android_edition.py` confirms the standard edition for Google Play and the download, and the edition without the in-app browser for Huawei. APK SHA-256 `ae18d4fa98169b8c76b27bc41448471491b20d24be23f2fc050045aa1890cf29`, AAB `6dfe179505928b9d1462c9072bfcc627f9707f65ac988cec723264a473035eb1` (the hash Google returned), AppGallery APK `feecb6b967fcc5c7737b917327b2a6e49090cd69ab6ace78396756b5bf50b494`.
- Feeds on esemnbun.md: the three update feeds and the downloads page show 0.2.18; the APT index lists `esemnbun-cli 0.2.18-1` with the release's SHA-256; the RPM is served; the mirrored Linux and macOS CLI archives are byte-identical to the release.

## Certum signing of the Windows files

The Release run's MSI carried the project's self-signed certificate and `esemnbun.exe` in the CLI ZIP was unsigned. On 17 December 2026 the owner connected SimplySign Desktop on the MacBook Air, and copies of the exact published files were signed there with Jsign and an RFC 3161 timestamp from Certum. The cloud certificate matched the recorded publisher before signing: `Open Source Developer Nicolae Ghimbovschi`, SHA-256 `8D08A4CC3503AF961C09A7FCB642C50D4582E6323E026583E0016151737D6CBD`. No private key was exported.

| File | Before | After signing |
| --- | --- | --- |
| `eSemnBun-0.2.18-x64.msi` | `faeccdb4c5e06fab4addf8dabb19122e2ae8d42e36592b55970d472b198681d3` | `141f9b65479f1c45e989cc994d144f49a295d43fe9bdd91f28ab2c10e222584b` |
| `esemnbun-cli-0.2.18-windows-x64.zip` | `8b14a7b686f79745bdfd15e76e0234bbc56ac19486cef9809b3d90131d4a835d` | `a889ab4c0a9117a8edf1e997ebc0628ae63a5e2c5eeb4a30863a7b497cfdc72f` |
| `esemnbun.exe` inside it (CLI and MCP modes) | `72505c44d95f8d78d1a8df951857704a1366853740fe5e8f50812f6314b6b169` | `4cc44095c2d61a6e1b0e2881bd5dc34c4d9eb2dcc9d81baa157cffe615522dd7` |

- On the Mac, `osslsigncode verify` with Homebrew's CA bundle succeeded for both files: digest, signature, timestamp, chain and CRL, one signature each. The MSI's self-signed signature was replaced, not kept beside the new one. The MSI signature covers the installer; files inside it are as built.
- On Windows 11 (the ARM64 test VM), `Get-AuthenticodeSignature` reports `Valid` for both, signer thumbprint `A888E140E811BE3E3B4007129FE38CF69F858454`, timestamp by Certum Timestamp 2026; `signtool verify /pa /all /v /tw` reports 1 verified signature, 0 warnings and 0 errors for each. The transferred files had the hashes above, and the signed `esemnbun.exe` starts there. The signed MSI was not installed.
- The ZIP was rebuilt with only `esemnbun.exe` replaced: same two entries, order, times and attributes; `LICENSE` is byte-identical.
- Both files were uploaded over the release's copies and the checksum list regenerated. After the package run, all 15 downloaded release files match `SHA256SUMS.txt`; the signed executable is the one inside the release ZIP, the Chocolatey package (`tools/esemnbun.exe`) and the repository archive's ZIP, and the Scoop definition carries the signed ZIP's hash.
- After the website run, `https://esemnbun.md/packages/downloads/v0.2.18/` serves the signed CLI ZIP and the rebuilt Chocolatey package, byte-identical to the release (`esemnbun-cli.0.2.18.nupkg` is `47fdd50c52d044047324634fcb53418be2a05b3d5c354953edce6257018766b0`). The downloads page links the MSI at the release, and that link serves the signed MSI. The Windows update feed still answers 0.2.18.

## Store state

Read back on 17 December 2026 around 05:20 UTC, after the owner asked for the Huawei submission and a status of every store.

| Store | State read back |
| --- | --- |
| App Store (iOS) | 0.2.18 (221) `WAITING_FOR_REVIEW`, submission `8c295669-0f43-4a62-bd8f-8c3b4e25b173`, released after approval. What's New set for en-US, ro, ru. 0.2.17 was live with no open submission before |
| Mac App Store | 0.2.18 (221) `WAITING_FOR_REVIEW`, submission `adff8077-0ae9-4402-a612-9d6933310197`, released after approval. What's New set for en-GB, en-US, ro, ru |
| Google Play | Production holds 0.2.18 (1793624707), release status `completed`, notes in en-US, ro-RO and ru-RU. Read through a temporary edit that was deleted, not committed. Google's review and the availability to users are not visible through the API |
| Microsoft Store | Published: the last published submission (`1152921505702739657`) contains `eSemnBun-0.2.18-x64.msix`, version 1.2.221.0, and there is no pending submission |
| Huawei AppGallery | In review: state 5 for 1793624707 (0.2.18, AppGallery edition), with 0.2.15 (1793624705) still on the shelf |

### Huawei submission

- Before the upload the API reported state 8 for 1793624706 (0.2.17). The review note Huawei kept for it says the app was found to collect personal information without a privacy tag configuration, and asks to complete that configuration. The publishing API used here neither shows nor sets privacy tags, so whether they are complete now was not checked.
- The listing still described the in-app browser and carried older release notes. The description and the what's-new text were set from `distribution/huawei/listings/` for en-US, ro and ru and read back; the description changes only the sentence about the browser ("Compatible portals open in your browser"). Name, one-line summary, icon and screenshots are as they were.
- The attached draft (APK `feecb6b967fcc5c7737b917327b2a6e49090cd69ab6ace78396756b5bf50b494`, checked as the edition without the in-app browser) was submitted with `scripts/appgallery.py` and the owner's API credentials; the state moved from 7 to 5.

## Open

- Review outcomes: Apple (iOS and macOS), Huawei, and Google's own review of the production release.
- Huawei's last note asked for the privacy tag configuration, which is filled in AppGallery Connect. If it is still missing, this review can end the same way.
- The phone signer ships as built: acceptance on devices (PS-07) is open.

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

## Verified

- [The release](https://github.com/xfreebird/smartcard/releases/tag/v0.2.18) was published on 17 December 2026. All files matched `SHA256SUMS.txt` after download; the list was regenerated over 15 files when the APK was attached.
- macOS: the DMG is stapled and Gatekeeper accepts it and the app as Notarized Developer ID; the app reports 0.2.18 (221). `esemnbun` and `esemnbun-mcp` from the CLI archive are Notarized Developer ID, team H86U5Z8HYB. DMG SHA-256 `7c4ec56955dfa5022380fdb84c2704878d86e44dadcbc15c0f13536eef088b97`.
- Android: both packages are `md.esemnbun.app`, version 0.2.18, code 1793624707, signed with the same upload certificate as the 0.2.17 APK. `scripts/android_edition.py` confirms the standard edition for Google Play and the download, and the edition without the in-app browser for Huawei. APK SHA-256 `ae18d4fa98169b8c76b27bc41448471491b20d24be23f2fc050045aa1890cf29`, AAB `6dfe179505928b9d1462c9072bfcc627f9707f65ac988cec723264a473035eb1` (the hash Google returned), AppGallery APK `feecb6b967fcc5c7737b917327b2a6e49090cd69ab6ace78396756b5bf50b494`.
- Feeds on esemnbun.md: the three update feeds and the downloads page show 0.2.18; the APT index lists `esemnbun-cli 0.2.18-1` with the release's SHA-256; the RPM is served; the mirrored Linux and macOS CLI archives are byte-identical to the release.

## Store state

| Store | State read back |
| --- | --- |
| App Store (iOS) | 0.2.18 (221) `WAITING_FOR_REVIEW`, released after approval. What's New set for en-US, ro, ru. 0.2.17 was live with no open submission before |
| Mac App Store | 0.2.18 (221) `WAITING_FOR_REVIEW`, released after approval. What's New set for en-GB, en-US, ro, ru |
| Google Play | Production: 0.2.18 (1793624707) `submitted` by the publisher, which checks the bundle hash and reads the track back. Google's review is not visible through the API |
| Microsoft Store | The Release run's "Submit the MSIX" step succeeded. Certification state was not read |
| Huawei AppGallery | Draft 1793624707 (AppGallery edition) attached. Before the upload the API reported release state 8 for 1793624706 (0.2.17). Not submitted for review: that step needs the owner's API credentials |

## Open

- The Windows MSI and the CLI ZIP on the release still carry the project's self-signed certificate. The Certum signing step needs SimplySign Desktop connected on the publishing Mac. After it: replace both files and the checksums, run the package feeds again (Chocolatey, Scoop, repository archive), redeploy the website and rerun the tap updater. Hashes before signing: MSI `faeccdb4c5e06fab4addf8dabb19122e2ae8d42e36592b55970d472b198681d3`, CLI ZIP `8b14a7b686f79745bdfd15e76e0234bbc56ac19486cef9809b3d90131d4a835d`.
- Huawei: submit the draft for review.
- The phone signer ships as built: acceptance on devices (PS-07) is open.

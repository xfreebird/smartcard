# eSemnBun 0.2.20 delivery (Windows and Linux)

The owner asked for a new version for the platforms the latest fixes touch, published from `main`. Version 0.2.20 makes the Windows app receive the signature made with the phone (WIN-15), gives the GNOME app a built-in browser (LNX-17) and lets a sign-in with the phone as the card finish on Fedora (LNX-18). Nothing in the Apple or Android apps changed: they stay at 0.2.19.

The release source is `781dac1f` on `main` (the merge of PR #28), tagged `v0.2.20`. The Windows build number is 223. CI ([50418152501](https://github.com/xfreebird/smartcard/actions/runs/50418152501)), SonarQube coverage and code scanning passed on that commit. One Windows UI test ("Ctrl+L did not focus the navigation-bar address") failed in the first attempt on `main` and passed when re-run; the same tree had passed whole in the pull request's run ([50418126574](https://github.com/xfreebird/smartcard/actions/runs/50418126574)).

## Runs

Each Release run got `tag=v0.2.20`: the default tag is read from the Xcode project, which stays at 0.2.19. The runs were started one after another, because the workflow keeps one waiting run per branch.

| Lane | Run | Result |
| --- | --- | --- |
| Release, `only=linux` | [50422299745](https://github.com/xfreebird/smartcard/actions/runs/50422299745) | CLI archive, `.deb` and `.rpm` for the app and the CLI; tag and GitHub Release created |
| Release, `only=flatpak` | [50422336793](https://github.com/xfreebird/smartcard/actions/runs/50422336793) | Flatpak bundle added |
| Release, `only=windows`, `build_number=223`, `submit_windows_store=true` | [50423095743](https://github.com/xfreebird/smartcard/actions/runs/50423095743) | MSI, MSIX and CLI ZIP built; MSIX submitted to the Microsoft Store |
| CLI package repositories, after each Release run | [50422892629](https://github.com/xfreebird/smartcard/actions/runs/50422892629) and two more | Nothing rebuilt, as designed: the release has no macOS CLI archive |
| Website, after each Release run | [50424541922](https://github.com/xfreebird/smartcard/actions/runs/50424541922) (the last) | Linux downloads and update feed at 0.2.20; macOS, Android and Windows kept at 0.2.19 |

## Verified

- [The release](https://github.com/xfreebird/smartcard/releases/tag/v0.2.20) was published on 19 December 2026 at 01:06 UTC. Its Linux files matched `SHA256SUMS.txt` after download.
- The app's `.deb` is version 0.2.20-1 and depends on `libwebkitgtk-6.0-4`; it carries the metainfo and the bridge identity.
- Flatpak: CI does not build it and the released bundle is x86_64, so the manifest of the same source was built and run in the Fedora 44 aarch64 VM before the release. WebKitGTK came from the GNOME 51 runtime; msign.gov.md rendered in the app; on a network with DNS Rebind Protection an in-app page reached the bridge through the loopback tunnel; the bridge ports were free again after the app ended. Not checked: the released x86_64 bundle itself, and a signature from an in-app page.
- esemnbun.md after the last Website run: `/updates/linux.json` says 0.2.20, `/updates/windows.json` and `/updates/macos.json` say 0.2.19; the downloads page offers the six Linux files of 0.2.20 and the 0.2.19 DMG, APK and Certum-signed MSI. The package feeds (`/packages/version.json`) stay at 0.2.19.

| File | SHA-256 |
| --- | --- |
| `esemnbun_0.2.20-1_amd64.deb` | `3755945a240b0a03c0d74b1a9bcd62703dfb0a617b218af3cc5b93ad6bd4ee80` |
| `esemnbun-0.2.20-1.x86_64.rpm` | `68ccc4e96584d98e90b0cb63cffe2000a7172638b13faca5d07419cbd38a4900` |
| `eSemnBun-0.2.20.flatpak` | `66d152f5a33dfdacd9ded42c5283042f3e925d87b2a7ee2708ebe0395d3ab781` |
| `esemnbun-0.2.20-linux-x86_64.tar.gz` | `77827f4353de0798d612a00ef67c7fc899643b3cfaadfbecd3fd2349d2c3cb43` |
| `esemnbun-cli_0.2.20-1_amd64.deb` | `5353cc4fb8a3991ab5e2a5747d5df7dd0dece7af29572cf0e4aab1ece16fa442` |
| `esemnbun-cli-0.2.20-1.x86_64.rpm` | `62c8ce285aed31be59928d2fa461274cb991f528e5477706c3b1c6cd7b1885a6` |

## Windows

- Microsoft Store: submission `1152921505702764741` replaces package 1.2.222.0 with `eSemnBun-0.2.20-x64.msix` (1.2.223.0), with the release notes in English, Romanian and Russian, published immediately after certification. The run ended with the submission committed (`CommitStarted`). Its certification result was not read back yet; 0.2.19 stays in the Store until then.
- Standalone MSI and CLI ZIP: **not public yet.** The Release run published them as built (the MSI with the project's self-signed certificate, `esemnbun.exe` unsigned). SimplySign Desktop was not connected on the MacBook Air, so they could not be signed with the Certum certificate. Both files were taken out of the release again a few minutes later, before the Website run read it, and `SHA256SUMS.txt` was regenerated over the remaining files. The website never offered them: the Windows download and update feed stayed on the Certum-signed 0.2.19.
- The exact files as built are kept on the MacBook Air for signing: `eSemnBun-0.2.20-x64.msi` `9939de837bfa4c70c49d9fc02222c4062a6b0dd3afc9b583f14177c7dcb4858c`, `esemnbun-cli-0.2.20-windows-x64.zip` `ce7285ebfa960d798145165681cef64f292b3ce0a767eef42afd206648527d63` (`esemnbun.exe` inside: `678e78f1593c1f1966f5da7191b110d5d37494f9afbc05b3277a7306e47e3389`).
- Left to do once SimplySign is connected: sign copies of both, verify them, upload them to the release, regenerate the checksums, run the Website workflow and commit the website data again.

## Limits of a release for some platforms

- The CLI package feeds (APT, RPM, Homebrew, Scoop, Chocolatey) are rebuilt only from a release that holds the macOS, Windows and Linux CLI archives of one version. They stay at 0.2.19 until the next release of all platforms. The Linux CLI files of 0.2.20 are release downloads.
- An iPhone connects to a stock Fedora only after a change to the Bluetooth service (LNX-19, open). The fix for the sign-in (LNX-18) was proven with that change in place.

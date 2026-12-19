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
| Website, started by hand after the signed Windows files were uploaded | [50467941972](https://github.com/xfreebird/smartcard/actions/runs/50467941972) | Windows downloads and update feed at 0.2.20 |

## Verified

- [The release](https://github.com/xfreebird/smartcard/releases/tag/v0.2.20) was published on 19 December 2026 at 01:06 UTC. Its Linux files matched `SHA256SUMS.txt` after download.
- The app's `.deb` is version 0.2.20-1 and depends on `libwebkitgtk-6.0-4`; it carries the metainfo and the bridge identity.
- Flatpak: CI does not build it and the released bundle is x86_64, so the manifest of the same source was built and run in the Fedora 44 aarch64 VM before the release. WebKitGTK came from the GNOME 51 runtime; msign.gov.md rendered in the app; on a network with DNS Rebind Protection an in-app page reached the bridge through the loopback tunnel; the bridge ports were free again after the app ended. Not checked: the released x86_64 bundle itself, and a signature from an in-app page.
- esemnbun.md after the last Website run: `/updates/linux.json` and `/updates/windows.json` say 0.2.20, `/updates/macos.json` says 0.2.19; the downloads page offers the six Linux files and the two Windows files of 0.2.20, and the 0.2.19 DMG, APK and macOS CLI archive. The MSI and the CLI ZIP downloaded from the site have the signed hashes given under "Certum signing of the Windows files". The package feeds (`/packages/version.json`) stay at 0.2.19.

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
- Standalone MSI and CLI ZIP: public since 19 December 2026, 08:55 UTC, signed with the Certum certificate (next section). The Release run had published them as built (the MSI with the project's self-signed certificate, `esemnbun.exe` unsigned) while SimplySign Desktop was not connected on the MacBook Air. Both files were taken out of the release again a few minutes later, before the Website run read it, and were kept on the MacBook Air. The website never offered the unsigned files: until the signed ones were uploaded, the Windows download and update feed stayed on the Certum-signed 0.2.19.

## Certum signing of the Windows files

The owner connected SimplySign Desktop on the MacBook Air, and copies of the exact files the Release run had built were signed there with Jsign and an RFC 3161 timestamp from Certum. The cloud certificate matched the recorded publisher before signing: `Open Source Developer Nicolae Ghimbovschi`, SHA-256 `8D08A4CC3503AF961C09A7FCB642C50D4582E6323E026583E0016151737D6CBD`. No private key was exported.

| File | Before | After signing |
| --- | --- | --- |
| `eSemnBun-0.2.20-x64.msi` | `9939de837bfa4c70c49d9fc02222c4062a6b0dd3afc9b583f14177c7dcb4858c` | `f1c12a0049e2598ac66daba50c656197d91783cdbdbe3383f20208bdb594febe` |
| `esemnbun-cli-0.2.20-windows-x64.zip` | `ce7285ebfa960d798145165681cef64f292b3ce0a767eef42afd206648527d63` | `9cddc403522e801644cb8f11a0d5e8eef89256b403fcf92cf80cbdd0b0d339a2` |
| `esemnbun.exe` inside it (CLI and MCP modes) | `678e78f1593c1f1966f5da7191b110d5d37494f9afbc05b3277a7306e47e3389` | `91f56a20ed7394ef247517fcf23c6ec273e9d9d445b32bc545cda70d535ee457` |

- On the Mac, `osslsigncode verify` with Homebrew's CA bundle succeeded for both files: signature, timestamp, chain and CRL, one signature each. The MSI's self-signed signature was replaced, not kept beside the new one. The MSI signature covers the installer; files inside it are as built.
- On Windows 11 (the ARM64 test VM), `Get-AuthenticodeSignature` reports `Valid` for both, signer thumbprint `A888E140E811BE3E3B4007129FE38CF69F858454`, timestamp by Certum Timestamp 2026. The transferred files had the hashes above, and the signed `esemnbun.exe` starts there. The signed MSI was not installed.
- The ZIP was rebuilt with only `esemnbun.exe` replaced: same two entries, order, times and attributes; `LICENSE` is byte-identical.
- Both files were uploaded to the release and `SHA256SUMS.txt` was regenerated over its nine files. The files downloaded back from the release have the hashes above.
- SimplySign Desktop closed eight times that morning while the owner tried to sign in. The cause was a loop on the Mac that asked the signing library for its token every five seconds: each request makes the application, when it is not signed in, try to log on and abort. The loop was stopped, and the signing skill now says to call the library only after the owner is signed in.

## Limits of a release for some platforms

- The CLI package feeds (APT, RPM, Homebrew, Scoop, Chocolatey) are rebuilt only from a release that holds the macOS, Windows and Linux CLI archives of one version. They stay at 0.2.19 until the next release of all platforms: Scoop and Chocolatey still install the 0.2.19 CLI. The Linux and Windows CLI files of 0.2.20 are release downloads.
- An iPhone connects to a stock Fedora only after a change to the Bluetooth service (LNX-19, open). The fix for the sign-in (LNX-18) was proven with that change in place.

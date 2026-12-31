# eSemnBun 0.2.28 — 31 December 2026

[Published release](https://github.com/xfreebird/smartcard/releases/tag/v0.2.28), built from `d1562d8bed382457fba6721728fd8ec354881d16` on main. The owner authorized the release on every channel and replacing versions that still waited for review.

## Builds and checks

[Release 52960434662](https://github.com/xfreebird/smartcard/actions/runs/52960434662) built every platform and held publication for local signing. [Mac App Store upload 52960437932](https://github.com/xfreebird/smartcard/actions/runs/52960437932) passed. [CI 52960430524](https://github.com/xfreebird/smartcard/actions/runs/52960430524) and [coverage 52960430472](https://github.com/xfreebird/smartcard/actions/runs/52960430472) passed for the same commit before publication. The iPad job builds the app without unit tests, and the mobile screen tests stay paused.

- **Windows 10 and later:** ten program files were signed with the Certum certificate before linking, 420 valid vendor signatures were kept, and all 689 installed files match the signed input.
- **Windows 7 SP1 to 8.1:** 22 groups of program files were signed before linking, from the prepared kit of the CI run above. Both installers were signed afterwards.
- osslsigncode on macOS and SignTool on Windows 11 accept the three installers and the command-line tool, with timestamps and without warnings.
- The macOS download is notarized and stapled. Both Android packages carry the upload certificate, version 0.2.28 and code 1793624714.
- The six Linux files need the same system versions as 0.2.27: GLIBC 2.38, GLIBCXX 3.4.30, GNOME 51 for Flatpak. The Flatpak additionally asks for Bluetooth, used for a phone as the card.
- The Chocolatey package holds the same signed program as the release ZIP, and the checksum file covers every other release file.
- After publication, both Windows 7 installers passed on a Windows 7 SP1 x64 test VM: installing 0.2.27, upgrading to 0.2.28, repair, refusal to go back to 0.2.27, and removal that keeps user data. The x64 app then opened. The VM had no network, card reader or token.

No installer was run on a physical Windows 7 or 8 computer after the final signing, and no card or PIN operation was part of the release work.

## Stores on 31 December 2026

Submission is not approval or public availability.

| Store | State |
| --- | --- |
| iOS App Store | 0.2.28 (228) waits for review; 0.2.27 stays live |
| Mac App Store | 0.2.28 (228) waits for review; it replaced the waiting 0.2.27 |
| Google Play | 0.2.28 (1793624714) submitted for production |
| Huawei AppGallery | 0.2.28 (1793624714) in review; the owner cancelled the 0.2.27 review |
| Microsoft Store | Submitted through [Release 52966206388](https://github.com/xfreebird/smartcard/actions/runs/52966206388), a package with build number 229 from the same commit; see its result |

## Published files

| File | SHA-256 |
| --- | --- |
| esemnbun-0.2.28-1.x86_64.rpm | `ed519174579f3c98f1ccca61b062455ae32b71e5685868b0007e64f4fa15a262` |
| esemnbun-0.2.28-linux-x86_64.tar.gz | `367ce19a87771c0d432efef0131b0d20d1b4189d5da10d94cc60e5685f6082d9` |
| esemnbun-0.2.28-macos-universal.tar.gz | `82f5c3ac0bb3de3dcf6fc9cc87b762fd225d77697be21684729e49e044d683b3` |
| eSemnBun-0.2.28-x64.msi | `e018a212ebf61a6d604cf50d750a1f4f6cdeebfcc24921e34a608787772e5a1e` |
| eSemnBun-0.2.28.apk | `77e90bb9440b9708ba05b812d887f3dcdcf7bea143ee2295f43e0ae0bc67b2d6` |
| eSemnBun-0.2.28.dmg | `ca0e1e5fea97fb88975e23e8be3c63ffc0b3d21fe41f6d47ae47c612a5bf6e1c` |
| eSemnBun-0.2.28.flatpak | `40d7d34e0e332cc60b7486477910ddb2924dc602c440508b9dfff1e534a16a35` |
| esemnbun-cli-0.2.28-1.x86_64.rpm | `f6b2ddaf1545e9fa65caeb8ceca74c56f195d051909836930b3dfcbac89a67c1` |
| esemnbun-cli-0.2.28-windows-x64.zip | `b3cbc56eece4e5861d3f4d11f9e975fa396ebc6da5b96ffb2f3caf99ff8bcd74` |
| esemnbun-cli.0.2.28.nupkg | `81028de99b833610400339b28b950e442303ba0d16254382db01a12a2cade1f6` |
| esemnbun-cli_0.2.28-1_amd64.deb | `75f7083b2b0b6af6791a074cacce0ea0d469bc6ca634328f23fecb33139b31df` |
| esemnbun-package-definitions.zip | `8017fa2a338f9bf2077f01cfbbdd5f385a2377900189f9b59ce560744eb3cca3` |
| esemnbun-package-repositories.tar.gz | `7ddb4f53cb84c1320a1bdccc2e8a7c4589044eb5ed18116c8b0e677092862338` |
| eSemnBun-Windows7-0.2.28-x64.msi | `01621d9e5792acbb718fb00738269671bf7dbb5b62e9e5b4db40ff22e74a9680` |
| eSemnBun-Windows7-0.2.28-x86.msi | `249f80575ae55ea329477269fbcda4e95d5d6a4cc697f1ed2244e141bde52458` |
| eSemnBun-Windows7-0.2.28.zip | `c793a7d9499906d5d0e44df204cc77a0f577478fbc68935b23fdc312488177d9` |
| esemnbun_0.2.28-1_amd64.deb | `d018fac70a550946fd92c9dbf6db49ceca653563c04e91f91bb1cea15b823454` |
| SHA256SUMS.txt | `9b3b7dd2aa460a1d0f1c8439de00da851287828c2cf3f5fa5350197c5fe03339` |

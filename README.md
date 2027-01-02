# eSemnBun

| | |
| --- | --- |
| **Checks** | [![CI](https://github.com/xfreebird/smartcard/actions/workflows/ci.yml/badge.svg)](https://github.com/xfreebird/smartcard/actions/workflows/ci.yml) [![CodeQL](https://github.com/xfreebird/smartcard/actions/workflows/github-code-scanning/codeql/badge.svg)](https://github.com/xfreebird/smartcard/security/code-scanning) [![SonarQube Cloud coverage](https://github.com/xfreebird/smartcard/actions/workflows/sonar-coverage.yml/badge.svg)](https://github.com/xfreebird/smartcard/actions/workflows/sonar-coverage.yml) [![Website](https://github.com/xfreebird/smartcard/actions/workflows/website.yml/badge.svg)](https://github.com/xfreebird/smartcard/actions/workflows/website.yml) |
| **Code quality** | [![Quality Gate Status](https://sonarcloud.io/api/project_badges/measure?project=xfreebird_smartcard&metric=alert_status)](https://sonarcloud.io/summary/overall?id=xfreebird_smartcard) [![Coverage](https://sonarcloud.io/api/project_badges/measure?project=xfreebird_smartcard&metric=coverage)](https://sonarcloud.io/component_measures?id=xfreebird_smartcard&metric=coverage) [![Bugs](https://sonarcloud.io/api/project_badges/measure?project=xfreebird_smartcard&metric=bugs)](https://sonarcloud.io/summary/overall?id=xfreebird_smartcard) [![Vulnerabilities](https://sonarcloud.io/api/project_badges/measure?project=xfreebird_smartcard&metric=vulnerabilities)](https://sonarcloud.io/summary/overall?id=xfreebird_smartcard) [![Code Smells](https://sonarcloud.io/api/project_badges/measure?project=xfreebird_smartcard&metric=code_smells)](https://sonarcloud.io/summary/overall?id=xfreebird_smartcard) [![Security Rating](https://sonarcloud.io/api/project_badges/measure?project=xfreebird_smartcard&metric=security_rating)](https://sonarcloud.io/summary/overall?id=xfreebird_smartcard) [![Reliability Rating](https://sonarcloud.io/api/project_badges/measure?project=xfreebird_smartcard&metric=reliability_rating)](https://sonarcloud.io/summary/overall?id=xfreebird_smartcard) [![Maintainability Rating](https://sonarcloud.io/api/project_badges/measure?project=xfreebird_smartcard&metric=sqale_rating)](https://sonarcloud.io/summary/overall?id=xfreebird_smartcard) [![Duplicated Lines (%)](https://sonarcloud.io/api/project_badges/measure?project=xfreebird_smartcard&metric=duplicated_lines_density)](https://sonarcloud.io/summary/overall?id=xfreebird_smartcard) [![Lines of Code](https://sonarcloud.io/api/project_badges/measure?project=xfreebird_smartcard&metric=ncloc)](https://sonarcloud.io/summary/overall?id=xfreebird_smartcard) |
| **Releases** | [![Release](https://github.com/xfreebird/smartcard/actions/workflows/release.yml/badge.svg)](https://github.com/xfreebird/smartcard/actions/workflows/release.yml) [![Latest release](https://img.shields.io/github/v/release/xfreebird/smartcard)](https://github.com/xfreebird/smartcard/releases/latest) [![macOS App Store + TestFlight](https://github.com/xfreebird/smartcard/actions/workflows/macos-app-store.yml/badge.svg)](https://github.com/xfreebird/smartcard/actions/workflows/macos-app-store.yml) [![Apple TestFlight](https://github.com/xfreebird/smartcard/actions/workflows/apple-testflight.yml/badge.svg)](https://github.com/xfreebird/smartcard/actions/workflows/apple-testflight.yml) [![Apple App Review](https://github.com/xfreebird/smartcard/actions/workflows/apple-app-review.yml/badge.svg)](https://github.com/xfreebird/smartcard/actions/workflows/apple-app-review.yml) [![Android build + Play testing](https://github.com/xfreebird/smartcard/actions/workflows/android-build.yml/badge.svg)](https://github.com/xfreebird/smartcard/actions/workflows/android-build.yml) [![Google Play publish](https://github.com/xfreebird/smartcard/actions/workflows/android-play-publish.yml/badge.svg)](https://github.com/xfreebird/smartcard/actions/workflows/android-play-publish.yml) [![Huawei AppGallery upload](https://github.com/xfreebird/smartcard/actions/workflows/huawei-appgallery.yml/badge.svg)](https://github.com/xfreebird/smartcard/actions/workflows/huawei-appgallery.yml) [![Windows build](https://github.com/xfreebird/smartcard/actions/workflows/windows-build.yml/badge.svg)](https://github.com/xfreebird/smartcard/actions/workflows/windows-build.yml) [![CLI package repositories](https://github.com/xfreebird/smartcard/actions/workflows/cli-packages.yml/badge.svg)](https://github.com/xfreebird/smartcard/actions/workflows/cli-packages.yml) |
| **Platforms** | ![macOS 15 or later](https://img.shields.io/badge/macOS-15%2B-0a7bbb) ![iOS and iPadOS 17 or later](https://img.shields.io/badge/iOS%20and%20iPadOS-17%2B-0a7bbb) ![Android 8 or later](https://img.shields.io/badge/Android-8%2B-0a7bbb) ![Windows 7 SP1 or later](https://img.shields.io/badge/Windows-7%20SP1%2B-0a7bbb) ![Linux GNOME app and CLI](https://img.shields.io/badge/Linux-GNOME%20app%20%2B%20CLI-0a7bbb) [![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE) |

Sign and verify documents with a Moldovan electronic identity card or a supported USB signing token. eSemnBun supports macOS, iOS, Android, Windows and Linux, with a command-line interface for desktop systems.

[![eSemnBun signing screens on iPhone, Android, iPad, Android tablet, macOS, Windows and Windows 7, with CLI verification and MCP signing review](docs/media/platforms.png)](docs/media/platforms.png?raw=1)

**Mobile** · [iPhone](https://esemnbun.md/docs/platforms/ios/) · [iPad](https://esemnbun.md/docs/platforms/ipad/) · [Android phones](https://esemnbun.md/docs/platforms/android/) · [Android tablets](https://esemnbun.md/docs/platforms/android-tablet/)\
**Desktop** · [macOS](https://esemnbun.md/docs/platforms/macos/) · [Windows 10 and 11](https://esemnbun.md/docs/platforms/windows/) · [Windows 7–8.1](windows/legacy/README.md) · [Linux](https://esemnbun.md/docs/platforms/linux/)\
**Developer tools** · [CLI](spec/cli.md) · [MCP](https://esemnbun.md/docs/integrations/mcp-agents/)

## What you can do

- Sign PDFs and other documents with a compatible identity card, [Feitian ePass2003](docs/epass2003.md) or supported [SafeNet IDPrime token](docs/safenet.md). Use NFC for an eID on supported phones, or choose **Card reader or USB token** for a local USB connection.
- Pair a phone to approve desktop signatures. Your PIN stays on the phone.
- Choose a default card in Settings. A saved portrait and document details are optional. Sharing a saved copy with a paired computer needs separate approval.
- Optionally save a native token's signing PIN with the platform's protected storage and approval controls. Saved token PINs remain separate from eID cards and NFC.
- Preview a PDF stamp, choose an image and position it on individual pages. Verify signed documents offline.
- [Connect an AI client using MCP](https://esemnbun.md/docs/integrations/mcp-agents/). Choose a PDF folder and review each signing request in the desktop app.
- Use supported government services through the browser integration.
- Work in Romanian, English or Russian, with light and dark themes.

## Get started

<p>
<a href="https://apps.apple.com/app/id6826865290"><img src="website/static/img/badges/app-store-en.svg" alt="Download on the App Store" height="40"></a>
<a href="https://apps.apple.com/app/id6829451042"><img src="website/static/img/badges/mac-app-store-en.svg" alt="Download on the Mac App Store" height="40"></a>
<a href="https://play.google.com/store/apps/details?id=md.esemnbun.app"><img src="website/static/img/badges/google-play-en-cropped.png" alt="Get it on Google Play" height="40"></a>
<a href="https://apps.microsoft.com/detail/9pdpr6rnt42s?hl=en-US&amp;gl=MD"><img src="website/static/img/badges/microsoft-store.svg" alt="Get it from Microsoft" height="40"></a>
<a href="https://appgallery.huawei.com/app/C119651007"><img src="website/static/img/badges/appgallery-en.svg" alt="Explore it on AppGallery" height="40"></a>
</p>

Install eSemnBun from the [Downloads page](https://esemnbun.md/downloads/). Choose the documents to sign, select NFC or **Card reader or USB token** where supported, and authorize signing with the selected device's PIN. [Sign with NFC](https://esemnbun.md/docs/nfc) explains signing with a phone and the card alone.

The `esemnbun` CLI uses a physical reader for card operations and can verify files without hardware. See the [command reference](spec/cli.md). Install with [Homebrew, Scoop, Chocolatey, APT, DNF or the Arch recipe](https://esemnbun.md/downloads/). On macOS: `brew install xfreebird/utils/esemnbun-cli`. Packaging and signing details are in [CLI distribution](distribution/packages/README.md).

New contributors: start with [developer onboarding](docs/13-developer-onboarding.md), including your own VM/device access setup and the [repo skills](.agents/skills/). Build instructions and platform requirements are in the [documentation](docs/README.md). See [build automation](distribution/BUILD-AUTOMATION.md) for installer and store-upload actions. The [development plan](PLAN.md) tracks platform support and outstanding work.

## Feedback

Report issues and feature requests in [GitHub Issues](https://github.com/xfreebird/smartcard/issues). Include your platform, app version and steps to reproduce; avoid sharing PINs or personal documents.

## License

Copyright © 2026 Nicolae Ghimbovschi. Licensed under the [MIT License](LICENSE). Third-party components and assets may have their own licenses.

[esemnbun.md](https://esemnbun.md)

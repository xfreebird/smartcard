---
title: "MoldSign alternative for Linux — electronic signatures"
description: "Use a Moldovan eID with eSemnBun for Linux. Sign PDFs with a reader or phone, verify signatures, manage saved cards and review MCP requests."
sidebar_label: "Linux"
hide_table_of_contents: true
pagination_prev: null
pagination_next: "platforms/linux/setup"
---

import GuideDirectory from '@site/src/components/GuideDirectory';
import GuideAnchorRedirect from '@site/src/components/GuideAnchorRedirect';

# MoldSign alternative for Linux — electronic signatures

**eSemnBun is an independent MoldSign alternative for Linux.** Sign using a card reader or a [paired phone](./linux/signing.md). [Manage saved cards](./linux/saved-cards.md) to check your certificate or add a photo. The desktop app handles [MCP requests](../integrations/mcp-agents.md). Install the separate [Linux CLI](./linux-cli.md) for terminal commands. eSemnBun is independent of STISC.

Choose what you want to do. Each task has its own short illustrated guide.

<GuideDirectory platform="linux" />
<GuideAnchorRedirect platform="linux" />

## Before you begin

To sign, use your eID and its signing PIN. A saved photo is optional. Verification works without the card.

Install the x86-64 desktop package for your distribution from [Downloads](/downloads/), then open eSemnBun from your application launcher. DEB/RPM/Flatpak desktop downloads open a graphical app; the package-manager CLI feeds and terminal archives install command-line tools. See the [Linux CLI guide](./linux-cli.md) for terminal commands. Use a compatible USB reader or a [paired phone](./linux/signing.md) with NFC. The private signing key remains on the card.

The host needs a running PC/SC service and CCID driver. Ubuntu: `sudo apt install pcscd libccid`. Fedora: `sudo dnf install pcsc-lite pcsc-lite-ccid`. Enable socket activation with `sudo systemctl enable --now pcscd.socket`. Run the desktop app in your graphical session; SSH reader-access policy can differ.

**Minimum requirements for the 0.2.21 x86-64 downloads**

| Edition | Minimum system or runtime |
| --- | --- |
| Native desktop DEB | Ubuntu 24.04+ / Debian 13+; GTK 4.14+, libadwaita 1.5+ and WebKitGTK 6.0 |
| Native desktop RPM | Fedora 40+ |
| CLI DEB / RPM | Ubuntu 24.04+ / Debian 13+ (DEB); Fedora 39+ (RPM) |
| CLI TAR.GZ | glibc 2.38+, libstdc++ with GLIBCXX 3.4.30+, OpenSSL 3, zlib and pcsc-lite (`libpcsclite.so.1`); not Alpine/musl |
| Project’s Arch CLI package feed | glibc 2.39+ |
| Flatpak desktop | Flatpak and the GNOME 51 runtime, plus PC/SC on the host. A minimum host distribution version has not been verified. |

All published Linux downloads are x86-64 only. These are package and library requirements checked in the published 0.2.21 downloads, not a test matrix for every distribution version. Source builds can have different requirements.

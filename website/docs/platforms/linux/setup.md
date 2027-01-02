---
title: "Get ready to sign — Linux"
sidebar_label: "Get ready to sign"
sidebar_position: 1
description: "Install eSemnBun, connect your card or token and check that it is recognised."
pagination_prev: "platforms/linux"
pagination_next: "platforms/linux/signing"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Get ready to sign

Install eSemnBun, connect your card or token and check that it is recognised.

<div className="guide-needs">

**You need**

- Your electronic identity card or USB token
- Its signing PIN
- A USB card reader, or a phone with eSemnBun

</div>

1. Open [Downloads](/downloads/) and take the package for your system: **DEB** for Ubuntu and Debian, **RPM** for Fedora, or **Flatpak** for other distributions.
2. The DEB and RPM packages install the smart card service for you. With Flatpak, install `pcscd` and `ccid` from your distribution.
3. On Fedora, Ubuntu and Debian you can add the eSemnBun package repository instead, with the commands under the Linux downloads. What you install from it then updates with your system.

## Connect your card
Plug in the reader and insert the card with the chip facing in. A USB token goes straight into the computer. No PIN is asked at this point.

<GuideScreenshot src="/img/guide/linux/en/connect.png" alt="Connect your card" steps={[{"x": 29.8, "y": 0.4, "w": 8.5, "h": 4.8, "text": "Open **Sign**."}]} />

<GuideScreenshot src="/img/guide/linux/en/sign-empty.png" alt="Connect your card" steps={[{"x": 36.3, "y": 6.8, "w": 27.3, "h": 25.5, "text": "Check the name on the card. A green dot means it is ready to sign."}, {"x": 45.91, "y": 59.65, "w": 8.33, "h": 1.94, "text": "Now choose your first document."}]} />

> **No reader?** Your phone can read the card instead. See [Sign with your phone](./phone.md).
Next: [Sign a document](./signing.md).

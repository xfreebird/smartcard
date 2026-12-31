---
title: "Get ready to sign — Windows 7, 8 and 8.1"
sidebar_label: "Get ready to sign"
sidebar_position: 1
description: "Install eSemnBun, connect your card or token and check that it is recognised."
pagination_prev: "platforms/windows7"
pagination_next: "platforms/windows7/signing"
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

1. Go to [Downloads](/downloads/) and take the **Windows 7** installer: **x64** for 64-bit Windows, **x86** for 32-bit. It also works on Windows 8 and 8.1.
2. Windows 7 needs Service Pack 1 and .NET Framework 4.6.1 or later. If the installer says something is missing, run Windows Update first.

## Connect your card
Plug in the reader and insert the card with the chip facing in. A USB token goes straight into the computer. No PIN is asked at this point.

<GuideScreenshot src="/img/guide/windows7/en/connect.png" alt="Connect your card" steps={[{"x": 1.2, "y": 13.9, "w": 17.5, "h": 4.6, "text": "Open **Sign**."}]} />

<GuideScreenshot src="/img/guide/windows7/en/sign-empty.png" alt="Connect your card" steps={[{"x": 43.9, "y": 17.3, "w": 30.7, "h": 26.2, "text": "Check the name on the card. A green dot means it is ready to sign."}, {"x": 55.67, "y": 64.09, "w": 7.17, "h": 1.59, "text": "Now choose your first document."}]} />

> **No reader?** Your phone can read the card instead. See [Sign with your phone](./phone.md).
> **The card is in the reader but is not detected?** Windows 7 can miss a card that was already inserted. Take it out and put it back.
Next: [Sign a document](./signing.md).

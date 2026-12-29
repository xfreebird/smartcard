---
title: "Get started — Windows"
sidebar_label: "Get started"
description: "Install, connect a reader and choose your card."
pagination_prev: "platforms/windows"
pagination_next: "platforms/windows/saved-cards"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Get started — Windows

[Platform overview](../windows.md)

Install, connect a reader and choose your card.

## Install the appropriate edition

Use the **MSI** from [GitHub Releases](https://github.com/xfreebird/smartcard/releases/latest) for standalone installation, or install [eSemnBun from Microsoft Store](https://apps.microsoft.com/detail/9pdpr6rnt42s?hl=en-US&gl=MD). Choose the architecture listed for your machine in the release assets. An unsigned development MSIX can require a signing certificate and is not a substitute for the public MSI.

1. Run the MSI and complete the installation, or install from the store.
2. Open **eSemnBun** from Start. The main window appears on the first launch.
3. Connect the reader. The miniLector uses the Windows CCID driver and Smart Card service.
4. Insert the card and wait for its certificate. Check the holder and expiry before signing.

With several cards connected, select the correct holder in the carousel. Check the signing certificate’s expiry. The card can show your portrait once you read or unlock it. You can sign while the placeholder is visible.

### Choose and inspect your card

<GuideScreenshot src="/img/guide/windows/en/cards-current.png" alt="Open Settings and choose Cards and readers to inspect the selected holder, certificate and connected reader." steps={[{"text": "Open Settings and choose Cards and readers to inspect the selected holder, certificate and connected reader.", "x": 49, "y": 40}, {"text": "Use the card carousel to choose the intended holder before signing.", "x": 30, "y": 56}]} />

### USB tokens in 0.2.28

Compatible native ePass2003 and SafeNet eToken IDPrime profiles, including compatible Fusion devices, can sign directly. Check the [profiles and limits](/devices/); a model name alone does not establish support. In **Sign**, choose **Card reader or USB token**, connect the token and select its exact signing certificate before continuing.

If **Phone** is selected, switch to **Card reader or USB token** for a token connected to this computer. Keep the token connected until signing finishes.

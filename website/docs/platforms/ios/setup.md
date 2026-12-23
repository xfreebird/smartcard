---
title: "Get started — iPhone"
sidebar_label: "Get started"
description: "Install the app and set up NFC or a USB card reader."
pagination_prev: "platforms/ios"
pagination_next: "platforms/ios/signing"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Get started — iPhone

[Platform overview](../ios.md)

Install the app and set up NFC or a USB card reader.

## Connect the reader and insert your card

Use an active Moldovan electronic identity card with a valid signing certificate and its signing PIN.

### Sign over NFC

Starting with eSemnBun 0.2.12, compatible iPhones and Android devices can sign with a compatible contactless card over NFC. A compatible USB reader remains available. Choose **With your phone · NFC** in **Sign** and add your document. Tap **Continue**, review the request and confirm your signing PIN. Hold the card near the phone’s NFC antenna until the app reports completion.

<GuideScreenshot src="/img/guide/iphone/en/nfc-sign.png" alt="The Sign screen with NFC selected" steps={[{"text": "The Sign screen with NFC selected", "x": 36, "y": 56}]} />

### Sign with a USB card reader

For USB, connect the reader with the appropriate [adapter](/devices), select **With a card reader** in **Sign**, and insert the card. When several cards are connected, select the intended holder before continuing.

<GuideScreenshot src="/img/guide/iphone/en/reader-sign.png" alt="The Sign screen with a USB card reader selected" steps={[{"text": "The Sign screen with a USB card reader selected", "x": 38, "y": 59}]} />

## Choose the identity that will sign

The first card you register with a signing certificate becomes the default for NFC. Adding more cards leaves that choice unchanged. You can choose a different card in **Sign** when reviewing the request.

Open **Settings → Cards and readers** to inspect a connected card. In **Sign**, tap the information button to check the current card. Opening a different entry in **Settings → Saved cards** lets you review it without changing the signer. NFC and USB use the same saved PIN for the same card.

<GuideScreenshot src="/img/guide/iphone/en/cards-current.png" alt="Inspect the selected identity before signing." steps={[{"text": "Inspect the selected identity before signing.", "x": 29, "y": 34}]} />

<GuideScreenshot src="/img/guide/iphone/en/batch-current.png" alt="Review the selected document before tapping Continue." steps={[{"text": "Review the selected document before tapping Continue.", "x": 37, "y": 28}]} />

## Use a smaller or wider iPhone window

Portrait uses compact tabs. Rotate the phone or expand a supported device/window when you need more space for the card and files. Scroll to reach document options and the PIN review when the keyboard reduces available space. Device posture and rotation support follow iOS; do not assume a foldable posture is identical to a standard landscape phone.

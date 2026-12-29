---
title: "Get started — iPhone"
sidebar_label: "Get started"
description: "Install the app and set up NFC or a USB card reader."
pagination_prev: "platforms/ios"
pagination_next: "platforms/ios/saved-cards"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Get started — iPhone

[Platform overview](../ios.md)

Install the app and set up NFC or a USB card reader.

## Use NFC or a USB reader

Install [eSemnBun](/downloads/) and open **Sign**. You can choose how to sign before selecting a document.

In **Sign**, choose **NFC** to sign with a contactless card. Choose the document first. Review the files and confirm the PIN, then hold the card still against the device when prompted. One scan covers the batch. **Read card** opens the optional photo and details workflow.

<GuideScreenshot src="/img/guide/iphone/en/nfc-sign.png" alt="Signing over NFC" caption="Signing over NFC" steps={[{"text": "Choose a document to start signing.", "x": 48, "y": 86}]} />

### Sign with a USB card reader

For USB, connect the reader with the appropriate [adapter](/devices), select **Card reader or USB token** in **Sign**, and insert the card. When several cards are connected, select the intended holder before continuing.

<GuideScreenshot src="/img/guide/iphone/en/reader-sign.png" alt="The Sign screen with a USB card reader selected" steps={[{"text": "Check that the cardholder’s name appears after you insert the card.", "x": 38, "y": 24}]} />

### USB tokens in 0.2.28

Compatible native ePass2003 and SafeNet eToken IDPrime profiles, including compatible Fusion devices, can sign directly. Check the [profiles and limits](/devices/); a model name alone does not establish support. In **Sign**, choose **Card reader or USB token**, connect the token and select its exact signing certificate before continuing.

USB tokens use this USB choice, not NFC. On iPhone or Android, NFC remains available for a compatible eID; on iPad use a compatible USB connection. Keep the token connected until signing finishes.

## Choose the identity that will sign

The first card you register with a signing certificate becomes your default. Adding more cards leaves that choice unchanged. **Sign** and **Browser** use the same signing method and card.

If **Sign** shows a card, check the cardholder’s name before signing. To check whether a PIN is saved or view the signing certificate, open **Settings → Cards and devices** and tap a registered card. Viewing a card keeps your signing selection unchanged. NFC and USB use the same saved PIN for the same card.

<GuideScreenshot src="/img/guide/iphone/en/cards-current.png" alt="Select a connected card for signing" caption="Select a connected card for signing" steps={[{"text": "Check the signing card before continuing.", "x": 18, "y": 23}]} />

<GuideScreenshot src="/img/guide/iphone/en/batch-current.png" alt="Review the selected document before tapping Continue." steps={[{"text": "Review the selected document before tapping Continue.", "x": 37, "y": 34}]} />

## Use a smaller or wider iPhone window

Portrait uses compact tabs. Rotate the phone or expand a supported device/window when you need more space for the card and files. Scroll to reach document options and the PIN review when the keyboard reduces available space. Device posture and rotation support follow iOS; do not assume a foldable posture is identical to a standard landscape phone.

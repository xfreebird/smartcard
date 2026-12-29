---
title: "Get started — Android tablet"
sidebar_label: "Get started"
description: "Install the app and set up NFC or a USB card reader."
pagination_prev: "platforms/android-tablet"
pagination_next: "platforms/android-tablet/saved-cards"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Get started — Android tablet

[Platform overview](../android-tablet.md)

Install the app and set up NFC or a USB card reader.

## Use NFC or a USB reader

Install [eSemnBun](/downloads/) and open **Sign**. You can choose how to sign before selecting a document.

In **Sign**, choose **NFC** to sign with a contactless card. Choose the document first. Review the files and confirm the PIN, then hold the card still against the device when prompted. One scan covers the batch. **Read card** opens the optional photo and details workflow.

<GuideScreenshot src="/img/guide/android-tablet/en/nfc-sign.png" alt="Signing over NFC" caption="Signing over NFC" steps={[{"text": "Choose a document to start signing.", "x": 48, "y": 93}]} />

### Sign with a USB card reader

For USB, connect the reader with the appropriate [adapter](/devices), select **Card reader or USB token** in **Sign**, and insert the card. When several cards are connected, select the intended holder before continuing.

<GuideScreenshot src="/img/guide/android-tablet/en/reader-sign.png" alt="The Sign screen with a USB card reader selected" steps={[{"text": "Check the cardholder and use View to open saved details.", "x": 65, "y": 29}]} />

### USB tokens in 0.2.28

Compatible native ePass2003 and SafeNet eToken IDPrime profiles, including compatible Fusion devices, can sign directly. Check the [profiles and limits](/devices/); a model name alone does not establish support. In **Sign**, choose **Card reader or USB token**, connect the token and select its exact signing certificate before continuing.

USB tokens use this USB choice, not NFC. On iPhone or Android, NFC remains available for a compatible eID; on iPad use a compatible USB connection. Keep the token connected until signing finishes.

## Inspect or refresh the card

Select a card in [**Settings → Cards and devices**](../android-tablet/saved-cards.md) to review its certificate, add a photo or manage the stored PIN. You can skip the photo and sign right away.

<GuideScreenshot src="/img/guide/android-tablet/en/card.png" alt="Signing certificate" caption="Signing certificate" steps={[{"text": "Check the certificate expiry.", "x": 16, "y": 80}]} />

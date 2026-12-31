---
title: "Get started — iPad"
sidebar_label: "Get started"
description: "Install, connect a reader and choose your card."
pagination_prev: "platforms/ipad"
pagination_next: "platforms/ipad/saved-cards"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Get started — iPad

[Platform overview](../ipad.md)

Install, connect a reader and choose your card.

## Connect the reader and insert your card

Use an active Moldovan electronic identity card with a valid signing certificate and its signing PIN.

### Sign with a USB card reader

For USB, connect the reader with the appropriate [adapter](/devices), select **Card reader or USB token** in **Sign**, and insert the card. When several cards are connected, select the intended holder before continuing.

<GuideScreenshot src="/img/guide/ipad/en/reader-sign.png" alt="The Sign screen with a USB card reader selected" steps={[{"text": "Check that the cardholder’s name appears after you insert the card.", "x": 43, "y": 35}]} />

### USB tokens in 0.2.28

Compatible native ePass2003 and SafeNet eToken IDPrime profiles, including compatible Fusion devices, can sign directly. Check the [profiles and limits](/devices/); a model name alone does not establish support. In **Sign**, choose **Card reader or USB token**, connect the token and select its exact signing certificate before continuing.

USB tokens use this USB choice, not NFC. On iPhone or Android, NFC remains available for a compatible eID; on iPad use a compatible USB connection. Keep the token connected until signing finishes.

## Choose the identity that will sign

If **Sign** shows a card, check the cardholder’s name before signing. To check whether a PIN is saved or view the signing certificate, open **Settings → Cards and devices** and tap a registered card. Viewing a card keeps your signing selection unchanged.

<GuideScreenshot src="/img/guide/ipad/en/cards-current.png" alt="Select a connected card for signing" caption="Select a connected card for signing" steps={[{"text": "Check the signing card before continuing.", "x": 44, "y": 35}]} />

<GuideScreenshot src="/img/guide/ipad/en/batch-current.png" alt="Review the selected document before tapping Continue." steps={[{"text": "Review the selected document before tapping Continue.", "x": 37, "y": 18}]} />

<GuideScreenshot src="/img/guide/ipad/en/consent-current.png" alt="Check the cardholder and website before approving a signature." steps={[{"text": "Check the cardholder and website before approving a signature.", "x": 34, "y": 62}]} />

## Use iPad windows and Files alongside signing

This guide uses native iPad captures, not enlarged phone screenshots. The layout follows available window width. In a wider window, keep the card and file controls visible together; in a narrow window, expect compact navigation. Use Files beside eSemnBun to locate documents and choose or drag them where the system permits. If a split window hides controls, enlarge it or scroll before signing. Keep the app active for a website request. The captures below show the native portrait window; they do not establish that every multitasking gesture has been exercised.

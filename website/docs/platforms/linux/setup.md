---
title: "Get started — Linux"
sidebar_label: "Get started"
description: "Install, connect a reader and choose your card."
pagination_prev: "platforms/linux"
pagination_next: "platforms/linux/saved-cards"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Get started — Linux

[Platform overview](../linux.md)

Install, connect a reader and choose your card.

## Connect a reader

Connect the reader directly or through the appropriate USB adapter. No signing PIN is needed to discover the reader or read a certificate. A PC/SC service failure is different from an unplugged reader.

<GuideScreenshot src="/img/guide/linux/en/connect.png" alt="Connect a reader" steps={[{"text": "Open Sign.", "x": 41, "y": 4}, {"text": "Attach a compatible USB reader; read the connection prompt.", "x": 50, "y": 27}]} />

### USB tokens in 0.2.28

Compatible native ePass2003 and SafeNet eToken IDPrime profiles, including compatible Fusion devices, can sign directly. Check the [profiles and limits](/devices/); a model name alone does not establish support. In **Sign**, choose **Card reader or USB token**, connect the token and select its exact signing certificate before continuing.

If **Phone** is selected, switch to **Card reader or USB token** for a token connected to this computer. Keep the token connected until signing finishes.

## Insert the card

Insert your electronic ID and wait for the certificate read. Check the holder and expiry before adding a signing request. Do not keep reconnecting while an operation is already running.

<GuideScreenshot src="/img/guide/linux/en/empty.png" alt="Insert the card" steps={[{"text": "Insert the card and wait for its holder and expiry.", "x": 50, "y": 27}]} />

## Choose the intended identity

With several cards connected, select the correct holder in the carousel. Check the signing certificate’s expiry. The card can show your portrait once you read or unlock it. You can sign while the placeholder is visible.

<GuideScreenshot src="/img/guide/linux/en/cards-current.png" alt="Open Preferences from the application menu. Choose Cards and readers." steps={[{"text": "Choose Card reader to use a connected card.", "x": 50, "y": 18}, {"text": "Use the carousel to choose the intended card.", "x": 50, "y": 34}, {"text": "Scroll down to see the certificate and connected reader.", "x": 47, "y": 74}]} />

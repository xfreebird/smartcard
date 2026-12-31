---
title: "Get started — Mac"
sidebar_label: "Get started"
description: "Install, connect a reader and choose your card."
pagination_prev: "platforms/macos"
pagination_next: "platforms/macos/saved-cards"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Get started — Mac

[Platform overview](../macos.md)

Install, connect a reader and choose your card.

## Install and connect your reader

Install eSemnBun from the Mac App Store or open the [DMG](/downloads/), drag eSemnBun to Applications and open the installed copy. Both editions include MCP. For terminal commands, install the [separate CLI](../macos-cli.md).

To sign, you need macOS 15 or later, a supported electronic ID and its signing PIN. For **Card reader or USB token**, connect a compatible USB reader to your Mac, using a USB-C adapter if needed. For **Phone**, pair a phone that can use your card over NFC or a compatible reader.

Both the Mac App Store and standalone editions detect compatible USB readers and inserted cards while eSemnBun is running. The Mac App Store edition also supports compatible websites in an external browser; using the built-in Browser is optional.

<GuideScreenshot src="/img/guide/macos/en/connect.png" alt="Install and connect your reader" steps={[{"x": 5, "y": 12, "text": "Open Sign in the sidebar."}, {"x": 59, "y": 26, "text": "Connect the USB reader. This empty state changes when the reader is detected."}]} />

### USB tokens in 0.2.28

Compatible native ePass2003 and SafeNet eToken IDPrime profiles, including compatible Fusion devices, can sign directly. Check the [profiles and limits](/devices/); a model name alone does not establish support. In **Sign**, choose **Card reader or USB token**, connect the token and select its exact signing certificate before continuing.

If **Phone** is selected, switch to **Card reader or USB token** for a token connected to this computer. Keep the token connected until signing finishes.

## Insert the card

The certificate is read without a PIN. Wait for the holder and expiry before starting a signature. The private signing key stays on the card.

<GuideScreenshot src="/img/guide/macos/en/empty-reader.png" alt="Insert the card" steps={[{"x": 59, "y": 26, "text": "Insert the card into the detected reader and leave it connected."}]} />

## Choose the identity and inspect its certificate

Check the name and certificate of the card selected for signing. The card shows a silhouette until you read or unlock its photo. Open **Settings → Cards & tokens → Connected devices** to inspect another card or token without changing the signer. To refresh the reader, use the control at the top right or the card’s context menu after the current operation finishes.

<GuideScreenshot src="/img/guide/macos/en/cards-current.png" alt="Open Card in the sidebar to inspect the holder and signing certificate." steps={[{"text": "Open Card in the sidebar to inspect the holder and signing certificate.", "x": 10, "y": 31}, {"text": "Expand Signing certificate to check its expiry.", "x": 63, "y": 22}]} />

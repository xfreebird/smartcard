---
title: "Manage saved cards — Linux"
sidebar_label: "Manage saved cards"
description: "Read and save a photo, manage your PIN or forget a card."
pagination_prev: "platforms/linux/setup"
pagination_next: "platforms/linux/signing"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Manage saved cards — Linux

[Platform overview](../linux.md) · [Installation and reader setup](./setup.md)

Read and save a photo, manage your PIN or forget a card.

## Your card, photo and PIN

Signing and reading your photo are separate actions. You can sign without scanning the back. Reading the photo and personal details never needs the signing PIN.

Open **Preferences → Signing → Saved cards**. Choose a card you used for signing or select **Add card** with the card in a connected reader. Check the name and certificate before you continue.

<GuideScreenshot src="/img/guide/linux/en/saved-pins.png" alt="Saved cards" caption="Saved cards" steps={[{"text": "Choose View details to unlock a saved photo.", "x": 18, "y": 28}]} />

### Add photo and details

Open the card’s photo and details. Choose the card reader to read the chip.

Scan all three lines at the bottom of the back of the card. You can also select a photo or enter the three values shown on the front. Check the document number, birth date and **document expiry**. The signing certificate can expire on a different date.

For automatic text recognition, install Tesseract 5 with English language data if prompted. Manual entry works without Tesseract.

Return the same card to the reader. Start the read, check the portrait and choose whether to save the copy. To use a paired phone instead, select the card on that phone, request its saved details and approve the transfer on the phone.

<GuideScreenshot src="/img/guide/linux/en/identity.png" alt="Photo and document details" caption="Photo and document details" steps={[{"text": "Check the document expiry against the date printed on the card.", "x": 79, "y": 74}]} />

### Save your signing PIN

With the matching card in the reader, choose **Set PIN**. Enter the existing signing PIN and unlock your system keyring if prompted. Saving it leaves the PIN on the card unchanged. The card checks the PIN when you sign.

After updating, look for your existing card first. If you see only a saved PIN or an earlier copy, insert the same card in your reader so the app can match its signing certificate. Check the holder before making changes.

### Preview or remove a card

You can unlock the saved copy without the card. Copy individual values or export the photo to a file. Set the unlock duration below the card list, or lock the details immediately when finished. The signing PIN is protected separately. To save it on this computer, insert the matching card, choose the PIN action and enter the existing signing PIN.

Deleting the saved PIN leaves the card and photo in place. Deleting the saved copy removes the photo and personal details. Removing the entire card also clears its saved PIN and associated data on this device. Signed documents and exported photos stay where you saved them.

To choose a preferred card, open its menu and set it as the default. If the system keyring is locked, unlock it before saving a PIN.

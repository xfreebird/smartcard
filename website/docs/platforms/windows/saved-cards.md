---
title: "Manage saved cards — Windows"
sidebar_label: "Manage saved cards"
description: "Read and save a photo, manage your PIN or forget a card."
pagination_prev: "platforms/windows/setup"
pagination_next: "platforms/windows/signing"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Manage saved cards — Windows

[Platform overview](../windows.md) · [Installation and reader setup](./setup.md)

Read and save a photo, manage your PIN or forget a card.

## Your card, photo and PIN

Signing and reading your photo are separate actions. You can sign without scanning the back. Reading the photo and personal details never needs the signing PIN.

Open **Settings → Saved cards**. Choose a card you used for signing or select **Add card** with the card in a connected reader. Check the name and certificate before you continue.

<GuideScreenshot src="/img/guide/windows/en/saved-cards.png" alt="Saved cards" caption="Saved cards" steps={[{"text": "Select Preview to open your saved copy.", "x": 84, "y": 31}]} />

### Add photo and details

Open the card’s photo and details. Choose the card reader to read the chip.

Scan all three lines at the bottom of the back of the card. You can also select a photo or enter the three values shown on the front. Check the document number, birth date and **document expiry**. The signing certificate can expire on a different date.

Return the same card to the reader. Start the read, check the portrait and choose whether to save the copy. To use a paired phone instead, select the card on that phone, request its saved details and approve the transfer on the phone.

<GuideScreenshot src="/img/guide/windows/en/identity.png" alt="Photo and document details" caption="Photo and document details" steps={[{"text": "Check the document expiry against the date printed on the card.", "x": 79, "y": 43}]} />

### Save your signing PIN

Choose **Save PIN** on the card and enter your current signing PIN twice. Windows Hello protects the saved PIN on this computer. Saving it leaves the PIN on the card unchanged. The card checks the PIN when you sign.

After updating, look for your existing card first. If you see only a saved PIN or an earlier copy, insert the same card in your reader so the app can match its signing certificate. Check the holder before making changes.

### Preview or remove a card

You can unlock the saved copy without the card. Copy individual values or export the photo to a file. Set the unlock duration below the card list, or lock the details immediately when finished. The signing PIN is protected separately. To save it on this computer, insert the matching card, choose the PIN action and enter the existing signing PIN.

Deleting the saved PIN leaves the card and photo in place. Deleting the saved copy removes the photo and personal details. Removing the entire card also clears its saved PIN and associated data on this device. Signed documents and exported photos stay where you saved them.

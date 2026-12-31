---
title: "Manage saved cards — Android tablet"
sidebar_label: "Manage saved cards"
description: "Read and save a photo, manage your PIN or forget a card."
pagination_prev: "platforms/android-tablet/setup"
pagination_next: "platforms/android-tablet/signing"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Manage saved cards — Android tablet

[Platform overview](../android-tablet.md) · [Get started](./setup.md)

Read and save a photo, manage your PIN or forget a card.

## Your card, photo and PIN

Signing and reading your photo are separate actions. You can sign without scanning the back. Reading the photo and personal details never needs the signing PIN.

Open **Settings → Cards and devices**. Successful signing registers the card even if you skip saving the PIN. To add a card without signing, tap **Add card** when the list is empty or **+** to add another. To complete an existing entry, choose it and open **Photo and details**.

<GuideScreenshot src="/img/guide/android-tablet/en/saved-cards.png" alt="Saved cards" caption="Saved cards" steps={[{"text": "Choose a card to see what is saved on this device.", "x": 18, "y": 16}]} />

### Read and save

Scan all three lines at the bottom of the back of the card. You can also select a photo or enter the three values shown on the front. Check the document number, birth date and **document expiry**. The signing certificate can expire on a different date.

**NFC.** Choose **Read via NFC** and hold the card still against the device. If asked to read the signing certificate, present the same card again. The certificate links this copy to the card you use for signing.

**Card reader.** Connect the reader, insert the same card and choose **Read from reader**. Leave it in place until you see the result.

Check the preview. Tap **Save card** to keep a protected copy on this device. **Close** leaves without saving. After saving, unlock the copy to view it without the physical card, copy a field or export the portrait to Files or Photos. An exported picture remains outside the app.

<GuideScreenshot src="/img/guide/android-tablet/en/identity.png" alt="Photo and document details" caption="Photo and document details" steps={[{"text": "Check the document expiry against the date printed on the card.", "x": 79, "y": 34}]} />

### Choose a card and manage the PIN

The first card with a signing certificate becomes the default. Select another registered card and choose **Set as default** to change it. **Sign** and **Browser** share the method and card selection. You still need the physical card when signing.

With a signing certificate registered, open **PIN** to save your existing signing PIN. This does not change the PIN on the card. The card checks it when you sign.

After an update, check the existing entries before adding a card again. If an older copy has no signing certificate, read the same card to link the two. A matching name alone cannot identify a card.

Deleting the saved PIN leaves the card and photo in place. Deleting the saved copy removes the photo and personal details. Removing the entire card also clears its saved PIN and associated data on this device. Signed documents and exported photos stay where you saved them.

### Saved USB token PINs

When protected storage is available, saving a native token PIN is optional and off until you choose it. The saved credential belongs to the exact token, certificate and PIN role: **User PIN** and **Signature PIN** stay separate even if their values happen to match. Choose the correct role and certificate before approving. A dedicated signature PIN signs one document per operation. Manage or remove saved token PINs on the **USB tokens** settings page, including when the token is disconnected. Removing a saved PIN leaves the token PIN unchanged.

The PIN is stored only after a successful signature. Reuse requires device authentication when available.

### Change the eID PIN

For an eligible eID in a reader connected to this device, open the selected card’s **Card options → Change PIN**. This action is also available from its settings or details. Token PIN changes are not available in eSemnBun.

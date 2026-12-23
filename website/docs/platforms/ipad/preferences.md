---
title: "Change settings — iPad"
sidebar_label: "Change settings"
description: "Manage language, appearance, saved PINs, startup and updates."
pagination_prev: "platforms/ipad/browser"
pagination_next: "platforms/ipad/automation"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Change settings — iPad

[Platform overview](../ipad.md) · [Installation and reader setup](./setup.md)

Manage language, appearance, saved PINs, startup and updates.

## Change language, appearance and privacy preferences

In **Settings**, Demo mode uses fictional data and produces no valid signatures. Turn it off to read your own card.

Choose Romanian, English, Russian or the system language, and Light, Dark or System appearance. About shows the installed version and support links.

In **Settings → Signing**, the card icon beside **Default method** shows that iPad uses a **Card reader**. **Sign** and **Browser** share the same card selection.

To change the card marked **Default**, open **Saved cards** under **Signing**. Select a card with a registered signing certificate and tap **Set as default**.

In **Settings → Stamp**, turn on **Show stamp when signing on websites** to choose the stamp position when a website requests a supported PDF signature. Website signing always uses the standard reason.

<GuideScreenshot src="/img/guide/ipad/en/cards-current.png" alt="Card settings in an earlier version of eSemnBun." caption="Card settings in an earlier version of eSemnBun." steps={[{"text": "In the current app, open Saved cards under Signing to choose your default card.", "x": 15, "y": 25}]} />

<GuideScreenshot src="/img/guide/ipad/en/saved-cards.png" alt="Saved cards in an earlier version of eSemnBun." caption="Saved cards in an earlier version of eSemnBun." steps={[{"text": "To find Forget card in the current version, open the card in Saved cards.", "x": 78, "y": 38}]} />

### Read a card and save its photo

A successful signature adds the card to **Settings → Signing → Saved cards**, even if you choose not to save the PIN. Have your card ready to read its photo for the first time. You won’t need its signing PIN.

1. In **Saved cards**, tap **Read card** or the plus button. Connect a compatible card reader and insert your card.
2. Scan all three lines on the back of the card, choose a photo of the back or enter the document number, birth date and expiry date manually. Check the three values against the card.
3. Make sure the same card is in the reader. Tap **Read from reader** and leave the card in place until the scan finishes.
4. Review the photo and details. Choose **Save photo and details** if you want a protected copy on this device. The card appears in **Saved cards** even if the app couldn’t read its signing certificate.

### Manage a saved card

Open **Saved cards** and tap the card you want. If two names match, check the card reference. The **PIN** row shows whether you’ve saved a PIN. If a **Signing certificate** is available, expand it to check its expiry.

Under **Photo and details**, tap **Read card** if you haven’t saved a copy yet. If you have a copy, tap **Unlock** and authenticate on your device to open it without the card. If it’s already open, tap **View**.

After an update, your saved cards appear here automatically. You can unlock a photo even without a signing certificate. If you want to add the certificate, open that card, tap **Link to card** and read the same card again. If the copy is already unlocked, the app can fill in the three printed values so you can skip scanning the back. You won’t need the signing PIN.

- **Delete saved PIN** keeps the card and its photo. It does not change the PIN on the card or unblock it.
- **Delete saved copy** in the photo viewer removes just the photo and document details.
- **Forget card** removes this card, its saved PIN and linked copies from this device. **Your signed documents stay where you saved them.**

---
title: "Change settings — iPhone"
sidebar_label: "Change settings"
description: "Manage language, appearance, saved PINs, startup and updates."
pagination_prev: "platforms/ios/browser"
pagination_next: "platforms/ios/automation"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Change settings — iPhone

[Platform overview](../ios.md) · [Get started](./setup.md)

Manage language, appearance, saved PINs, startup and updates.

## Change language, appearance and privacy preferences

In **Settings**, Demo mode uses fictional data and produces no valid signatures. Turn it off to read your own card.

Choose Romanian, English, Russian or the system language, and Light, Dark or System appearance. About shows the installed version and support links.

In **Settings → Signing**, the icon beside **Default method** shows what’s selected. Waves mean **NFC** and a card means **Card reader**. Tap the row to switch if both are available. Changing the method in **Sign** or **Browser** updates both.

To change the card marked **Default**, open **Saved cards** under **Signing**. Select a card with a registered signing certificate and tap **Set as default**.

In **Settings → Stamp**, turn on **Show stamp when signing on websites** to choose the stamp position when a website requests a supported PDF signature. Website signing always uses the standard reason.

<GuideScreenshot src="/img/guide/iphone/en/cards-current.png" alt="Card settings in an earlier version of eSemnBun." caption="Card settings in an earlier version of eSemnBun." steps={[{"text": "In the current app, open Saved cards under Signing to choose your default card.", "x": 29, "y": 34}]} />

<GuideScreenshot src="/img/guide/iphone/en/saved-cards.png" alt="Saved cards in an earlier version of eSemnBun." caption="Saved cards in an earlier version of eSemnBun." steps={[{"text": "To find Forget card in the current version, open the card in Saved cards.", "x": 80, "y": 30}]} />

### Read a card and save its photo

Signing successfully adds the card to **Settings → Signing → Saved cards** even if you leave the PIN unsaved. You can also add the card by reading its photo and details. This read requires no signing PIN.

1. In **Saved cards**, tap **Read card** or **+**. Choose **NFC** or **Card reader**.
2. Scan all three lines on the back of the card, choose a photo of the back or enter the document number, birth date and expiry date manually. Check the three values against the card.
3. For NFC, tap **Read via NFC** and hold the card against the top of the iPhone until the scan finishes. With a reader, insert the same card and tap **Read from reader**.
4. Review the photo and details. During the same read, eSemnBun automatically checks whether the public signing certificate matches the document.
5. In the preview, tap **Save card** to keep the photo and details on this iPhone, linked to the signing card if there’s a match. Tap **Close** to leave without saving. Both buttons stay visible as you scroll.
6. Buttons to copy individual values and export the photo appear on this screen only after the card is saved. **Save PIN** also appears if the signing certificate matches and you haven’t already saved the PIN.

When you switch apps, eSemnBun keeps the fields you entered or scanned and the photo and details from a completed read in memory. Closing the card screen or losing access to protected data on your iPhone clears this draft. To reopen a saved copy after switching apps, authenticate again.

### Save the signing PIN

Saving the PIN is optional. For a registered signing card, open **Settings → Signing → Saved cards**, select the card and tap **Save PIN**. You don’t need a photo to manage the PIN or sign.

Enter the card’s existing signing PIN twice (4–8 digits). Keychain stores it only on this iPhone for use with both NFC and a card reader. The card checks the PIN only when you sign.

### Manage a saved card

You can save several cards. A saved photo alone can’t be used to sign.

Open **Saved cards** and tap the card you want. If two names match, check the card reference. The **PIN** row shows whether you’ve saved a PIN. If a **Signing certificate** is available, expand it to check its expiry.

Under **Photo and details**, tap **Read card** if you haven’t saved a copy yet. If you have a copy, tap **Unlock** and authenticate on your device to open it without the card. If it’s already open, tap **View**.

After an update, your saved cards appear here automatically. If a saved copy has no signing certificate, select its entry in **Saved cards** and tap **Link to card**. Read the same card again using NFC or a connected card reader. If the copy is unlocked, eSemnBun can fill in the three printed values so you can skip scanning the back. No signing PIN is needed.

- **Delete saved PIN** keeps the card and its photo. It does not change the PIN on the card or unblock it.
- **Delete saved copy** in the photo viewer removes just the photo and document details.
- **Forget card** removes this card, its saved PIN and linked copies from this device. **Your signed documents stay where you saved them.**

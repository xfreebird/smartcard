---
title: "Manage saved cards — Mac"
sidebar_label: "Manage saved cards"
description: "Read and save a photo, manage your PIN or forget a card."
pagination_prev: "platforms/macos/setup"
pagination_next: "platforms/macos/signing"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Manage saved cards — Mac

[Platform overview](../macos.md) · [Installation and reader setup](./setup.md)

Read and save a photo, manage your PIN or forget a card.

## Your card, photo and PIN

Signing and reading your photo are separate actions. You can sign without scanning the back. Reading the photo and personal details never needs the signing PIN.

<GuideScreenshot src="/img/guide/macos/en/saved-cards.png" alt="Saved cards" caption="Saved cards" steps={[{"text": "Choose Preview to unlock the saved photo and details.", "x": 77, "y": 35}]} />

### Add a card or its photo and details

After you sign successfully with a reader connected to this Mac, the card appears in **Settings → Cards & tokens → Saved ID cards** even if you leave the PIN unsaved. Signing with a phone doesn’t add the card automatically on the Mac.

Click **Add ID card** to register a card without signing. If the card is already listed and needs a photo, expand it and click **Add details**. Both let you choose **Card reader** or **Phone**. This changes the signing method throughout the app. Neither action requires a signing PIN.

**Card reader**

1. Insert the card, select its reader if several are connected and click **Read card** to open the scanner.
2. Show the back of the card to the camera, choose a photo of it or enter the document number, birth date and expiry date. Check all three values.
3. Put the same card back in the reader if you removed it. Click **Read card** again and leave the card in place until the photo appears.

**Phone**

1. Keep eSemnBun open on the paired phone. Wait for the connection and check the card selected on the phone. The Mac uses the signing certificate sent over that live connection.
2. To register a new card, click **Add ID card**. The Mac saves only its signing certificate and closes the window. The photo and PIN stay on the phone.
3. To see the photo afterwards, expand that card in **Saved ID cards**. If the Mac already has a copy, choose **Preview** and unlock it. Otherwise, click **Add details** and choose **Phone**.
4. To request the saved copy from your iPhone, choose **Get details from iPhone**. On your iPhone, check the Mac’s name, approve the transfer and authenticate.

If you read the chip or received a copy from an iPhone, review the result. Choose **Save photo and details** only if you want a protected copy in Keychain on this Mac.

### Manage a saved card

Expand a card under **On this Mac**. Check the card reference and, if available, expand **Signing certificate** to check its expiry. Opening this entry keeps your current signer selected.

- In **Photo and details**, click **Preview** to open your saved copy without reading the chip. Use Touch ID or your Mac password when prompted. This works without the card, even if the app only shows a card reference.
- For a fresh read, insert the same card, open its details on the **Card** tab and choose **Read from chip**. The app can reuse the document number, birth date and expiry date from the unlocked copy, so you can skip scanning the back.
- To save a **Signing PIN** on this Mac, open **Settings → Cards & tokens → Connected devices**, select the matching card and click **Save PIN**. Enter it twice. When signing with **Phone**, the PIN stays on the phone.

Click the **…** next to the card name to open **Card options**. Choose what to remove and confirm.

- **Delete saved PIN** keeps the card and its other saved details.
- **Delete saved copy** removes the photo and document details, including any fields previously saved separately for chip reads.
- **Delete saved details** appears if you saved only the three fields for chip reads. You can still use them to read the same card until you delete them.
- **Forget card** removes the card and all its saved data from this Mac. **Your signed documents and exported files stay where you saved them.**

If you have several saved PINs, **Delete all PINs** appears below the list.

### Choose when to unlock again

At the bottom of **Settings → Cards & tokens → Saved ID cards**, set **Keep details unlocked** to **Ask every time**, 1, 5, 15, 30 or 60 minutes, or **Until Mac locks**. The default is 15 minutes from each card’s first unlock. Reopening the copy doesn’t restart the timer. **Lock now** locks all saved copies. This setting never unlocks a signing PIN.

<GuideScreenshot src="/img/guide/macos/en/identity.png" alt="Photo and document details" caption="Photo and document details" steps={[{"text": "Check the document expiry against the date printed on the card.", "x": 79, "y": 51}]} />

### Saved USB token PINs

When protected storage is available, saving a native token PIN is optional and off until you choose it. The saved credential belongs to the exact token, certificate and PIN role: **User PIN** and **Signature PIN** stay separate even if their values happen to match. Choose the correct role and certificate before approving. A dedicated signature PIN signs one document per operation. Manage or remove saved token PINs on the **USB tokens** settings page, including when the token is disconnected. Removing a saved PIN leaves the token PIN unchanged.

Open **Settings → Cards & tokens → Connected devices** to save a PIN from a connected token’s details, or save it after successful signing. A manually saved PIN is marked unverified until the token accepts it in a successful signature. Reuse requires device authentication.

### Installed-client PINs

Where protected storage is available, desktop installed-client prompts also offer a choice to save the PIN. It is stored only after a successful operation with a verified signature. These entries stay separate from native token PINs and roles. Reuse does not bypass request approval or protected retrieval. The SAC MPass candidate remains release-gated and has its own entry; every sign-in still needs fresh consent and protected retrieval.

### Change the eID PIN

For an eligible eID in a reader connected to this device, open the selected card’s **Card options → Change PIN**. This action is also available from its settings or details. Token PIN changes are not available in eSemnBun.

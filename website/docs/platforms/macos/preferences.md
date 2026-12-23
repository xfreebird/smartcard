---
title: "Change settings — Mac"
sidebar_label: "Change settings"
description: "Manage language, appearance, saved PINs, startup and updates."
pagination_prev: "platforms/macos/browser"
pagination_next: "platforms/macos/automation"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Change settings — Mac

[Platform overview](../macos.md) · [Installation and reader setup](./setup.md)

Manage language, appearance, saved PINs, startup and updates.

## Set language, appearance and system discovery

Open **Settings → General** for Demo mode, language and appearance. Turn off Demo mode before reading your own card.

For Spotlight/Siri discovery, enable Find signed documents in Siri and Spotlight. Only readable app-owned signed PDF/XML filenames and dates are exposed. Document bodies, certificate identities and PINs are not indexed. In standalone macOS this excludes arbitrary files beside your originals; only eligible app-owned imports qualify. Disable discovery to remove this index.

<GuideScreenshot src="/img/guide/macos/en/settings.png" alt="Choose the interface language." steps={[{"text": "Choose the interface language.", "x": 87, "y": 61}, {"text": "Choose an appearance.", "x": 88, "y": 69}, {"text": "Enable signed-document discovery for Siri and Spotlight if desired.", "x": 86, "y": 85}]} />

### Read a card and save its photo

A successful signature adds the card to **Settings → Saved cards**, even if you leave the PIN unsaved. To add a card without signing, connect a compatible reader. Reading a photo doesn’t require a signing PIN.

1. In **Saved cards**, click **Add card** at the top. Insert the card and select its reader if several are connected.
2. Show the back of the card to the camera, choose a photo of it or enter the document number, birth date and expiry date. Check all three values.
3. Put the same card back in the reader if you removed it. Click **Read card** and leave it in place. After checking the result, choose **Save photo and details** if you want a protected copy on this Mac.

### Manage a saved card

Expand a card under **On this Mac**. Check the card reference and, if available, expand **Signing certificate** to check its expiry. Opening this entry keeps your current signer selected.

- In **Photo and details**, click **Preview** to open your saved copy without reading the chip. Use Touch ID or your Mac password when prompted. This works without the card, even if the app only shows a card reference.
- For a fresh read, insert the same card, open its details on the **Card** tab and choose **Read from chip**. The app can reuse the document number, birth date and expiry date from the unlocked copy, so you can skip scanning the back.
- If you haven’t saved a copy, click **Add details** and insert the matching card.
- To save a **Signing PIN**, insert the matching card, click **Save PIN** and enter it twice.

Click the **…** next to the card name to open **Card options**. Choose what to remove and confirm.

- **Delete saved PIN** keeps the card and its other saved details.
- **Delete saved copy** removes the photo and document details, including any fields previously saved separately for chip reads.
- **Delete saved details** appears if you saved only the three fields for chip reads. You can still use them to read the same card until you delete them.
- **Forget card** removes the card and all its saved data from this Mac. **Your signed documents and exported files stay where you saved them.**

If you have several saved PINs, **Delete all PINs** appears below the list.

### Choose when to unlock again

At the bottom of **Settings → Saved cards**, set **Keep details unlocked** to **Ask every time**, 1, 5, 15, 30 or 60 minutes, or **Until Mac locks**. The default is 15 minutes from each card’s first unlock. Reopening the copy doesn’t restart the timer. **Lock now** locks all saved copies. This setting never unlocks a signing PIN.

<GuideScreenshot src="/img/guide/macos/en/saved-cards.png" alt="Saved cards in an earlier version of eSemnBun." caption="Saved cards in an earlier version of eSemnBun." steps={[{"text": "To find Forget card in the current version, open the card in Saved cards.", "x": 86, "y": 28}]} />

## Menu bar, startup, updates and help

1. Click the menu-bar eSemnBun icon to reopen the main window, Settings or About. Closing a window can leave the app running; choose **Quit** to end it.
2. In **Settings → General**, scroll to startup settings. Choose **Start at sign-in** if desired. If macOS asks for approval, use **System Settings → General → Login Items**.
3. Enable **Open the app when a reader or card is inserted** at first launch or in **Settings → General**, and approve the background item in System Settings if macOS asks. A separate helper then opens eSemnBun on insertion, even after Quit. This works in both the Mac App Store and standalone editions.
4. In standalone installations, use **Check for updates** and install the newer DMG. App Store copies update through the App Store. Keep the same distribution when updating.
5. Use **About eSemnBun** to find the installed version; use Help or the [support page](/support) with app/macOS version, reader/adapter model and reproduction steps. Never send a PIN.

<GuideScreenshot src="/img/guide/macos/en/onboarding.png" alt="Choose whether to start at sign-in or open eSemnBun when a reader or card is inserted. You can change either setting later." steps={[{"text": "Choose whether to start at sign-in or open eSemnBun when a reader or card is inserted. You can change either setting later.", "x": 37, "y": 55}]} />

<GuideScreenshot src="/img/guide/macos/en/menu-bar.png" alt="Open eSemnBun from the menu bar to check the current card and access recent documents." steps={[{"text": "Open eSemnBun from the menu bar to check the current card and access recent documents.", "x": 23, "y": 54}]} />

Normal Demo mode is an intentional Settings option with fictional data and a visible notice; it cannot produce valid electronic signatures.

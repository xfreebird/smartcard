---
title: "Change settings — Mac"
sidebar_label: "Change settings"
description: "Choose how to sign, customize your stamp and find diagnostics."
pagination_prev: "platforms/macos/browser"
pagination_next: "platforms/macos/automation"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Change settings — Mac

[Platform overview](../macos.md) · [Installation and reader setup](./setup.md)

Choose how to sign, customize your stamp and find diagnostics.

## Set language, appearance and system discovery

In **Settings → General**, turn on **Demo mode** and confirm to try fictional cards and sample documents. The results are simulations and do not count as valid signatures. Turn it off before signing with your own card. You can also change the app language and appearance here.

Open **Settings → Cards & tokens**. Choose **Connected devices** to view a card or token, save its PIN or pair a phone. **USB tokens** manages token support and saved token PINs. **Saved ID cards** contains the ID cards stored on this Mac; use **Add ID card** to register one.

In **Settings → Stamp**, you can also turn on **Show stamp when signing on websites**. Websites use the standard signing reason.

For Spotlight/Siri discovery, enable Find signed documents in Siri and Spotlight. Only readable app-owned signed PDF/XML filenames and dates are exposed. Document bodies, certificate identities and PINs are not indexed. In standalone macOS this excludes arbitrary files beside your originals; only eligible app-owned imports qualify. Disable discovery to remove this index.

<GuideScreenshot src="/img/guide/macos/en/settings.png" alt="General settings" caption="Earlier General settings layout" steps={[{"text": "Choose the language and appearance in General.", "x": 92, "y": 34.6}]} />

Select a card in [**Settings → Cards & tokens → Saved ID cards**](../macos/saved-cards.md) to review its certificate, add a photo or manage its saved details. To view a connected card or token, save a PIN or pair a phone, open **Connected devices** in the same tab.

### Use a custom stamp

Open the **Stamp** section of settings. Choose the coat of arms, no picture or a custom image. Select a PNG, JPEG or simple SVG and check the preview. Set the signing reason and choose whether the app name appears. Website requests use the standard reason.

<GuideScreenshot src="/img/guide/macos/en/stamp-settings.png" alt="Stamp settings" caption="Stamp settings" steps={[{"text": "Check the picture in the preview.", "x": 74, "y": 48}]} />

### Check a reader

In **Diagnostics**, use the device report to check a reader or token without entering a PIN. The report identifies devices; signing still requires a supported profile and eligible certificate. Review the report before sharing it.

For an intermittent problem, turn on **Diagnostic log** in the same section, reproduce the issue once and switch logging off. Review the log before you share it. You can delete it here too.

<GuideScreenshot src="/img/guide/macos/en/diagnostics.png" alt="Diagnostics in General settings" caption="Diagnostics in General settings" steps={[{"text": "Use the device report to check a reader.", "x": 23, "y": 87}]} />

### USB tokens in 0.2.28

Open **Settings → Cards & tokens → USB tokens**. The stable **USB tokens** switch controls native profiles independently of optional installed clients. It starts on for a new installation and preserves an earlier explicit off choice after an update. Native ePass2003 and IDPrime do not require the experimental switch.

On supported desktop editions, **Installed client software** contains separate experimental opt-ins for the original SafeNet Java profile and ACS CryptoMate64. Compatible client software must already be installed. Where protected storage is available, these paths offer a choice to save the PIN. It is stored only after a successful operation with a verified signature. Saved client PINs stay separate from native token PINs and roles.

## Menu bar, startup, updates and help

1. Click the menu-bar eSemnBun icon to reopen the main window, Settings or About. Closing a window can leave the app running; choose **Quit** to end it.
2. In **Settings → General**, scroll to startup settings. Choose **Start at sign-in** if desired. If macOS asks for approval, use **System Settings → General → Login Items**.
3. Enable **Open the app when a reader or card is inserted** at first launch or in **Settings → General**, and approve the background item in System Settings if macOS asks. A separate helper then opens eSemnBun on insertion, even after Quit. This works in both the Mac App Store and standalone editions.
4. In standalone installations, use **Check for updates** and install the newer DMG. App Store copies update through the App Store. Keep the same distribution when updating.
5. Use **About eSemnBun** to find the installed version; use Help or the [support page](/support) with app/macOS version, reader/adapter model and reproduction steps. Never send a PIN.

<GuideScreenshot src="/img/guide/macos/en/onboarding.png" alt="Choose whether to start at sign-in or open eSemnBun when a reader or card is inserted. You can change either setting later." steps={[{"text": "Choose whether to start at sign-in or open eSemnBun when a reader or card is inserted. You can change either setting later.", "x": 37, "y": 51}]} />

<GuideScreenshot src="/img/guide/macos/en/menu-bar.png" alt="Open eSemnBun from the menu bar to check the current card and access recent documents." steps={[{"text": "Check the card in the menu bar and choose Sign or Verify.", "x": 23, "y": 56}]} />

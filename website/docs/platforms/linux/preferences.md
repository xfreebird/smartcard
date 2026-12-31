---
title: "Change settings — Linux"
sidebar_label: "Change settings"
description: "Choose how to sign, customize your stamp and find diagnostics."
pagination_prev: "platforms/linux/browser"
pagination_next: "platforms/linux/approval"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Change settings — Linux

[Platform overview](../linux.md) · [Installation and reader setup](./setup.md)

Choose how to sign, customize your stamp and find diagnostics.

## Choose language and appearance

Select a card in [**Preferences → Cards and devices**](../linux/saved-cards.md) to review its certificate, add a photo or manage the stored PIN. You can skip the photo and sign right away.

In **Preferences → General**, turn on **Demo mode** and confirm to try fictional cards and sample documents. The results are simulations and do not count as valid signatures. Return to the original window to sign with your own card.

<GuideScreenshot src="/img/guide/linux/en/settings-current.png" alt="Signing settings" caption="Signing settings" steps={[{"text": "Choose the signing method and open Saved cards.", "x": 24, "y": 47}]} />

### Use a custom stamp

Open the **Stamp** section of settings. Choose the coat of arms, no picture or a custom image. Select a PNG, JPEG or simple SVG and check the preview. Set the signing reason and choose whether the app name appears. Website requests use the standard reason.

<GuideScreenshot src="/img/guide/linux/en/stamp-settings.png" alt="Stamp settings" caption="Stamp settings" steps={[{"text": "Use Picture to choose your artwork.", "x": 74, "y": 40}]} />

### Check a reader

In **Diagnostics**, use the device report to check a reader or token without entering a PIN. The report identifies devices; signing still requires a supported profile and eligible certificate. Review the report before sharing it.

For an intermittent problem, turn on **Diagnostic log** in the same section, reproduce the issue once and switch logging off. Review the log before you share it. You can delete it here too.

## Manage saved PINs and website access

Unlock the system keyring when asked. Save a PIN only on your own account. For website signing, check the browser connection in Preferences and keep the app running.

<GuideScreenshot src="/img/guide/linux/en/settings.png" alt="Preferences" caption="Preferences" steps={[{"text": "Open the device report under Diagnostics.", "x": 16, "y": 46}]} />

### USB tokens in 0.2.28

Open **Preferences → Cards and devices → USB tokens**. The stable **USB tokens** switch controls native profiles independently of optional installed clients. It starts on for a new installation and preserves an earlier explicit off choice after an update. Native ePass2003 and IDPrime do not require the experimental switch.

On supported desktop editions, **Installed client software** contains separate experimental opt-ins for the original SafeNet Java profile and ACS CryptoMate64. Compatible client software must already be installed. Where protected storage is available, these paths offer a choice to save the PIN. It is stored only after a successful operation with a verified signature. Saved client PINs stay separate from native token PINs and roles.

## Keep the app available in the background

Scroll lower in Preferences for background and startup options. Run in background keeps the browser connection available after closing the window. Start at sign-in launches background detection. Show the app on card insertion works while the app is already running in the background; it is not a separate always-on reader service.

<GuideScreenshot src="/img/guide/linux/en/background.png" alt="Keep the app available in the background" steps={[{"text": "Choose background operation and startup if required.", "x": 68, "y": 42}, {"text": "Choose whether insertion should open the running app.", "x": 68, "y": 61}]} />

## Find the version and update safely

Open the application menu → About eSemnBun to find the installed version and website. Use the application’s Check for updates command when available, or your original package channel. Install a compatible replacement package; the update check does not silently replace your app. Include app/OS versions and the reader model in support requests, never your PIN.

<GuideScreenshot src="/img/guide/linux/en/about.png" alt="Find the version and update safely" steps={[{"text": "Open About eSemnBun.", "x": 58, "y": 49}, {"text": "Read the version and website before requesting support.", "x": 50, "y": 56}]} />

## Open help and application commands

The application menu contains Preferences, About, Check for Updates and Quit. Open [troubleshooting](/docs/troubleshooting) for online help. Closing the window may leave the app running when background mode is enabled; choose Quit to end it. For terminal automation continue with the Linux CLI guide.

<GuideScreenshot src="/img/guide/linux/en/menu.png" alt="Open help and application commands" steps={[{"text": "Open the application menu.", "x": 89, "y": 3}, {"text": "Choose the intended Preferences, Help, update or Quit action.", "x": 89, "y": 14}]} />

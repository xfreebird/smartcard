---
title: "Change settings — Windows"
sidebar_label: "Change settings"
description: "Choose how to sign, customize your stamp and find diagnostics."
pagination_prev: "platforms/windows/documents"
pagination_next: "platforms/windows/browser"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Change settings — Windows

[Platform overview](../windows.md) · [Installation and reader setup](./setup.md)

Choose how to sign, customize your stamp and find diagnostics.

## Settings, PINs, and tray controls

Select a card in [**Settings → Saved cards**](../windows/saved-cards.md) to review its certificate, add a photo or manage the stored PIN. You can skip the photo and sign right away.

The tray icon gives access to the app and its actions. Closing the main window can leave eSemnBun running; use **Quit** when you intend to stop it. In Settings, configure whether to open at sign-in or when a reader/card is inserted. Enable the relevant option first, then reconnect the reader to check the behavior.

In **Settings**, turn on **Demo mode** and confirm to try fictional cards and sample documents. The results are simulations and do not count as valid signatures. Turn it off before signing with your own card. Open **About** for the installed version and website.

### Adjust language and appearance

<GuideScreenshot src="/img/guide/windows/en/settings-current.png" alt="Signing settings" caption="Signing settings" steps={[{"text": "Open Saved cards in Settings to manage your cards.", "x": 24, "y": 28}]} />

### Browser connection and local requests

<GuideScreenshot src="/img/guide/windows/en/lower.png" alt="Browser connection and local requests" steps={[{"x": 24.631, "y": 18, "text": "Enable Browser connection for the intended website on this computer."}, {"text": "To add a website stamp, open Stamp in Settings and enable the option for website signing."}]} />

### Find your installed version

<GuideScreenshot src="/img/guide/windows/en/about.png" alt="Find your installed version" steps={[{"x": 61.162, "y": 32, "text": "Open About in Settings and note the installed app version when reporting a problem."}]} />

### Use a custom stamp

Open the **Stamp** section of settings. Choose the coat of arms, no picture or a custom image. Select a PNG, JPEG or simple SVG and check the preview. Set the signing reason and choose whether the app name appears. Website requests use the standard reason.

<GuideScreenshot src="/img/guide/windows/en/stamp-settings.png" alt="Stamp settings" caption="Stamp settings" steps={[{"text": "Choose the image to show beside the stamp text.", "x": 74, "y": 36}]} />

### Check a reader

In **Diagnostics**, use the device report to check a reader without entering a PIN. Experimental USB token recognition helps identify devices. Detecting a token does not enable signing with it. Review the report before sharing it.

For an intermittent problem, turn on **Diagnostic log** in the same section, reproduce the issue once and switch logging off. Review the log before you share it. You can delete it here too.

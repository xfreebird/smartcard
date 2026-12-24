---
title: "Change settings — Android tablet"
sidebar_label: "Change settings"
description: "Choose how to sign, customize your stamp and find diagnostics."
pagination_prev: "platforms/android-tablet/browser"
pagination_next: "platforms/android-tablet/help"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Change settings — Android tablet

[Platform overview](../android-tablet.md) · [Get started](./setup.md)

Choose how to sign, customize your stamp and find diagnostics.

## Language, appearance, demo, and support

Select a card in [**Settings → Signing → Saved cards**](../android-tablet/saved-cards.md) to review its certificate, add a photo or manage the stored PIN. You can skip the photo and sign right away.

The icon next to **Default method** shows waves for NFC and a card for the reader. Tap it to change the method. **Sign** and **Browser** use the same choice. Change the default card in **Saved cards**.

<GuideScreenshot src="/img/guide/android-tablet/en/cards-current.png" alt="Signing settings" caption="Signing settings" steps={[{"text": "Find saved cards under Signing.", "x": 17, "y": 26}]} />

Change language and appearance in Settings. In **Settings**, turn on **Demo mode** and confirm to try fictional cards and sample documents. The results are simulations and do not count as valid signatures. Turn it off before signing with your own card.

### Use a custom stamp

Open the **Stamp** section of settings. Choose the coat of arms, no picture or a custom image. Select a PNG, JPEG or simple SVG and check the preview. Set the signing reason and choose whether the app name appears. Website requests use the standard reason.

### Check a reader

In **Diagnostics**, use the device report to check a reader without entering a PIN. Experimental USB token recognition helps identify devices. Detecting a token does not enable signing with it. Review the report before sharing it.

For an intermittent problem, turn on **Diagnostic log** in the same section, reproduce the issue once and switch logging off. Review the log before you share it. You can delete it here too.

<GuideScreenshot src="/img/guide/android-tablet/en/settings.png" alt="Diagnostics and help" caption="Diagnostics and help" steps={[{"text": "Review the diagnostic options.", "x": 19, "y": 69}]} />

---
title: "Change settings — iPhone"
sidebar_label: "Change settings"
description: "Choose how to sign, customize your stamp and find diagnostics."
pagination_prev: "platforms/ios/browser"
pagination_next: "platforms/ios/automation"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Change settings — iPhone

[Platform overview](../ios.md) · [Get started](./setup.md)

Choose how to sign, customize your stamp and find diagnostics.

## Change language, appearance and privacy preferences

Select a card in [**Settings → Cards and devices**](../ios/saved-cards.md) to review its certificate, add a photo or manage the stored PIN. You can skip the photo and sign right away.

The icon next to **Default method** shows waves for NFC and a card for the reader. Tap it to change the method. **Sign** and **Browser** use the same choice. Change the default card in **Saved cards**.

<GuideScreenshot src="/img/guide/iphone/en/settings.png" alt="Signing settings" caption="Signing settings" steps={[{"text": "Find saved cards under Signing.", "x": 17, "y": 35}]} />

Change language and appearance in Settings. In **Settings**, turn on **Demo mode** and confirm to try fictional cards and sample documents. The results are simulations and do not count as valid signatures. Turn it off before signing with your own card.

### Use a custom stamp

Open the **Stamp** section of settings. Choose the coat of arms, no picture or a custom image. Select a PNG, JPEG or simple SVG and check the preview. Set the signing reason and choose whether the app name appears. Website requests use the standard reason.

### Check a reader

In **Diagnostics**, use the device report to check a reader or token without entering a PIN. The report identifies devices; signing still requires a supported profile and eligible certificate. Review the report before sharing it.

For an intermittent problem, turn on **Diagnostic log** in the same section, reproduce the issue once and switch logging off. Review the log before you share it. You can delete it here too.

### USB tokens in 0.2.28

Open **Settings → Cards and devices → USB tokens**. The stable **USB tokens** switch controls native profiles independently of optional installed clients. It starts on for a new installation and preserves an earlier explicit off choice after an update. Native ePass2003 and IDPrime do not require the experimental switch.

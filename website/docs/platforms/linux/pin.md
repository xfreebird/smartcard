---
title: "Save or change your PIN — Linux"
sidebar_label: "Save or change your PIN"
sidebar_position: 8
description: "Sign without typing the PIN each time, or change the PIN of your card or token."
pagination_prev: "platforms/linux/browser"
pagination_next: "platforms/linux/saved-cards"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';
import GuideAnimation from '@site/src/components/GuideAnimation';

# Save or change your PIN

Sign without typing the PIN each time, or change the PIN of your card or token.

<div className="guide-needs">

**You need**

- Your current PIN

</div>

<GuideAnimation src="/img/guide/linux/en/pin.gif" alt="Sign without typing the PIN each time, or change the PIN of your card or token." />

## Save the PIN on this device
When you sign, turn on **Remember PIN** before you confirm. Next time, you only confirm the signature. Your PIN stays in the keyring of your Linux account, so lock the computer when you leave it.

<GuideScreenshot src="/img/guide/linux/en/pin.png" alt="Save the PIN on this device" steps={[{"x": 36.9, "y": 59.2, "w": 26.2, "h": 8.7, "text": "Keep the PIN on this device, protected."}]} />

Saving a PIN here does not change it on the card. You can delete it at any time from [your saved cards](./saved-cards.md) or the USB token settings.

## Change the PIN
Connect the card or token, open its **⋯** menu and choose to change the PIN.

<GuideScreenshot src="/img/guide/linux/en/pin-change.png" alt="Change the PIN" steps={[{"x": 34, "y": 42.1, "w": 32.2, "h": 6.3, "text": "Type the PIN you use now."}, {"x": 34, "y": 48.6, "w": 32.2, "h": 6.2, "text": "Type the new PIN, then repeat it."}, {"x": 47.9, "y": 78.8, "w": 18.4, "h": 6.6, "text": "Confirm, and leave the card or token connected until it is done."}]} />

<GuideScreenshot src="/img/guide/linux/en/pin-changed.png" alt="Change the PIN" steps={[]} />

| Device | New PIN |
| --- | --- |
| Identity card | Exactly 8 digits |
| ePass2003 or SafeNet token | 8 to 16 digits |

If the PIN was saved here, eSemnBun deletes the old one. Save the new one when it offers to.

## Forgot the PIN, or is it blocked?
eSemnBun cannot unblock a PIN. Do not guess: each wrong attempt brings you closer to a blocked card.
- **Identity card:** go to the public services centre that issues identity cards.
- **USB token:** contact the company that issued it.

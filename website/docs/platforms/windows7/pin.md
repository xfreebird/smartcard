---
title: "Save or change your PIN — Windows 7, 8 and 8.1"
sidebar_label: "Save or change your PIN"
sidebar_position: 8
description: "Sign without typing the PIN each time, or change the PIN of your card or token."
pagination_prev: "platforms/windows7/browser"
pagination_next: "platforms/windows7/saved-cards"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';
import GuideAnimation from '@site/src/components/GuideAnimation';

# Save or change your PIN

Sign without typing the PIN each time, or change the PIN of your card or token.

<div className="guide-needs">

**You need**

- Your current PIN

</div>

<GuideAnimation src="/img/guide/windows7/en/pin.gif" alt="Sign without typing the PIN each time, or change the PIN of your card or token." />

## Save the PIN on this device
When you sign, tick the option that saves the PIN for your Windows account. Next time, choose the saved PIN and confirm with your fingerprint. Without a fingerprint reader, you can allow the use of the saved PIN through your Windows account only. In that case, lock the computer when you leave it.

<GuideScreenshot src="/img/guide/windows7/en/pin.png" alt="Save the PIN on this device" steps={[{"x": 4.4, "y": 70.5, "w": 75.0, "h": 4.8, "text": "Keep the PIN on this device, protected."}]} />

Saving a PIN here does not change it on the card. You can delete it at any time from [your saved cards](./saved-cards.md) or the USB token settings.

## Change the PIN
Connect the card or token, open its **⋯** menu and choose to change the PIN.

<GuideScreenshot src="/img/guide/windows7/en/pin-change.png" alt="Change the PIN" steps={[{"x": 4.4, "y": 26.8, "w": 91.0, "h": 9.3, "text": "Type the PIN you use now."}, {"x": 4.4, "y": 39.1, "w": 91.0, "h": 9.3, "text": "Type the new PIN, then repeat it."}, {"x": 74.6, "y": 89.6, "w": 21.0, "h": 6.5, "text": "Confirm, and leave the card or token connected until it is done."}]} />

<GuideScreenshot src="/img/guide/windows7/en/pin-changed.png" alt="Change the PIN" steps={[]} />

| Device | New PIN |
| --- | --- |
| Identity card | Exactly 8 digits |
| ePass2003 or SafeNet token | 8 to 16 digits |

If the PIN was saved here, eSemnBun deletes the old one. Save the new one when it offers to.

## Forgot the PIN, or is it blocked?
eSemnBun cannot unblock a PIN. Do not guess: each wrong attempt brings you closer to a blocked card.
- **Identity card:** go to the public services centre that issues identity cards.
- **USB token:** contact the company that issued it.

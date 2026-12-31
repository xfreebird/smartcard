---
title: "Save or change your PIN — iPhone"
sidebar_label: "Save or change your PIN"
sidebar_position: 8
description: "Sign without typing the PIN each time, or change the PIN of your card or token."
pagination_prev: "platforms/ios/browser"
pagination_next: "platforms/ios/saved-cards"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';
import GuideAnimation from '@site/src/components/GuideAnimation';

# Save or change your PIN

Sign without typing the PIN each time, or change the PIN of your card or token.

<div className="guide-needs">

**You need**

- Your current PIN
- To change the PIN: the card in a USB reader, not NFC

</div>

<GuideAnimation src="/img/guide/iphone/en/pin.gif" alt="Sign without typing the PIN each time, or change the PIN of your card or token." />

## Save the PIN on this device
When you sign, turn on **Remember PIN** before you confirm. Next time, you confirm with your fingerprint, face or device password.

<GuideScreenshot src="/img/guide/iphone/en/pin.png" alt="Save the PIN on this device" steps={[{"x": 5.05, "y": 41.42, "w": 28.08, "h": 1.6, "text": "Keep the PIN on this device, protected."}]} />

Saving a PIN here does not change it on the card. You can delete it at any time from [your saved cards](./saved-cards.md) or the USB token settings.

## Change the PIN
Connect the card or token, open its **⋯** menu and choose to change the PIN.

<GuideScreenshot src="/img/guide/iphone/en/pin-change.png" alt="Change the PIN" steps={[{"x": 8.83, "y": 45.49, "w": 20.5, "h": 1.45, "text": "Type the PIN you use now."}, {"x": 8.83, "y": 56.53, "w": 14.84, "h": 1.62, "text": "Type the new PIN, then repeat it."}, {"x": 45.5, "y": 9.6, "w": 48.11, "h": 4.06, "text": "Confirm, and leave the card or token connected until it is done."}]} />

<GuideScreenshot src="/img/guide/iphone/en/pin-changed.png" alt="Change the PIN" steps={[]} />

| Device | New PIN |
| --- | --- |
| Identity card | Exactly 8 digits |
| ePass2003 or SafeNet token | 8 to 16 digits |

If the PIN was saved here, eSemnBun deletes the old one. Save the new one when it offers to.

## Forgot the PIN, or is it blocked?
eSemnBun cannot unblock a PIN. Do not guess: each wrong attempt brings you closer to a blocked card.
- **Identity card:** go to the public services centre that issues identity cards.
- **USB token:** contact the company that issued it.

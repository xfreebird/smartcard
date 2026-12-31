---
title: "Sign with your phone — Linux"
sidebar_label: "Sign with your phone"
sidebar_position: 4
description: "Use your phone as the card reader of this computer, over Bluetooth."
pagination_prev: "platforms/linux/usb-tokens"
pagination_next: "platforms/linux/stamp"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';
import GuideAnimation from '@site/src/components/GuideAnimation';

# Sign with your phone

Use your phone as the card reader of this computer, over Bluetooth.

<div className="guide-needs">

**You need**

- An iPhone or Android phone with eSemnBun
- Bluetooth turned on, on both devices
- Your card

</div>

<GuideAnimation src="/img/guide/linux/en/phone.gif" alt="Use your phone as the card reader of this computer, over Bluetooth." />

No card reader? Your phone reads the card and sends back only the signature. The documents stay on the computer and the PIN stays on the phone.

## Connect the phone once
In **Sign**, choose **Phone**, then **Connect a phone…**.

<GuideScreenshot src="/img/guide/linux/en/phone-scan.png" alt="Connect the phone once" steps={[{"x": 43.8, "y": 32.2, "w": 12.2, "h": 18.0, "text": "**iPhone:** open Camera, point it at the code and tap the eSemnBun link. **Android:** in eSemnBun, open **Settings → Sign on a computer → Connect a computer** and scan the code."}]} />

<GuideScreenshot src="/img/guide/linux/en/phone-code.png" alt="Connect the phone once" steps={[{"x": 40.4, "y": 47.7, "w": 19.2, "h": 8.0, "text": "Type these six digits on the phone. That is all: next time it connects by itself."}]} />

## Sign

<GuideScreenshot src="/img/guide/linux/en/sign-phone.png" alt="Sign" steps={[{"x": 36.3, "y": 6.8, "w": 27.3, "h": 29.8, "text": "Keep eSemnBun open on the phone until this shows that it is connected."}]} />

1. Add the document on the computer and choose **Sign**.
2. On the phone, check the request, enter the PIN and hold the card to the phone.

Websites that ask for a signature use the phone too, while **Phone** is selected.

## If it does not connect
| What happens | What to do |
| --- | --- |
| The phone is not found | Open eSemnBun on the phone, keep its screen on and turn Bluetooth on. |
| The code expired | It lasts five minutes. Choose **Connect a phone…** again. |
| You changed your phone | Choose **Phone options** and forget the old one, then connect the new one. |

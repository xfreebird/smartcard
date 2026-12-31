---
title: "Sign with your phone — Windows"
sidebar_label: "Sign with your phone"
sidebar_position: 4
description: "Use your phone as the card reader of this computer, over Bluetooth."
pagination_prev: "platforms/windows/usb-tokens"
pagination_next: "platforms/windows/stamp"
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

<GuideAnimation src="/img/guide/windows/en/phone.gif" alt="Use your phone as the card reader of this computer, over Bluetooth." />

No card reader? Your phone reads the card and sends back only the signature. The documents stay on the computer and the PIN stays on the phone.

## Connect the phone once
In **Sign**, choose **Phone**, then **Connect a phone…**.

<GuideScreenshot src="/img/guide/windows/en/phone-scan.png" alt="Connect the phone once" steps={[{"x": 33.8, "y": 33, "w": 14.5, "h": 20.8, "text": "**iPhone:** open Camera, point it at the code and tap the eSemnBun link. **Android:** in eSemnBun, open **Settings → Sign on a computer → Connect a computer** and scan the code."}]} />

<GuideScreenshot src="/img/guide/windows/en/phone-code.png" alt="Connect the phone once" steps={[{"x": 32.6, "y": 38.6, "w": 34.5, "h": 13.6, "text": "Type these six digits on the phone. That is all: next time it connects by itself."}]} />

## Sign

<GuideScreenshot src="/img/guide/windows/en/sign-phone.png" alt="Sign" steps={[{"x": 47, "y": 18.3, "w": 23.2, "h": 25.5, "text": "Keep eSemnBun open on the phone until this shows that it is connected."}]} />

1. Add the document on the computer and choose **Sign**.
2. On the phone, check the request, enter the PIN and hold the card to the phone.

Websites that ask for a signature use the phone too, while **Phone** is selected.

## If it does not connect
| What happens | What to do |
| --- | --- |
| The phone is not found | Open eSemnBun on the phone, keep its screen on and turn Bluetooth on. |
| The code expired | It lasts five minutes. Choose **Connect a phone…** again. |
| You changed your phone | Choose **Phone options** and forget the old one, then connect the new one. |

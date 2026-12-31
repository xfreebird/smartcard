---
title: "Sign with a USB token — Linux"
sidebar_label: "Sign with a USB token"
sidebar_position: 3
description: "Use an ePass2003 or SafeNet eToken to sign documents and log in on websites."
pagination_prev: "platforms/linux/signing"
pagination_next: "platforms/linux/phone"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Sign with a USB token

Use an ePass2003 or SafeNet eToken to sign documents and log in on websites.

<div className="guide-needs">

**You need**

- An ePass2003 or SafeNet eToken (IDPrime) with a signing certificate
- The token’s PIN

</div>

<GuideScreenshot src="/img/guide/linux/en/sign-token.png" alt="Sign with a USB token" steps={[{"x": 36.3, "y": 6.8, "w": 27.3, "h": 25.5, "text": "Check the name on the token. Swipe or use the arrow if you connected more than one."}, {"x": 87.5, "y": 92.8, "w": 12.0, "h": 5.9, "text": "Add the document and choose **Sign**, as with a card."}]} />

Your token works for these tasks:

- [Sign documents](./signing.md)
- [Log in with MPass and sign on websites](./browser.md)
- [Save or change the PIN](./pin.md)

## The token does not appear
1. Open the USB token settings and check that **USB tokens** is on.
2. Unplug the token, wait a few seconds and plug it back in.
3. Check that your model is on the list of [supported devices](/devices/). Two tokens with the same name can work differently.

<GuideScreenshot src="/img/guide/linux/en/tokens.png" alt="The token does not appear" steps={[{"x": 30, "y": 23.3, "w": 40, "h": 8.6, "text": "Turn on support for USB tokens."}]} />

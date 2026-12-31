---
title: "Sign with a USB token — Windows"
sidebar_label: "Sign with a USB token"
sidebar_position: 3
description: "Use an ePass2003 or SafeNet eToken to sign documents and log in on websites."
pagination_prev: "platforms/windows/signing"
pagination_next: "platforms/windows/phone"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Sign with a USB token

Use an ePass2003 or SafeNet eToken to sign documents and log in on websites.

<div className="guide-needs">

**You need**

- An ePass2003 or SafeNet eToken (IDPrime) with a signing certificate
- The token’s PIN

</div>

<GuideScreenshot src="/img/guide/windows/en/sign-token.png" alt="Sign with a USB token" steps={[{"x": 43.3, "y": 18.8, "w": 30.6, "h": 28.4, "text": "Check the name on the token. Swipe or use the arrow if you connected more than one."}, {"x": 82.8, "y": 93.8, "w": 14.8, "h": 4.8, "text": "Add the document and choose **Sign**, as with a card."}]} />

Your token works for these tasks:

- [Sign documents](./signing.md)
- [Log in with MPass and sign on websites](./browser.md)
- [Save or change the PIN](./pin.md)

## The token does not appear
1. Open the USB token settings and check that **USB tokens** is on.
2. Unplug the token, wait a few seconds and plug it back in.
3. Check that your model is on the list of [supported devices](/devices/). Two tokens with the same name can work differently.

<GuideScreenshot src="/img/guide/windows/en/tokens.png" alt="The token does not appear" steps={[{"x": 25.7, "y": 19.2, "w": 12.0, "h": 8.0, "text": "Turn on support for USB tokens."}]} />

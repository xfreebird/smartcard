---
title: "Sign with a USB token — Mac"
sidebar_label: "Sign with a USB token"
sidebar_position: 3
description: "Use an ePass2003 or SafeNet eToken to sign documents and log in on websites."
pagination_prev: "platforms/macos/signing"
pagination_next: "platforms/macos/phone"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Sign with a USB token

Use an ePass2003 or SafeNet eToken to sign documents and log in on websites.

<div className="guide-needs">

**You need**

- An ePass2003 or SafeNet eToken (IDPrime) with a signing certificate
- The token’s PIN

</div>

<GuideScreenshot src="/img/guide/macos/en/sign-token.png" alt="Sign with a USB token" steps={[{"x": 41.5, "y": 10.1, "w": 35.8, "h": 30.1, "text": "Check the name on the token. Swipe or use the arrow if you connected more than one."}, {"x": 84.9, "y": 92.7, "w": 13.4, "h": 5.5, "text": "Add the document and choose **Sign**, as with a card."}]} />

Your token works for these tasks:

- [Sign documents](./signing.md)
- [Log in with MPass and sign on websites](./browser.md)
- [Save or change the PIN](./pin.md)

## The token does not appear
1. Open the USB token settings and check that **USB tokens** is on.
2. Unplug the token, wait a few seconds and plug it back in.
3. Check that your model is on the list of [supported devices](/devices/). Two tokens with the same name can work differently.

<GuideScreenshot src="/img/guide/macos/en/tokens.png" alt="The token does not appear" steps={[{"x": 5.36, "y": 13.69, "w": 12.5, "h": 1.64, "text": "Turn on support for USB tokens."}]} />

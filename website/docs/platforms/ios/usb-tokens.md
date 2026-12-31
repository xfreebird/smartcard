---
title: "Sign with a USB token — iPhone"
sidebar_label: "Sign with a USB token"
sidebar_position: 3
description: "Use an ePass2003 or SafeNet eToken to sign documents and log in on websites."
pagination_prev: "platforms/ios/signing"
pagination_next: "platforms/ios/computer"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Sign with a USB token

Use an ePass2003 or SafeNet eToken to sign documents and log in on websites.

<div className="guide-needs">

**You need**

- An ePass2003 or SafeNet eToken (IDPrime) with a signing certificate
- The token’s PIN

</div>

Connect the token to the USB port, with an adapter if needed, and choose **Card reader or USB token** in **Sign**.

<GuideScreenshot src="/img/guide/iphone/en/sign-token.png" alt="Sign with a USB token" steps={[{"x": 6, "y": 52.5, "w": 88, "h": 6.5, "text": "Check the name on the token. Swipe or use the arrow if you connected more than one."}, {"x": 6, "y": 82, "w": 88, "h": 7, "text": "Add the document and choose **Continue**, as with a card."}]} />

Your token works for these tasks:

- [Sign documents](./signing.md)
- [Log in with MPass and sign on websites](./browser.md)
- [Save or change the PIN](./pin.md)

## The token does not appear
1. Open the USB token settings and check that **USB tokens** is on.
2. Unplug the token, wait a few seconds and plug it back in.
3. Check that your model is on the list of [supported devices](/devices/). Two tokens with the same name can work differently.

<GuideScreenshot src="/img/guide/iphone/en/tokens.png" alt="The token does not appear" steps={[{"x": 6, "y": 19.5, "w": 88, "h": 11.5, "text": "Turn on support for USB tokens."}]} />

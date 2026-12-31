---
title: "Sign with a USB token — Windows 7, 8 and 8.1"
sidebar_label: "Sign with a USB token"
sidebar_position: 3
description: "Use an ePass2003 or SafeNet eToken to sign documents and log in on websites."
pagination_prev: "platforms/windows7/signing"
pagination_next: "platforms/windows7/phone"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Sign with a USB token

Use an ePass2003 or SafeNet eToken to sign documents and log in on websites.

<div className="guide-needs">

**You need**

- An ePass2003 or SafeNet eToken (IDPrime) with a signing certificate
- The token’s PIN

</div>

> **SafeNet on Windows 7 needs its driver.** If it is missing, the app tells you and links to the download.

<GuideScreenshot src="/img/guide/windows7/en/sign-token.png" alt="Sign with a USB token" steps={[{"x": 43.9, "y": 17.3, "w": 30.7, "h": 26.2, "text": "Check the name on the token. Swipe or use the arrow if you connected more than one."}, {"x": 81, "y": 92.2, "w": 16.3, "h": 5.4, "text": "Add the document and choose **Sign**, as with a card."}]} />

Your token works for these tasks:

- [Sign documents](./signing.md)
- [Log in with MPass and sign on websites](./browser.md)
- [Save or change the PIN](./pin.md)

## The token does not appear
1. Open the USB token settings and check that **USB tokens** is on.
2. Unplug the token, wait a few seconds and plug it back in.
3. Check that your model is on the list of [supported devices](/devices/). Two tokens with the same name can work differently.

<GuideScreenshot src="/img/guide/windows7/en/tokens.png" alt="The token does not appear" steps={[{"x": 25.7, "y": 26.2, "w": 64.8, "h": 9.2, "text": "Turn on support for USB tokens."}]} />

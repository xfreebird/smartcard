---
title: "Log in and sign on websites — Linux"
sidebar_label: "Log in and sign on websites"
sidebar_position: 7
description: "Use your card or token with MPass, MSign, EVO and other public services."
pagination_prev: "platforms/linux/verification"
pagination_next: "platforms/linux/pin"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Log in and sign on websites

Use your card or token with MPass, MSign, EVO and other public services.

<div className="guide-needs">

**You need**

- Your card or token, [ready](./setup.md)
- Its PIN

</div>

You can use the browser inside eSemnBun or your usual one, such as Chrome, Firefox or Edge.

<GuideScreenshot src="/img/guide/linux/en/browser.png" alt="Log in and sign on websites" steps={[{"x": 60.1, "y": 0.4, "w": 9.3, "h": 4.8, "text": "Open **Browser**."}, {"x": 23.2, "y": 38.7, "w": 26.5, "h": 7.0, "text": "Choose the service, or type its address."}]} />

1. On the website, choose the login or signature with an **electronic signature**.
2. eSemnBun shows who is asking and what will be signed.

<GuideScreenshot src="/img/guide/linux/en/browser-consent.png" alt="Log in and sign on websites" steps={[{"x": 37.5, "y": 35.2, "w": 25.0, "h": 4.6, "text": "Check the website."}, {"x": 40.55, "y": 45.79, "w": 6.98, "h": 1.51, "text": "Check the document."}, {"x": 49.9, "y": 58.9, "w": 13.3, "h": 6.5, "text": "Continue only if you started this. Then enter the PIN and return to the website."}]} />

## Use your usual browser
Keep eSemnBun running and check in the settings that the browser connection is on.

<GuideScreenshot src="/img/guide/linux/en/browser-settings.png" alt="Use your usual browser" steps={[]} />

| What happens | What to do |
| --- | --- |
| The website finds no card | Connect the card, then reload the page. If the browser asks to access your local network, allow it. |
| Another program uses the connection | Close MoldSign, then try again. |
| It still does not work | Open the website in the **Browser** page of eSemnBun. |

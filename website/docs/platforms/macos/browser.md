---
title: "Log in and sign on websites — Mac"
sidebar_label: "Log in and sign on websites"
sidebar_position: 7
description: "Use your card or token with MPass, MSign, EVO and other public services."
pagination_prev: "platforms/macos/verification"
pagination_next: "platforms/macos/pin"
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

<GuideScreenshot src="/img/guide/macos/en/browser.png" alt="Log in and sign on websites" steps={[{"x": 1.2, "y": 21.5, "w": 16.4, "h": 3.7, "text": "Open **Browser**."}, {"x": 70.44, "y": 26.69, "w": 6.8, "h": 12.99, "text": "Choose the service, or type its address."}]} />

1. On the website, choose the login or signature with an **electronic signature**.
2. eSemnBun shows who is asking and what will be signed.

<GuideScreenshot src="/img/guide/macos/en/browser-consent.png" alt="Log in and sign on websites" steps={[{"x": 33.73, "y": 8.62, "w": 24.19, "h": 5.92, "text": "Check the website."}, {"x": 14.71, "y": 30.36, "w": 17.42, "h": 4.06, "text": "Check the document."}, {"x": 76.09, "y": 84.94, "w": 16.78, "h": 6.57, "text": "Continue only if you started this. Then enter the PIN and return to the website."}]} />

## Use your usual browser
Keep eSemnBun running and check in the settings that the browser connection is on.

<GuideScreenshot src="/img/guide/macos/en/browser-settings.png" alt="Use your usual browser" steps={[]} />

| What happens | What to do |
| --- | --- |
| The website finds no card | Connect the card, then reload the page. If the browser asks to access your local network, allow it. |
| Another program uses the connection | Close MoldSign, then try again. |
| It still does not work | Open the website in the **Browser** page of eSemnBun. |

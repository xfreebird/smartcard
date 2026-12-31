---
title: "Log in and sign on websites — Windows"
sidebar_label: "Log in and sign on websites"
sidebar_position: 7
description: "Use your card or token with MPass, MSign, EVO and other public services."
pagination_prev: "platforms/windows/verification"
pagination_next: "platforms/windows/pin"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Log in and sign on websites

Use your card or token with MPass, MSign, EVO and other public services.

<div className="guide-needs">

**You need**

- Your card or token, [ready](./setup.md)
- Its PIN

</div>

You can use the browser inside eSemnBun or your usual one, such as Edge, Chrome or Firefox.

<GuideScreenshot src="/img/guide/windows/en/browser.png" alt="Log in and sign on websites" steps={[{"x": 0.5, "y": 24.8, "w": 16.6, "h": 4.6, "text": "Open **Browser**."}, {"x": 25.5, "y": 44.7, "w": 33.2, "h": 7.8, "text": "Choose the service, or type its address."}]} />

1. On the website, choose the login or signature with an **electronic signature**.
2. eSemnBun shows who is asking and what will be signed.

<GuideScreenshot src="/img/guide/windows/en/browser-consent.png" alt="Log in and sign on websites" steps={[{"x": 16.59, "y": 30.12, "w": 15.85, "h": 3.46, "text": "Check the website."}, {"x": 5.99, "y": 36.38, "w": 15.83, "h": 3.58, "text": "Check the document."}, {"x": 68.6, "y": 84.6, "w": 26.0, "h": 9.3, "text": "Continue only if you started this. Then enter the PIN and return to the website."}]} />

## Use your usual browser
Keep eSemnBun running and check in the settings that the browser connection is on.

<GuideScreenshot src="/img/guide/windows/en/browser-settings.png" alt="Use your usual browser" steps={[]} />

| What happens | What to do |
| --- | --- |
| The website finds no card | Connect the card, then reload the page. If the browser asks to access your local network, allow it. |
| Another program uses the connection | Close MoldSign, then try again. |
| It still does not work | Open the website in the **Browser** page of eSemnBun. |

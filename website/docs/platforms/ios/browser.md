---
title: "Sign on websites — iPhone"
sidebar_label: "Sign on websites"
description: "Connect a service, review requests and manage website sessions."
pagination_prev: "platforms/ios/documents"
pagination_next: "platforms/ios/preferences"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Sign on websites — iPhone

[Platform overview](../ios.md) · [Get started](./setup.md)

Connect a service, review requests and manage website sessions.

## Log in or sign on a website

Open **Browser**. On iPhone, tap a site in **Favorites**, including MPass, or enter its address above the app tabs. The site opens in eSemnBun. Tap the site name to edit its full address. On an unfolded iPhone Duo, the address field is at the top. Choose **Alongside app** to open an external browser and keep eSemnBun visible for signing.

<GuideScreenshot src="/img/guide/iphone/en/browser.png" alt="Favorites, the address field and signing status on iPhone." steps={[{"x": 17, "y": 40, "text": "Tap MPass in Favorites to open the site."}, {"x": 50, "y": 87, "text": "Tap the address field to open another website."}, {"x": 66, "y": 10, "text": "Check the active signing method. Tap the indicator if it needs attention."}, {"x": 90, "y": 10, "text": "Open Bookmarks to add or edit a saved site."}]} />

Tap the indicator beside Bookmarks to change the signing method or card for both **Browser** and **Sign**. An exclamation mark means you need to select or read a card, or connect a reader and insert the card.

<GuideScreenshot src="/img/guide/iphone/en/browser-authentication.png" alt="Signing method in Browser" caption="Signing method in Browser" steps={[{"text": "Tap the NFC indicator to check or change your signing card.", "x": 74, "y": 10}]} />

On an open page, **Bookmarks → Save this page** fills in its title and address. Confirm the icon and save. If it is already saved, choose **Edit this bookmark**. From an external browser, copy the address and add it in eSemnBun. **Manage bookmarks** opens the saved list. **Add bookmark** opens a blank form. Choose an existing entry to edit it; confirm removal to delete it.

### USB token PIN saving

In the candidate apps on supported platforms, the app’s PIN prompt for native ePass2003 browser requests offers optional saving whenever protected storage is available, just as PDF signing does. Each USB website request still needs fresh consent and protected retrieval of a saved PIN. The app stores a newly entered browser PIN only after the matching operation succeeds and its signature is verified. This expanded saving flow in the browser remains pending focused acceptance.

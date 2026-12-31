---
title: "Sign on websites — iPad"
sidebar_label: "Sign on websites"
description: "Connect a service, review requests and manage website sessions."
pagination_prev: "platforms/ipad/documents"
pagination_next: "platforms/ipad/preferences"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Sign on websites — iPad

[Platform overview](../ipad.md) · [Installation and reader setup](./setup.md)

Connect a service, review requests and manage website sessions.

## Log in or sign on a website

Open **Browser** and choose **In app** or **Alongside app**. Tap a site in **Favorites**, including MPass, or enter its address in the top toolbar. Tap the site name to edit its full address. The signing method appears beside Bookmarks. Keep eSemnBun visible when signing alongside another browser.

Tap the indicator beside Bookmarks to check the reader and choose a connected card. This choice also applies in **Sign**.

<GuideScreenshot src="/img/guide/ipad/en/browser.png" alt="Favorites, the address field and signing status on iPad." steps={[{"x": 59, "y": 16, "text": "Tap MPass in Favorites to open the site."}, {"x": 34, "y": 4, "text": "Tap the address field to open another website."}, {"x": 88, "y": 4, "text": "Check the active signing method. Tap the indicator if it needs attention."}, {"x": 96, "y": 4, "text": "Open Bookmarks to add or edit a saved site."}]} />

On an open page, **Bookmarks → Save this page** fills in its title and address. Confirm the icon and save. If it is already saved, choose **Edit this bookmark**. From an external browser, copy the address and add it in eSemnBun. **Manage bookmarks** opens the saved list. **Add bookmark** opens a blank form. Choose an existing entry to edit it; confirm removal to delete it.

### USB token PIN saving

In the candidate apps on supported platforms, the app’s PIN prompt for native ePass2003 browser requests offers optional saving whenever protected storage is available, just as PDF signing does. Each USB website request still needs fresh consent and protected retrieval of a saved PIN. The app stores a newly entered browser PIN only after the matching operation succeeds and its signature is verified. This expanded saving flow in the browser remains pending focused acceptance.

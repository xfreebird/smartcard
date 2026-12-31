---
title: "Sign on websites — Android tablet"
sidebar_label: "Sign on websites"
description: "Connect a service, review requests and manage website sessions."
pagination_prev: "platforms/android-tablet/documents"
pagination_next: "platforms/android-tablet/preferences"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Sign on websites — Android tablet

[Platform overview](../android-tablet.md) · [Get started](./setup.md)

Connect a service, review requests and manage website sessions.

## Sign on a website

Open **Browser** and choose a saved tile (including MPass) or enter a website address. Select **In app** or **External browser** before opening the site. You can turn the service on or off directly in Browser. If the service is off when you open a site, choose **Start and open** to continue to that address. The indicator beside Bookmarks shows the active signing method. Tap it to choose NFC or Card reader; an exclamation mark means that method needs attention. For NFC, read or select an identity. For a reader, connect it and insert your card.

Use only a service whose address and request you recognize. The app is independent from the Moldovan government; official sources are linked in Browser and About. Website appearance can differ from these illustrations.

<GuideScreenshot src="/img/guide/android-tablet/en/browser.png" alt="Sign on a website" steps={[{"text": "Tap the method icon to switch between NFC and the reader.", "x": 91, "y": 8}, {"text": "Turn on Browser service to sign in another browser on this device.", "x": 73, "y": 14}, {"text": "Choose In app and enter the address or open a bookmark.", "x": 59, "y": 19}, {"text": "To include a visible stamp on website requests, open Settings → Stamp. Check the website and card before approving."}]} />

<GuideScreenshot src="/img/guide/android-tablet/en/browser-authentication.png" alt="On compatible devices, open Authentication to choose NFC or a card reader." steps={[{"text": "Choose NFC or Card reader. The blue row is selected.", "x": 35, "y": 50}, {"text": "Choose a known card and check its serial number.", "x": 38, "y": 69}, {"text": "Use Read NFC card to identify another card. This step does not ask for a PIN.", "x": 51, "y": 77}]} />

Changing the signing method or selected NFC card here also changes it in **Sign**. Check the holder before you approve.

### USB token PIN saving

In the candidate apps on supported platforms, the app’s PIN prompt for native ePass2003 browser requests offers optional saving whenever protected storage is available, just as PDF signing does. Each USB website request still needs fresh consent and protected retrieval of a saved PIN. The app stores a newly entered browser PIN only after the matching operation succeeds and its signature is verified. This expanded saving flow in the browser remains pending focused acceptance.

## Use browser controls and services

Open **Browser** and choose a saved tile (including MPass) or enter a website address. On an open page, **Bookmarks → Save this page** fills in its title and address. Confirm the icon and save. If it is already saved, choose **Edit this bookmark**. From an external browser, copy the address and add it in eSemnBun.

<GuideScreenshot src="/img/guide/android-tablet/en/browser-menu.png" alt="Use browser controls and services" steps={[{"text": "Use the bookmark menu to open a saved service.", "x": 94, "y": 31}, {"text": "Dismiss the menu, enter a full HTTPS address, and tap Go. Use Back, Forward, and Reload to navigate; Close returns to the Browser workspace."}]} />

## Add a useful bookmark

On an open page, **Bookmarks → Save this page** fills in its title and address. Confirm the icon and save. If it is already saved, choose **Edit this bookmark**. From an external browser, copy the address and add it in eSemnBun.

<GuideScreenshot src="/img/guide/android-tablet/en/bookmark.png" alt="Add a useful bookmark" steps={[{"text": "Enter a title and the service URL.", "x": 38, "y": 40}, {"text": "Choose an icon, then Save. Cancel leaves bookmarks unchanged.", "x": 44, "y": 54}]} />

## Edit or remove bookmarks

**Manage bookmarks** opens the saved list. **Add bookmark** opens a blank form. Choose an existing entry to edit it; confirm removal to delete it.

<GuideScreenshot src="/img/guide/android-tablet/en/bookmarks.png" alt="Edit or remove bookmarks" steps={[{"text": "Tap a bookmark row to edit its title, URL, or icon; save the changes.", "x": 38, "y": 44}, {"text": "Use the trash button to remove a shortcut, or Add bookmark to create another. Close returns to browsing.", "x": 62, "y": 69}]} />

## Reset a website session

Open Bookmarks → Clear browsing data. Clearing cookies signs you out. Removing cookies or history closes the current page; app documents remain stored.

<GuideScreenshot src="/img/guide/android-tablet/en/browser-data.png" alt="Reset a website session" steps={[{"text": "Select cache, cookies, and/or browser history according to what you want to reset.", "x": 36, "y": 51}, {"text": "Tap Clear selected data to apply, or Cancel to keep the session.", "x": 61, "y": 60}]} />

---
title: "Sign on websites — Windows"
sidebar_label: "Sign on websites"
description: "Connect a service, review requests and manage website sessions."
pagination_prev: "platforms/windows/preferences"
pagination_next: "platforms/windows/approval"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Sign on websites — Windows

[Platform overview](../windows.md) · [Installation and reader setup](./setup.md)

Connect a service, review requests and manage website sessions.

## Use the browser bridge

Open **Browser** and choose a saved tile (including MPass) or enter a website address. Choose **In app** or **External browser**. When the service is stopped, choose **Start and open** to continue to the selected site. On an open page, **Bookmarks → Save this page** fills in its title and address. Confirm the icon and save. If it is already saved, choose **Edit this bookmark**. From an external browser, copy the address and add it in eSemnBun. **Manage bookmarks** opens the saved list. **Add bookmark** opens a blank form. Choose an existing entry to edit it; confirm removal to delete it. The address bar stays in the top toolbar on Browser home and on the open page. Press **Ctrl+L** to select the address and **Enter** to open it.

Enable **Browser connection** in Settings. Open a supported service in a browser on the same Windows computer. When a request arrives, check its site, files, and selected card before authorization.

If another MoldSign server owns the ports, finish active vendor operations and use the offered conflict-resolution action where available. Only one bridge can use ports 18480/18443 at a time. If the browser asks for local-network access, grant it for the intended service so it can contact the local bridge. See [browser services](/docs/browser).


<GuideScreenshot src="/img/guide/windows/en/lower.png" alt="Browser connection" steps={[{"x": 25.138, "y": 23.827, "text": "Enable Browser connection only while using a supported website."}, {"x": 25.138, "y": 36.251, "text": "Optionally enable browser stamps to review their placement before signing."}]} />

---
title: "Sign on websites — Mac"
sidebar_label: "Sign on websites"
description: "Connect a service, review requests and manage website sessions."
pagination_prev: "platforms/macos/documents"
pagination_next: "platforms/macos/preferences"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Sign on websites — Mac

[Platform overview](../macos.md) · [Installation and reader setup](./setup.md)

Connect a service, review requests and manage website sessions.

## Use a service and manage bookmarks

Open **Browser** and choose a saved tile (including MPass) or enter a website address. Choose the in-app or external browser. In the sidebar, **Card** opens reader and card details. Built-in tiles use the service’s website icon. The address bar stays in the top toolbar on Browser home and on the open page. Press **⌘L** to select the address and **Enter** to open it.

On an open page, **Bookmarks → Save this page** fills in its title and address. Confirm the icon and save. If it is already saved, choose **Edit this bookmark**. From an external browser, copy the address and add it in eSemnBun. **Manage bookmarks** opens the saved list. **Add bookmark** opens a blank form. Choose an existing entry to edit it; confirm removal to delete it.

<GuideScreenshot src="/img/guide/macos/en/browser.png" alt="The macOS Browser start page with five website icons and a centered address field." steps={[{"x": 78, "y": 22, "text": "Choose where to open the site."}, {"x": 66, "y": 31, "text": "Open MPass using its website icon."}, {"x": 54, "y": 4, "text": "Press ⌘L to enter another address."}, {"x": 98, "y": 4, "text": "Open Bookmarks to add or manage a saved site."}]} />

## Check every website signing request

Navigate to the service’s electronic-ID login/signing action. Read the requesting origin and whole document list in eSemnBun. Do not approve an unexpected request. Temporary site trust is optional and limited; it does not authorize an unknown future document list. After approval, complete the PIN step and return to the service for its outcome.

<GuideScreenshot src="/img/guide/macos/en/consent.png" alt="Check every website signing request" steps={[{"x": 51, "y": 20, "text": "Confirm the exact requesting site."}, {"x": 49, "y": 54, "text": "Scroll through all documents and confirm the selected card and format."}, {"x": 81, "y": 92, "text": "Choose Sign only for the expected request, or Refuse to cancel it."}]} />

### USB token PIN saving

In the candidate apps on supported platforms, the app’s PIN prompt for native ePass2003 browser requests offers optional saving whenever protected storage is available, just as PDF signing does. Each USB website request still needs fresh consent and protected retrieval of a saved PIN. The app stores a newly entered browser PIN only after the matching operation succeeds and its signature is verified. This expanded saving flow in the browser remains pending focused acceptance.

The desktop SafeNet MPass route remains a release-gated candidate. With protected storage available, optional PIN saving uses a separate entry from native PDF PINs and roles, only after a successful operation whose signature eSemnBun verifies. Every sign-in still requires fresh consent and protected retrieval. Compatible SAC remains a separate installation and explicit opt-in. iOS and Android cannot use this desktop integration.

## Browser settings and cleanup

1. Open **Settings → Browser connection** and enable responses when you need the local browser connection. Both the Mac App Store and standalone editions support the built-in Browser and compatible external browsers.
2. To use an external browser, keep eSemnBun running on the same Mac, connect the USB reader, insert your card and wait for its identity to appear. Visit a supported site and grant the browser’s requested local-network permission for that intended workflow. Review the site and selected identity in eSemnBun before approving a request.
3. If MoldSign occupies the ports, finish its operation and quit it. The standalone edition can offer a quit/reconnect action; in the Mac App Store edition, quit the conflicting app yourself, then retry the connection. For an unknown port owner, resolve the conflict before retrying. Never bypass a browser certificate warning.
4. In **Browser → bookmarks menu → Clear browsing data**, select cache, cookies and/or history, then confirm. Removing cookies can sign you out. It does not remove saved documents or saved PINs.

In **Settings → Stamp**, turn on **Show stamp when signing on websites** to choose the stamp position when a website requests a supported PDF signature. Website signing always uses the standard reason. The standalone edition additionally offers legacy desktop-client access; enable it only for the desktop software you intend to use. The Mac App Store edition does not accept browser requests containing arbitrary local file paths. See the [browser guide](/docs/browser) for service requirements.

<GuideScreenshot src="/img/guide/macos/en/bridge-settings.png" alt="Browser connection" caption="Browser connection" steps={[{"text": "Enable the connection before opening a website in another browser.", "x": 82, "y": 30}]} />

---
title: Government services
sidebar_position: 3
---
# Use your ID on supported websites

Open **Browser**, choose a tile or enter a website address, then open the site. The built-in list includes MSign, EVO, eVMS, MPay and [MPass](https://mpass.gov.md/).

## Save or change a bookmark

1. While viewing a page in eSemnBun, open **Bookmarks → Save this page**. Review its title, address and icon, then choose **Save**. A saved page offers **Edit this bookmark**.
2. To open another saved site, choose it from **Bookmarks**. **Browser home** returns to the tiles.
3. **Manage bookmarks** shows the list. Choose **Add bookmark** for a new address or edit an existing entry. Confirm removal to delete one. In an external browser, copy the page address and add it in eSemnBun to create an app bookmark.

## Choose where a site opens

| Device | Browser behavior |
| --- | --- |
| iPhone | Sites open in eSemnBun. Tap the NFC or Card reader indicator beside Bookmarks to change the method or resolve an attention badge. The compact address field is above the app tabs. |
| iPad and unfolded iPhone Duo | Choose **In app** or **Alongside app**. For external signing, keep eSemnBun visible beside the browser. The address field stays in the top browser toolbar. |
| Android | Choose **In app** to sign in to MPass with your eID inside eSemnBun. This also works in the Huawei AppGallery edition. Choose **External browser** to open sites in your usual browser. You can turn **Browser service** on or off separately. If prompted, tap **Start and open**. |
| macOS | Choose the in-app or external browser. The Card tab in the sidebar shows your readers and identities. Press **⌘L** to focus the address in the top toolbar. |
| Windows | Choose the in-app or default browser. If the signing service is stopped, **Start and open** starts it before opening the site. Press **Ctrl+L** to focus the address in the top toolbar. |
| Linux | Sites open in your default browser. Manage the app’s saved sites from Browser in eSemnBun. |

Keep eSemnBun running when signing with an external browser. Check the website address, selected identity and signing request before authorizing. For connection settings, see the [Mac browser setup](./platforms/macos/browser.md).

## Check the signer and stamp

On supported phones, changing the signing method or NFC card in Browser also changes the default in Sign. On a computer, selecting Phone routes the website request to the paired phone. Verify the site, identity and requested action before approving.

To see a stamp preview for supported PDF requests, turn on the website option in **Settings → Stamp**. Choose the pages and move the stamp away from text. The standard signing reason applies. A website login alone does not need a PDF stamp.

## USB token PIN saving

In the candidate apps on supported platforms, the app’s PIN prompt for native ePass2003 browser requests offers optional saving whenever protected storage is available, just as PDF signing does. Each USB website request still needs fresh consent and protected retrieval of a saved PIN. The app stores a newly entered browser PIN only after the matching operation succeeds and its signature is verified. This expanded saving flow in the browser remains pending focused acceptance.

The desktop SafeNet MPass route remains a release-gated candidate. With protected storage available, optional PIN saving uses a separate entry from native PDF PINs and roles, only after a successful operation whose signature eSemnBun verifies. Every sign-in still requires fresh consent and protected retrieval. Compatible SAC remains a separate installation and explicit opt-in. iOS and Android cannot use this desktop integration.

---
title: "Sign on websites — Linux"
sidebar_label: "Sign on websites"
description: "Connect a service, review requests and manage website sessions."
pagination_prev: "platforms/linux/documents"
pagination_next: "platforms/linux/preferences"
---



# Sign on websites — Linux

[Platform overview](../linux.md) · [Installation and reader setup](./setup.md)

Connect a service, review requests and manage website sessions.

## Use government websites in your own browser

Open **Browser** and choose a saved tile (including MPass) or enter a website address. The site opens in your default browser. To save a site in eSemnBun, copy its address, return to the app and choose **Bookmarks → Add bookmark**. Use **Manage bookmarks** to edit or remove saved sites. In Preferences, enable Browser connection and open the intended supported service on this same Linux machine. Keep eSemnBun running. Check the exact requesting site, document list, card and operation in the consent/PIN dialog before approving. Optional website stamps are configured separately. Enable legacy MoldSign Desktop access only for the client software you intend to use. The packaged HTTPS identity is used automatically; Import replaces it only when deliberately configured. Never bypass a browser certificate warning. If another bridge owns the ports, finish its operation and resolve the conflict before reconnecting. Website consent, keyring retrieval and live portal completion are not demonstrated by these isolated captures.

### USB token PIN saving

In the candidate apps on supported platforms, the app’s PIN prompt for native ePass2003 browser requests offers optional saving whenever protected storage is available, just as PDF signing does. Each USB website request still needs fresh consent and protected retrieval of a saved PIN. The app stores a newly entered browser PIN only after the matching operation succeeds and its signature is verified. This expanded saving flow in the browser remains pending focused acceptance.

The desktop SafeNet MPass route remains a release-gated candidate. With protected storage available, optional PIN saving uses a separate entry from native PDF PINs and roles, only after a successful operation whose signature eSemnBun verifies. Every sign-in still requires fresh consent and protected retrieval. Compatible SAC remains a separate installation and explicit opt-in. iOS and Android cannot use this desktop integration.

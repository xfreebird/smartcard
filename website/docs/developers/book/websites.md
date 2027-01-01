---
title: "7. Websites"
description: Build the local bridge that lets msign.gov.md ask for a signature, with its origin list, long poll, consent and network traps.
sidebar_label: 7. Websites
---

import ProtocolPlayer from '@site/src/components/ProtocolPlayer';

# 7. Websites

**Goal:** a person clicks "sign" on a government portal, and your app asks for approval.

## A web page cannot reach a card

Browsers do not let pages talk to card readers. The portals solve this with a small web server **on the person's own computer**. The page asks that server. We build the same server with the same addresses, and the portals do not notice a difference.

<ProtocolPlayer name="bridge" />

[Open the full sequence as a picture](https://esemnbun.md/img/developers/seq-bridge.svg)

## Two doors, both local

| Address | For |
| --- | --- |
| `http://127.0.0.1:18480` | Older pages and local programs |
| `https://localhost.cts.md:18443` | Portals. A page with HTTPS may only call HTTPS |

`localhost.cts.md` is a normal public name whose address is `127.0.0.1`. That is how a real certificate can exist for a server on your own computer. Its key ships with every copy of the vendor's program, so it proves nothing about you. It only makes the browser happy.

**Listen on `127.0.0.1` only.** Never on all addresses.

## Who may ask

Every request from a page has an `Origin` header that the page cannot fake. Compare it with a list. For a site that is not on the list, answer 403 and leave out the CORS headers.

![Five kinds of callers with what each may send, what it never gets and who approves.](/img/developers/trust-boundaries.svg)

But a *program* on the computer can write any origin it likes. So the list protects against foreign websites, not against local software. The real protection is the next step: **a person says yes in the app** and sees the site, the document and the certificate.

## The conversation

1. `GET /certificates` returns the public certificates of all connected cards.
2. `POST /sign/data` starts a signature. Answer `201` at once, with a `Location`.
3. `GET` that location. **Keep the request open** until the person decided.

Three facts were expensive to learn:

- `Location` must be a full address. The portal resolves a short one against its own server.
- The portal sends that GET once. Do not answer "not yet". Hold it.
- A portal with ten files sends ten requests. They belong to one approval, but only for the same site, the same card and a few minutes.

## The network plays tricks

| The page finds no card because | Do |
| --- | --- |
| The router throws away public names that point to local addresses | Detect it and explain it. In your own browser window, resolve the name yourself |
| The browser asks for "local network access" and the person says no | Explain where to change it |
| The vendor's program is running and has the ports | Say so, and offer to try again |
| A system proxy takes the request | Tell the person to leave out `localhost.cts.md` |
| The certificate in the app is too old | Ship a new version before it expires. Put the date in your calendar |

## Check yourself

- Call the bridge with `Origin: https://example.org`. Is the answer 403, without CORS headers?
- Ask from another computer in the same network. Is there no answer at all?
- Close the browser tab while the PIN window is open. Is nothing signed in the end?

## In the repository

`Bridge/Server.swift`, `BridgeServer.kt`, `BridgeHost.cs`, `spec/bridge/allowed-origins.properties`, `docs/04-server-replica.md`.

**Next:** [8. Tokens, NFC and phones](tokens-nfc-phones.md)

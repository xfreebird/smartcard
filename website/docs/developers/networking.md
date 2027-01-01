---
title: "Networking: what is sent, and when"
description: Every connection that eSemnBun makes, what starts it, which bytes leave the device, and what never leaves.
---

eSemnBun has no account, no server of its own for signing, and no usage statistics. It works on the device and contacts another computer only for the reasons on this page.

[![Five things that can leave the device: a hash for the timestamp, a certificate number for the status check, an update request, traffic of websites you open, and an encrypted Bluetooth message to your phone.](/img/developers/network-map.svg)](/img/developers/network-map.svg)

## The short table

| When | Who receives it | What is sent |
| --- | --- | --- |
| You sign a PDF, or an XML file at level T or C | Timestamp server, `tsp.pki.gov.md` | A 32-byte hash of the **signature** |
| You sign an XML file at level C | Status service, `mdqsign.ocsp.pki.md` | The serial number of your certificate and two hashes that name its issuer |
| You sign an XML file at level C | Public lists, `pki.md` | Only the request for a public file |
| A desktop app from our website runs: at most once in 7 days, or when you choose **Check for updates** | `esemnbun.md` | Only the request |
| You open a website in the built-in browser | That website | Ordinary web traffic |
| A website asks for your cards or a signature | That website, through your browser | The public certificates. After you approve, the signature |
| You sign with your phone as the card | Your phone, over Bluetooth | Encrypted: one hash for each signature and the document names |
| The app checks that browsers can find the browser connection | Your normal DNS server | The name `localhost.cts.md` |

Every internet connection also shows the receiver your IP address and the time. That is how the internet works, and the app cannot hide it.

## What eSemnBun does not send

- **The document.** The timestamp server gets a hash of the signature, not the document and not its name. A document leaves only when *you* upload it to a website or share it.
- **The PIN.** It goes from the app to the card. It is not in any message to a trust service, to the update page or between a computer and a phone.
- **The private key.** It cannot leave the card.
- **Your photo and personal details from the card**, to any internet service. A computer that you paired with your phone can receive a saved preview over Bluetooth, if you approve it.
- **Usage statistics or crash reports.** There is no analytics library. Google's text recognition library on Android contains an uploader for its own statistics. The app's manifest removes it, and the recognition runs on the phone.

Your operating system and the app store have their own reports. Their settings control those.

## One PDF signature, step by step

1. **You choose a file.** The app reads it from the disk. No connection.
2. **The app reads the certificate** from the card, over USB or NFC. No connection.
3. **You approve and enter the PIN.** The card checks it and signs. No connection.
4. **The app asks for the timestamp.** This is the only internet request of the whole operation. It happens *after* the card has signed, because the timestamp covers the signature.
5. **The app writes the signed file.** No connection.

Ten documents in a batch make ten timestamp requests, one for each signature.

If step 4 fails, the app writes no signed file and says that the timestamp service did not answer. The card has already signed by then, so you enter the PIN again for the next attempt, unless it is saved.

## The timestamp request, byte by byte

The body is an RFC 3161 request of 59 bytes:

```text
30 39                      request, 57 bytes follow
   02 01 01                version 1
   30 31                   what to stamp
      30 0D 06 09 60 86 48 01 65 03 04 02 01 05 00    "this is SHA-256"
      04 20 <32 bytes>     SHA-256 of the signature value
   01 01 FF                the server must include its own certificate
```

There is no name, no certificate, no file name and no random number (nonce) in it. A hash cannot be turned back into the signature or the document.

The HTTP part is just as small. This is what the macOS, iOS and Linux apps send. Android sends the same `User-Agent` and its own connection headers:

```http
POST /moldsign2/ HTTP/1.1
Host: tsp.pki.gov.md
User-Agent: MoldSign
Accept: */*
Connection: close
Content-Type: application/timestamp-query
Content-Length: 59
```

For XML the hash covers the canonical `SignatureValue` element. Everything else is the same.

## Certificate status, only for XAdES-C

Level C records proof that the certificate was valid. The app collects it once, while it signs:

- **OCSP** asks about one certificate. The request has a SHA-1 hash of the issuer's name, a SHA-1 hash of the issuer's key, and the **serial number** of your certificate. There is no name in it, but the certificate authority knows who owns the number.
- **CRL** downloads the public lists of `MDQSign` and, when needed, `mdtrustca`. The address comes from the certificate. The same file goes to everybody, so the request says nothing about you.

PDF signatures, XAdES-BES and XAdES-T do not ask for either.

## Why plain HTTP?

The trust services above answer only on `http://`. This is safe for the *result*: the timestamp, the status and the lists are signed by the authority, so nobody can forge one on the way.

It is not private, though. Somebody on the same network can see that you asked for a timestamp, and can read the serial number in an OCSP request. They cannot see the document, your name or the PIN.

Android allows plain HTTP only for `tsp.pki.gov.md` and `pki.md`, in `network_security_config.xml`. The Apple apps have exceptions for the same two domains in `Info.plist`. The update check always uses HTTPS.

## Differences between the platforms

| | macOS, iOS | Linux | Android | Windows |
| --- | --- | --- | --- | --- |
| Client for trust services | `NWConnection` | POSIX sockets | `HttpURLConnection` | `HttpClient` |
| `User-Agent` sent to them | `MoldSign` | `MoldSign` | `MoldSign`. Up to version 0.2.28: the Android default, with the Android version and phone model | None |
| System proxy | Not used | Not used | Used | Not used |
| Time limit | 30 s | 30 s | 30 s to connect, 30 s to read | 30 s |
| Second attempt | No | No | One, after a second, for a lost connection or status 502, 503, 504 | No |
| A revocation list is missing (level C) | Signs without that reference | Signs without that reference | Stops | Stops |

The Apple code does not use `URLSession` here. The system remembers that `gov.md` sites prefer HTTPS and changes the address, and the timestamp server then drops the connection.

Keep the last `/` of `/moldsign2/`. Without it the server answers with a redirect, and the clients do not follow redirects.

## Update check

| Edition | Checks esemnbun.md? |
| --- | --- |
| macOS, direct download | Yes, `macos.json` |
| Windows 10 and 11, direct download | Yes, `windows.json` |
| Linux desktop app | Yes, `linux.json` |
| Windows 7 app | No |
| App Store, Google Play, Microsoft Store, AppGallery | No. The store updates the app |
| Command line | No |

The app looks once when it starts and then once a day, but it skips the request if the last one was less than 7 days ago. The app compares versions on the device. Its request has no version field, no identifier and no card data. The system can add its usual `User-Agent`.

Nothing is downloaded or installed by the app. If there is a newer version, the desktop app leads you to the download page on `esemnbun.md`, and it refuses a link to any other site.

If you installed through Homebrew, WinGet, Chocolatey, APT or DNF, that program contacts its own servers when *you* run it.

## The browser connection stays on the device

Websites such as MSign talk to a small server inside the app:

| Address | Who can reach it |
| --- | --- |
| `http://127.0.0.1:18480` | Programs on the same device |
| `https://localhost.cts.md:18443` | Programs on the same device. The name points to `127.0.0.1` |
| `http://127.0.0.1:18481/mcp` | Programs on the same device with an access token, when you turn on the agent connection |

`127.0.0.1` means "this device". Another computer on your network cannot connect to these ports.

A website on the allowed list can ask for the **public certificates** of your cards before you enter a PIN. A certificate has your name and can have your personal number (IDNP). The signature goes back only after you approve. [Websites](build-by-hand/websites.md) explains the exchange.

Whether a website signature needs a timestamp depends on the format that the website asks for. The app requests it from the same timestamp server.

### Why is there a DNS question?

Some routers refuse to answer `localhost.cts.md`, and then browsers find no card. To explain this to you, the app asks the system for that name. macOS, Linux and Windows 10 and 11 do it when the connection starts and when the network changes. Android does it on the screen for the phone's own browser. Windows 7 has a check in the browser setup. Except on Windows 7, the app can then also look up `msign.gov.md`, but only if the first name had no answer. That tells "the router blocks it" from "you are offline". It is a name lookup; the app does not open the site for it.

### The built-in browser

It is a normal web view: WebKit on Apple and Linux, WebView2 on Windows 10 and 11, Android WebView on Android. The Windows 7 app has no browser of its own. Websites get cookies, your IP address and whatever you type or upload, as in any browser. The web engine can also make its own safety checks with Apple, Google or Microsoft. eSemnBun leaves those defaults alone.

On Apple devices, your bookmarks can sync through your own iCloud account.

## Your phone as the card

The computer and the phone talk over Bluetooth Low Energy, without the internet. Messages are encrypted with keys made during pairing.

| Computer → phone | Phone → computer |
| --- | --- |
| The hash to sign | The card's public certificate |
| Document names, and the website if one asked | Progress, then the signature or an error code |
| | A saved card preview, if you approve it |

The PIN stays on the phone, and the document stays on the computer. The **computer** then asks for the timestamp. See [Tokens, NFC and phones](build-by-hand/tokens-nfc-phones.md).

## AI agents

The agent connection (MCP) listens only on the device. But an agent usually works with a model on its provider's servers. File names, results and everything else the agent reads can go there. The app cannot control that; the provider's policy does. Read [Connect an AI agent](/docs/integrations/mcp-agents/) before you allow a folder.

## What works without the internet

| Works offline | Needs the internet |
| --- | --- |
| Reading the card and its certificate | Signing a PDF (timestamp) |
| Checking a signed PDF or XML file | XAdES-T and XAdES-C |
| XAdES-BES signatures | Websites |
| Changing a PIN | Update check |
| The Bluetooth link to a phone | |

An offline check proves that the file has not changed and that the signature matches. It cannot tell you whether the certificate was revoked yesterday, and the report says so.

## See it yourself

Trust services use plain HTTP, so you can read the real request while you sign. On macOS or Linux:

```bash
sudo tcpdump -i any -X 'tcp port 80 and host tsp.pki.gov.md'
```

To build the same request without a card or a connection, and read what is in it:

```bash
HASH=$(printf 'example' | openssl dgst -sha256 -r | cut -d' ' -f1)
openssl ts -query -digest "$HASH" -sha256 -cert -no_nonce -out request.tsq
openssl ts -query -in request.tsq -text
```

The optional diagnostic log in the apps records the kind of service, the number of bytes and the time. It does not record addresses, names or contents.

## If you add a connection

1. Ask first whether the feature can work on the device.
2. Put trust-service requests in `TrustServices` (Swift, C#) or `MdTrustServices` (Kotlin), not in a screen.
3. Send the smallest thing that works, and prefer HTTPS. Add a plain HTTP exception for one host, never for all.
4. Keep demo mode and tests silent. `scripts/test-offline-macos.sh` runs the Apple suites with outside connections refused. Use the local timestamp server in the tests, not the public one.
5. Check what a new library sends by itself. Look at the merged Android manifest too.
6. Update this page, the [privacy policy](/privacy/) and the store privacy forms in the same change.

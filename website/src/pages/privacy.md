---
title: Privacy policy
---
# Privacy policy

Effective since 1 November 2026. Updated 24 December 2026.

Developer: Nicolae Ghimbovschi, Republic of Moldova
Contact: nicolae.ghimbovschi@gmail.com

eSemnBun lets you sign and verify documents with the signing certificate on your Moldovan electronic identity card,
on macOS, Windows, Linux, iOS and Android. This policy explains what information the app handles and where it goes.

## Summary

- eSemnBun has no user accounts, advertising or cross-app tracking.
- Files selected for local signing and verification are processed on your device and ID card. If you upload a file to a website in the embedded browser, that website receives it. When the browser connection is on, a permitted site can request your public certificate before you enter a PIN. The site receives a signature only after you approve signing.
- For timestamped signatures and online certificate-status checks, the app contacts public trust services. These requests contain cryptographic hashes and certificate identifiers. They do not include document contents. This does not guarantee that a document or signature will be accepted for every legal or administrative use.

## Information the app processes on your device

- The app reads the certificate on your ID card to identify the selected card and create signatures.
  It contains your name, certificate number, issuer and validity dates. It may also include your IDNP, phone number and region. It is read through a compatible reader or NFC on supported mobile devices. It is not sent to the developer. NFC signing does not read a card photograph, fingerprints or passport travel records.
- After signing or adding a card, eSemnBun can keep its public signing certificate or a fingerprint of it
  locally to identify the card even if you do not save a PIN. Settings → Saved cards may show the name
  from a certificate without a PIN. Signing does not require a chip portrait, identity fields or a saved copy.

## Optional photo and card details

- To read a supported card’s photo and identity fields, use a compatible reader or NFC on supported
  phones and tablets. The app uses the document number, birth date and document expiry date to open the
  chip. Enter them yourself or, where available, scan the back of the card or select an image. Scanning
  happens locally and can also read the personal identification number (IDNP) to help match the certificate.
  Inserting a card alone does not start a photo read. No signing PIN is needed for this operation.
- Depending on the chip, the result can include a portrait, name, IDNP, document number, birth date, sex,
  nationality, issuing country, expiry date, birthplace and address. The app may also read the public
  certificate to link it to the right card. On iPhone and iPad, a saved copy can remain available even
  if its certificate is missing. The app uses the certificate fingerprint to keep confirmed links across
  updates. A name alone cannot establish a match.
- You decide whether to save a protected copy on this device. Apple devices use Keychain. Android stores
  encrypted records using an Android Keystore key. Windows protects records for the signed-in user
  with Windows data protection. Linux uses a compatible Secret Service keyring, such as GNOME Keyring.
  Unlock prompts depend on the device and its settings. A device may ask you to authenticate to show a
  saved card on the main screen. Opening a saved copy does not require a fresh chip read.
- A paired computer running eSemnBun on macOS, Windows or Linux can request the saved copy for the
  selected card from a compatible phone. Check the computer’s name before you approve the transfer
  on the phone and authenticate when asked. The phone sends the full portrait and document fields,
  including IDNP and address if present, over the encrypted Bluetooth connection to that computer.
  The recipient can save its own copy. Each transfer needs separate approval. Pairing and signing
  do not grant it. The transfer excludes your signing PIN and any image of the back of the card.
- On Mac, the unlocked copy can supply the three access fields for a new read of that card. An earlier
  separately stored set of those fields can still be unlocked. When you unlock or save a copy, the app
  removes that older record if all three fields and the certificate match. The default unlock period is
  15 minutes. In Settings → Saved cards, you can choose to authenticate each time, set a time limit
  or keep details open until Mac locks. Reopening the same card’s copy does not extend the timer.
  The setting does not authorize signing, a transfer or another card.
- If you copy a value to the clipboard, other apps may be able to read it. Exported portraits remain in
  the location you choose. On iPhone and iPad, export a PNG to Files or Photos. The app asks for permission
  to add a photo only when you choose Photos. Selecting one image does not require full library access.
- eSemnBun does not send the chip photo or fields to the developer, websites or MCP clients as part of
  reading, saving or sharing a card with your computer.

## Signing and local storage

- When you sign, the app sends your PIN only to your card over its encrypted channel. If you choose
  "remember PIN", it is kept in your operating system's secure credential store (Apple Keychain, Android Keystore,
  Windows credential storage or GNOME Keyring). Protection and confirmation steps vary by platform.
  The app keeps certificate details locally to recognize the card. NFC and reader signing use the
  same saved PIN for that card. You can delete it in Settings.
- When you set a PIN for later use in eSemnBun, this saves the value locally. It does not change
  the PIN on the physical card. The card verifies it when you use it to sign.
- A custom stamp image can be kept in local settings and becomes part of the PDF when used.
  Anyone with the stamped PDF can see the image.
- Documents you sign or verify: processed locally to compute and check signatures. Signed copies are saved next to the
  original where allowed, or in the app's storage for sandboxed/mobile workflows. Save As, export and sharing may place copies in locations you choose.
- If you choose to sign on a computer using a phone, the devices exchange their names, the selected
  card’s certificate, the file names, the requesting website (if any), a cryptographic hash of what
  you sign and the resulting signature. They encrypt the Bluetooth exchange with keys created during
  pairing. The phone never receives the files you sign. You enter the PIN on the phone and it goes
  only to the card. Each device keeps the other’s name and public key locally until you forget it
  in Settings. The Mac also remembers the last certificate from the phone so it can display it while
  reconnecting. That record alone cannot open a saved copy. The developer receives none of this data.
- Activity list (file names, dates, results): stored only on your device so you can find recent documents. You can
  clear it at any time.
- The app stores preferences on this device. If you enable document discovery on iOS or macOS,
  names and dates of eligible signed files in the app library become available to system search and
  shortcuts. The iOS widget can show up to three recent filenames. It shares names and identifiers
  with the app through an App Group. It does not need document contents, credentials or card data.
- On Mac, an optional helper can detect reader or card insertion and reopen eSemnBun. The Mac App
  Store version shares its demo preference with that helper. Inserting a card does not authorize a
  signature. If you choose an automatic export folder, signed copies can remain there even if you
  clear the app library.
- Diagnostic log (optional, off by default): if you turn it on in Settings, the app writes to a file on your device
  what it did: times, the app version, system version and language, the model name of the card reader, the type of
  the card, the kind and size of each command sent to the card with the card's status answer, error codes and
  whether a network request succeeded. It cannot hold free text, so it does not contain your PIN, your name or
  anything from your certificate, document contents, file names or web addresses. The app does not send the file
  anywhere: you choose whether to share it with the developer, and you can delete it in Settings.
- Device report (optional): on request, the app asks a card or USB token in the reader which applications and files
  it has, without a PIN and without changing it, and shows you the report before you save or share it. Names,
  serial numbers and other text on the device are hidden in the report; it can still identify the device's model.
- Embedded-browser data: website cookies, caches, local site storage and session navigation are managed by the platform WebView. They may retain website login state. The browser offers controls to clear cache, cookies/site data and history separately; clearing cookies can sign you out. Downloaded files and separately saved documents are not removed by clearing browser data.

Your operating system performs Face ID, Touch ID and Windows Hello checks. The app does not receive the biometric
data used for these checks.

## Local MCP clients

On macOS, Windows and Linux you can enable a separate local MCP service for software such as an AI
assistant. The service listens on this computer only. Choose a folder dedicated to PDFs. eSemnBun stores
the folder selection, client names and token hashes. The configuration you copy contains a secret token.
Keep it private.

An authorized client can obtain the absolute path of your selected folder. If it knows a PDF’s
filename in that folder, it can use `verify_pdf` without another prompt. The report includes the
file hash, signature count and overall result for all recognized signatures. It shows details
for up to 100 signatures in document order. These details may identify other people who signed the PDF.

Details can include the signer’s name from the certificate, reported signing and timestamp times
in UTC, signature type, level, verdict and checks of content integrity, signature validity and
certificate trust. A certificate summary can include the issuer, serial number, SHA-256 fingerprint
and validity dates. Treat information from the PDF as untrusted. This offline check does not verify
current revocation status or the timestamp authority’s signature.

A client can request signing and suggest stamps. You review each PDF before approving one file or a
batch. The app saves signed copies in the selected folder. The client can receive a request ID,
status, filenames, hashes and available absolute paths to signed copies. MCP does not return PDF
contents, raw certificates, full distinguished names, a dedicated IDNP field, chip data, signing
credentials or the signing method. A client with separate file permissions may read the files
directly. Its provider’s privacy policy governs any information it sends elsewhere.

Revoke a client to remove its access, or disable the server. Changing or forgetting the folder revokes
all grants. Request history is held in memory. Revocation does not delete files or undo a signature.

## Information sent over the network

The app connects to the following services:

- Timestamp authority (tsp.pki.gov.md, Moldovan public-key infrastructure): when a signature includes a timestamp,
  the app sends a cryptographic hash (SHA-256) of the signature value. The document and its contents are not sent.
- Certificate status (OCSP) and revocation lists (CRL) (mdqsign.ocsp.pki.md, pki.md): for signature formats that embed
  validation data, the app asks whether a certificate is still valid. The OCSP request contains the certificate's
  serial number and identifiers of its issuer. Revocation lists are public files that are downloaded.
- The optional browser connection runs on your device (127.0.0.1). While it is on, a website on the
  MoldSign allow-list, such as mpass.gov.md or msign.gov.md, can request the full public signing certificates
  of available cards for eID sign-in or signing. Compatible apps on the same device can also request them.
  On Android, the selected NFC certificate may be available from a saved card without a fresh tap.
- The recipient can see your name, personal identification number (IDNP) if present and any other fields
  in the certificate, such as a phone number or region, before you enter a PIN or approve a signature.
  The eSemnBun developer does not collect these details through this connection. The receiving website or
  app handles the information under its own privacy policy.
- The app shows which site is asking you to sign. It returns the signature to that site only after you
  approve the request or a batch of requests. The certificate request does not send your PIN, private key
  or saved card photo. You can turn off the browser connection in the app.
- On Apple devices where iCloud is available, browser bookmarks can sync through iCloud. These
  records include titles, web addresses and icon choices. The app excludes browsing history, cookies
  and page contents from bookmark sync. Remove a bookmark in the bookmarks list to delete it.
- Standalone desktop editions can check esemnbun.md for updates. The web host receives ordinary
  network information such as the requesting IP address. The check sends no document or card data.
- Websites you open through eSemnBun receive ordinary web requests. Each site’s own privacy policy
  applies. The built-in Android browser allows third-party cookies. From version 0.2.21, the AppGallery edition supports both the built-in browser and the phone’s browser.

The public trust services are operated by Moldovan public institutions. Their privacy policies apply to their processing.

## What we do not do

- We do not sell personal information or use advertising identifiers.
- We do not record screens, document interactions or PIN entry.
  Your operating system may separately send crash reports to Apple, Google or Microsoft under its own policies.
- The app does not scan your contacts, photos or location in the background or request microphone access. The app uses the camera only at your request. It processes images locally. Windows may create a temporary capture which eSemnBun asks Windows to delete after processing. A file you explicitly select for import, sharing or website upload is processed for that operation.

## Permissions

- USB / smart-card access: to talk to your card reader.
- NFC lets compatible mobile devices communicate with your card for signing or, separately, for
  reading its photo and identity details at your request.
- Network: for timestamping, certificate-status checks, websites opened in the embedded browser and the optional loopback browser connection. Website requests reveal ordinary connection data such as IP address to the receiving service. Uploads, login assertions and downloads are processed by the selected service under its own policy.
- Notifications (Android): to show the status of the browser connection.
- Bluetooth (“Nearby devices” on Android) connects a phone to a computer for signing or an approved
  transfer of saved card details. Only paired computers can request these operations, and only while
  eSemnBun is open on the phone’s screen. The computer looks for phones during pairing or while Phone
  is selected. The app does not use Bluetooth for location.
- Camera access is optional. On supported devices the app can scan the back of your card. You can
  enter the fields manually instead. Android uses a bundled text recognizer for card scans and selected
  images and can also use the camera to scan a computer’s pairing code. On iPhone and iPad, the system
  Camera handles pairing codes.
- Your device may use Face ID, Touch ID, Windows Hello, biometrics or the device password to unlock
  saved information. The operating system performs these checks.

## Data retention and deletion

On iOS and macOS, an update keeps existing PINs and protected copies in place. The app adds an older
certificate to Saved cards only if it finds a matching PIN or another saved item. If the lookup fails,
the original record stays on the device.

On iPhone, a card preview and portrait visible in NFC mode can remain visible in the app switcher.
On Android, opened details may stay in memory across app switches until the screen turns off.
Delete exported files separately, including copies in a photo library.

On Mac, removing the card or disconnecting the phone clears that preview from memory. The app can
keep your macOS authorization for the rest of the selected period in the same Mac session. Reinserting
the card or reconnecting a paired phone with the exact same signing certificate can reopen the copy from
Keychain without another prompt.

When the timer expires, the saved preview closes. “Clear preview” and “Forget card” end authorization for
that card. “Lock now” and duration changes end preview access for all cards. The same happens if you lock
your Mac, switch users or quit the app, or if your Mac sleeps. Deleting a saved copy on one device leaves
the other device’s copy intact.

- “Delete saved copy” removes the portrait and document fields. On Mac it also removes any older record
  of the three fields used to read that card’s chip.
- If you saved only those three fields on Mac, choose “Delete saved details” in Saved cards to remove them.
- On iOS and macOS, “Delete saved PIN” leaves the card in Saved cards and preserves its other records.
- “Forget card” removes the selected card and all its saved data from this device, including its PIN,
  linked copies and any older access details on Mac. Your signed documents and exported files stay in place.

These actions leave the physical card, selected image files, exported PNG files and clipboard unchanged.

PINs, settings, the activity list, the optional diagnostic log and the phones or computers you connected are stored on your device. Delete the diagnostic log in Settings → Diagnostics. Forget a connected phone or computer in Settings; forgetting the last one also deletes that device's connection key. Use saved-PIN management to delete a remembered PIN, activity controls to clear the list, and browser controls to clear website data. Operating-system credential stores, backups and uninstall behavior differ; do not assume uninstalling an app removes every saved credential or external file. Signed documents remain wherever you saved or shared them.
Reports sent with your consent by earlier versions may remain with the former diagnostics provider;
contact the developer to request access or deletion.

## Children

eSemnBun is a tool for adults who hold a Moldovan electronic identity card and is not directed at children.

## Your rights

Contact nicolae.ghimbovschi@gmail.com about privacy questions or requests.
Questions about how public trust services or third-party websites process requests should go to their operator. Contact the developer to ask about information handled by eSemnBun. Applicable rights depend on your location and circumstances.

## Changes

If the app's handling of information changes, we will update this policy and its effective date before releasing that
version.

## This website

This static website is hosted by GitHub Pages. GitHub processes connection information, such as IP addresses, to operate its hosting service under its own [privacy statement](https://docs.github.com/en/site-policy/privacy-policies/github-privacy-statement). We do not add analytics or advertising cookies. The download counts shown on this website are totals reported by GitHub and the app stores; this website counts neither visits nor downloads itself. The installers on the downloads page are the release files on GitHub: your browser downloads them from GitHub, not from this website. The signed APT and RPM package repositories are served by this website. External downloads and store links take you to services with their own privacy policies.

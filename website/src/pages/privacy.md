---
title: Privacy policy
---
# Privacy policy


Effective: 1 November 2026.
Developer: Nicolae Ghimbovschi, Republic of Moldova
Contact: nicolae.ghimbovschi@gmail.com

eSemnBun lets you sign and verify documents with the signing certificate on your Moldovan electronic identity card,
on macOS, Windows, Linux, iOS and Android. This policy explains what information the app handles and where it goes.


SUMMARY

- eSemnBun has no user accounts, advertising or cross-app tracking.
- Files selected for local signing and verification are processed on your device and ID card. If you upload a file to a website in the embedded browser, that website receives it. Browser signing also returns the requested result to the requesting website after authorization.
- For timestamped signatures and online certificate-status checks, the app contacts public trust services. These requests contain cryptographic hashes and certificate identifiers rather than the document contents. This does not guarantee that a document or signature will be accepted for every legal or administrative use.


INFORMATION THE APP PROCESSES ON YOUR DEVICE

- The certificate on your ID card (your name, certificate number, issuer, validity): read from the card to show which
  card is selected and to create signatures. The app reads the certificate through a reader or NFC on supported mobile devices. NFC signing does not read a card photograph, fingerprints or passport travel records. The app does not send the certificate to the developer.
- On iOS and macOS, eSemnBun keeps the public signing certificate on your device after a successful
  signature, even if you don’t save your PIN. It also keeps the matching certificate when you read
  the card’s photo and details or identify the card for NFC signing. Settings → Saved cards can show
  your name from the certificate without a PIN. Signing never reads the portrait or document fields
  or opens a saved copy.
- On a supported iPhone, go to Settings → Saved cards → Read card. Choose NFC or a compatible reader. Scan the
  back of your card, choose a photo of it or enter the document number, date of birth and expiry date.
  The app reads the portrait and identity details from the chip only at your request. This requires no
  signing PIN. With NFC, the app then tries to read the public certificate from the same card. You can
  still view the portrait and details if the app cannot obtain a matching certificate.
- You can choose to save each card’s portrait and details in Keychain on this iPhone only. The app never
  saves a copy automatically or stores the three access fields separately. On the app’s main screen,
  the saved card preview stays hidden until you authenticate on your iPhone, for example with Face ID.
  A separate button opens the details. You don’t need the physical card to view a saved copy.
- On iPhone and iPad, saved photos and details appear in Saved cards even without a signing certificate.
  The app uses a certificate fingerprint stored in this device’s Keychain to keep confirmed links
  across updates. It can link a certificate to a copy when it recognizes the same document. A name
  alone cannot establish a match. The app can display the name from a protected copy while it’s unlocked.
- In the details view, you can copy an individual value to the local iPhone clipboard, where other apps
  may read it. You can also export the full-resolution portrait as a PNG to Files or Photos. The app asks
  for permission to add a photo only if you choose Photos. You control the exported copy.
- On macOS, you can use a contact reader to view your ID card photo and details. This is separate from signing
  and does not use your signing PIN. You can type the document number, your date of birth and the document’s
  expiry date. You can also choose a photo of the back of the card or show it to a camera connected to your Mac.
  Apple’s Vision framework reads these fields and your personal identification number (IDNP) from the image
  on your Mac. The app compares the IDNP with the one in the card’s certificate. The portrait from the chip
  appears on the card in the app. Choose “View details” to see your name, nationality, IDNP, place of
  birth and address, where available. The app processes the image and details locally, without uploading them or
  sharing them through the browser connection. It does not save the photo of the back of your card.
- On your Mac, you can request the portrait and details saved on a paired iPhone for the selected card.
  For each request, check the Mac’s name in eSemnBun on your iPhone, approve the transfer and authenticate
  on the iPhone. Only then does the iPhone send the selected copy directly to that Mac over an authenticated,
  encrypted Bluetooth connection. The cardholder must match the signing certificate. Pairing and signing
  never trigger a transfer.
- The Mac receives the full portrait and document fields such as your name, IDNP, document number, date
  of birth, expiry date and address where available. The iPhone sends neither the signing PIN nor a scan
  of the back of the card. The developer receives none of this data.
- After a chip read or transfer, you can choose “Save photo and details” to keep a copy in Keychain on this
  Mac. The app never saves it automatically. In Settings → Saved cards, choose “Preview” to open a copy
  without the card, even if the app no longer has its certificate. With the same card in a reader,
  you can also choose “Unlock details”.
  When a paired phone connects and reports the same signing certificate, your Mac can also prompt you
  to unlock its copy. Use Touch ID or your Mac password. Opening a local copy never starts a chip read or transfer.
- When you choose “Read from chip” with the same card in the reader, the app can reuse the document number,
  birth date and expiry date from the unlocked copy. It saves these fields only as part of that copy.
  Inserting the card alone never starts a read of the photo or document details.
- If you previously saved just the three fields, you can still unlock them for a fresh read of that card.
  When you unlock or save a copy, the app removes the separate record if it can confirm all three fields
  and the matching card certificate.
- By default, you can reopen the same card’s saved photo and details for 15 minutes after you unlock them.
  In Settings → Saved cards → Keep details unlocked, choose “Ask every time”, 1, 5, 15, 30 or 60 minutes,
  or “Until Mac locks”. Each card has its own authorization. Reopening the copy does not restart the timer.
  This setting has no effect on your signing PIN, transfers or iPhone authentication.
- On macOS, “Export photo…” saves the portrait from the chip as a PNG file. The file stays where you
  save it until you delete it separately. You can copy individual values to the macOS clipboard, where other
  apps may read them. Clearing the preview does not delete exported files or clear the clipboard.
- When you sign, the app sends your PIN only to your card over its encrypted channel. If you choose
  "remember PIN", it is kept in your operating system's secure credential store (Apple Keychain, Android Keystore,
  Windows credential storage or GNOME Keyring). Protection and confirmation steps vary by platform.
  The app keeps certificate details locally to recognize the card. NFC and reader signing use the
  same saved PIN for that card. You can delete it in Settings.
- On macOS you can also save a PIN before signing. On the Card screen, choose “Save PIN” and enter it twice.
  The app checks that the entries match. The card checks the PIN only when you use it to sign.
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
- Settings: stored only on your device.
- Embedded-browser data: website cookies, caches, local site storage and session navigation are managed by the platform WebView. They may retain website login state. The browser offers controls to clear cache, cookies/site data and history separately; clearing cookies can sign you out. Downloaded files and separately saved documents are not removed by clearing browser data.

Your operating system performs Face ID, Touch ID and Windows Hello checks. The app does not receive the biometric
data used for these checks.


INFORMATION SENT OVER THE NETWORK

The app connects to the following services:

- Timestamp authority (tsp.pki.gov.md, Moldovan public-key infrastructure): when a signature includes a timestamp,
  the app sends a cryptographic hash (SHA-256) of the signature value. The document and its contents are not sent.
- Certificate status (OCSP) and revocation lists (CRL) (mdqsign.ocsp.pki.md, pki.md): for signature formats that embed
  validation data, the app asks whether a certificate is still valid. The OCSP request contains the certificate's
  serial number and identifiers of its issuer. Revocation lists are public files that are downloaded.
- Browser connection (optional): the app can run a local service on your own device (127.0.0.1, not reachable from
  other devices) so that government e-signature websites such as msign.gov.md can ask for a signature. Only websites
  on the official MoldSign allow-list are accepted. The app requests authorization for the signing operation or a scoped batch and shows which website is asking and
  what will be signed. The resulting signature is returned only to that website, after your confirmation. You can
  switch this feature off in the app.
- In-app browser (macOS, iOS/iPadOS and Android): opens user-selected websites, including the available Moldovan service shortcuts. Each website's own
  privacy policy applies to what you do there.

The public trust services are operated by Moldovan public institutions. Their privacy policies apply to their processing.


WHAT WE DO NOT DO

- We do not sell personal information or use advertising identifiers.
- We do not record screens, document interactions or PIN entry.
  Your operating system may separately send crash reports to Apple, Google or Microsoft under its own policies.
- The app does not scan your contacts, photos or location in the background or request microphone access. The app uses the camera only at your request. It processes camera images in memory without saving or uploading them. A file you explicitly select for import, sharing or website upload is processed for that operation.


PERMISSIONS

- USB / smart-card access: to talk to your card reader.
- NFC lets supported mobile devices communicate with the card for signing. On iPhone, you can also choose
  NFC to read your portrait and identity details in “Card photo and details”.
- Network: for timestamping, certificate-status checks, websites opened in the embedded browser and the optional loopback browser connection. Website requests reveal ordinary connection data such as IP address to the receiving service. Uploads, login assertions and downloads are processed by the selected service under its own policy.
- Notifications (Android): to show the status of the browser connection.
- The app uses Bluetooth (“Nearby devices” on Android) to connect a phone for signing on a computer.
  A paired iPhone can also send a saved card photo and details to a Mac with your approval. Only paired
  computers can reach your phone, and only while eSemnBun is open on its screen. A computer looks for
  the phone only during pairing or while Phone is selected. The app does not use Bluetooth for location
  or to find other devices.
- Camera access is optional. On macOS, when you choose “Use camera”, the app automatically scans frames
  for the three lines on the back of your card. It stops the camera when the IDNP matches the one in the
  selected card’s certificate. You can choose a photo or enter the details manually without granting access.
  On iPhone, eSemnBun requests camera access only if you choose to scan the back of your card. It processes
  the frames on your iPhone without saving or uploading them. You can enter the details manually.
  On Android, the camera scans a computer’s connection code at your request. On iPhone and iPad, the system
  Camera handles this code. Pairing does not require camera access for eSemnBun.
- Your device may use Face ID, Touch ID or Windows Hello to unlock a saved PIN. Device owner authentication
  also protects saved card photos and details on iPhone and Mac, including any older access details on Mac.


DATA RETENTION AND DELETION

On iOS and macOS, an update keeps existing PINs and protected copies in place. The app adds an older
certificate to Saved cards only if it finds a matching PIN or another saved item. If the lookup fails,
the original record stays on the device.

On iPhone, putting the app in the background or locking the phone clears the unlocked document.
If the card was visible on the main screen in NFC mode, the app switcher may still show it with your photo.
You can delete each saved copy in the app. Delete exported portraits separately in Files or Photos.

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

PINs, settings, the activity list and the phones or computers you connected are stored on your device. Forget a connected phone or computer in Settings; forgetting the last one also deletes that device's connection key. Use saved-PIN management to delete a remembered PIN, activity controls to clear the list, and browser controls to clear website data. Operating-system credential stores, backups and uninstall behavior differ; do not assume uninstalling an app removes every saved credential or external file. Signed documents remain wherever you saved or shared them.
Reports sent with your consent by earlier versions may remain with the former diagnostics provider;
contact the developer to request access or deletion.


CHILDREN

eSemnBun is a tool for adults who hold a Moldovan electronic identity card and is not directed at children.


YOUR RIGHTS

Contact nicolae.ghimbovschi@gmail.com about privacy questions or requests.
Questions about how public trust services or third-party websites process requests should go to their operator. Contact the developer to ask about information handled by eSemnBun. Applicable rights depend on your location and circumstances.


CHANGES

If the app's handling of information changes, we will update this policy and its effective date before releasing that
version.


## This website

This static website is hosted by GitHub Pages. GitHub processes connection information, such as IP addresses, to operate its hosting service under its own [privacy statement](https://docs.github.com/en/site-policy/privacy-policies/github-privacy-statement). We do not add analytics or advertising cookies. The installers on the downloads page are the release files on GitHub: your browser downloads them from GitHub, not from this website. The signed APT and RPM package repositories are served by this website. External downloads and store links take you to services with their own privacy policies.

---
title: "Linux — illustrated desktop guide"
sidebar_position: 7
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Linux — illustrated desktop guide

To sign, use your eID and its signing PIN. A saved photo is optional. Verification works without the card.

Install the x86-64 desktop package for your distribution from [Downloads](/downloads/), then open eSemnBun from your application launcher. DEB/RPM/Flatpak desktop downloads open a graphical app; the package-manager CLI feeds and terminal archives install command-line tools. See the [Linux CLI guide](./linux-cli.md) for terminal commands. Use a compatible USB reader or a [paired phone](./linux/signing.md) with NFC. The private signing key remains on the card.

The host needs a running PC/SC service and CCID driver. Ubuntu: `sudo apt install pcscd libccid`. Fedora: `sudo dnf install pcsc-lite pcsc-lite-ccid`. Enable socket activation with `sudo systemctl enable --now pcscd.socket`. Run the desktop app in your graphical session; SSH reader-access policy can differ.

**Minimum requirements for the 0.2.26 x86-64 downloads**

| Edition | Minimum system or runtime |
| --- | --- |
| Native desktop DEB | Ubuntu 24.04+ / Debian 13+; GTK 4.14+, libadwaita 1.5+ and WebKitGTK 6.0 |
| Native desktop RPM | Fedora 40+ |
| CLI DEB / RPM | Ubuntu 24.04+ / Debian 13+ (DEB); Fedora 39+ (RPM) |
| CLI TAR.GZ | glibc 2.38+, libstdc++ with GLIBCXX 3.4.30+, OpenSSL 3, libxml2, zlib and pcsc-lite (`libpcsclite.so.1`); not Alpine/musl |
| Project’s Arch CLI package feed | glibc 2.39+ |
| Flatpak desktop | Flatpak and the GNOME 51 runtime, plus PC/SC on the host. A minimum host distribution version has not been verified. |

All published Linux downloads are x86-64 only. These are package and library requirements checked in the published 0.2.26 downloads, not a test matrix for every distribution version. Source builds can have different requirements.

## 1. Connect a reader

Connect the reader directly or through the appropriate USB adapter. No signing PIN is needed to discover the reader or read a certificate. A PC/SC service failure is different from an unplugged reader.

<GuideScreenshot src="/img/guide/linux/en/connect.png" alt="Connect a reader" steps={[{"text": "Open Sign.", "x": 41, "y": 4}, {"text": "Attach a compatible USB reader; read the connection prompt.", "x": 50, "y": 27}]} />

### USB tokens in 0.2.28

Compatible native ePass2003 and SafeNet eToken IDPrime profiles, including compatible Fusion devices, can sign directly. Check the [profiles and limits](/devices/); a model name alone does not establish support. In **Sign**, choose **Card reader or USB token**, connect the token and select its exact signing certificate before continuing.

If **Phone** is selected, switch to **Card reader or USB token** for a token connected to this computer. Keep the token connected until signing finishes.

## 2. Insert the card

Insert your electronic ID and wait for the certificate read. Check the holder and expiry before adding a signing request. Do not keep reconnecting while an operation is already running.

<GuideScreenshot src="/img/guide/linux/en/empty.png" alt="Insert the card" steps={[{"text": "Insert the card and wait for its holder and expiry.", "x": 50, "y": 27}]} />

## 3. Choose the intended identity

With several cards connected, select the correct holder in the carousel. Check the signing certificate’s expiry. The card can show your portrait once you read or unlock it. You can sign while the placeholder is visible.

<GuideScreenshot src="/img/guide/linux/en/cards-current.png" alt="Open Preferences from the application menu. Choose Cards and readers." steps={[{"text": "Choose Card reader to use a connected card.", "x": 50, "y": 18}, {"text": "Use the carousel to choose the intended card.", "x": 50, "y": 34}, {"text": "Scroll down to see the certificate and connected reader.", "x": 47, "y": 74}]} />

## 4. Add documents and prepare a batch

Choose or drop all the intended files into Sign. You can select multiple documents. Review every filename and remove unintended inputs before authorization. Drag/drop behavior depends on your file manager; choosing files remains available.

<GuideScreenshot src="/img/guide/linux/en/sign.png" alt="Add documents and prepare a batch" steps={[{"text": "Open Sign.", "x": 41, "y": 4}, {"text": "Choose files or drop them into the dashed area.", "x": 50, "y": 68}, {"text": "Use the row menu to remove an unintended file.", "x": 73, "y": 44}, {"text": "Choose Sign only when the complete queue is correct.", "x": 91, "y": 96}]} />

## 5. Choose the signature format

PDF signature is PAdES-T and stays inside the PDF. XML signature is XAdES-BES; XML with timestamp is XAdES-T; XML with validation data is XAdES-C. Timestamped/status-data formats need the corresponding network services. Detached XML must remain with its unchanged original.

<GuideScreenshot src="/img/guide/linux/en/format.png" alt="Choose the signature format" steps={[{"text": "Open the three-dot file menu.", "x": 70, "y": 44}, {"text": "Select the format requested by your recipient.", "x": 70, "y": 60}, {"text": "Remove an unintended file from the same menu.", "x": 73, "y": 76}]} />

## 6. Place an optional visible PDF stamp

Open the file menu and choose Add stamp. A visible stamp is optional and is not the cryptographic signature. Position it without covering important content. This sample PDF contains an explicit unsigned-example label.

<GuideScreenshot src="/img/guide/linux/en/stamp.png" alt="Place an optional visible PDF stamp" steps={[{"text": "Enable the stamp and choose its page mode.", "x": 79, "y": 19}, {"text": "Drag/resize the placement in the PDF preview.", "x": 22, "y": 44}, {"text": "Apply the placement, or cancel to leave the queue unchanged.", "x": 80, "y": 85}]} />

### Different page sizes

Choose one page, all pages or a page range. On a PDF with both portrait and landscape pages, check each selected page in the preview. Drag the stamp away from text and resize it from a corner. The artwork keeps its proportions. [Choose a custom image](./linux/preferences.md) in settings. A visible stamp alone cannot prove who signed.

To move the stamp on just one of several pages, turn off **Same place on every page**. Open that page and adjust its stamp. Leave the switch on to move all the stamps together.

## 7. Review and authorize the batch

Use the signing PIN for the selected card, not your Linux login password. Confirm the holder and whole file list before signing. A new batch requires another approval. Stop after an incorrect-PIN result and confirm the PIN; repeated guesses may block the card. The sample dialog disables saved-PIN access because it never uses a real keyring.

<GuideScreenshot src="/img/guide/linux/en/pin.png" alt="Review and authorize the batch" steps={[{"text": "Check the holder and listed filenames.", "x": 50, "y": 38}, {"text": "Enter the card PIN in the protected input.", "x": 50, "y": 53}, {"text": "Choose Sign; cancel if the request is unexpected.", "x": 59, "y": 64}]} />

## 8. Wait for signing and timestamping

Leave the reader connected until the result appears. Timestamp retrieval needs network access. A timestamp/network error differs from an incorrect PIN; read the specific error before another deliberate request.

<GuideScreenshot src="/img/guide/linux/en/progress.png" alt="Wait for signing and timestamping" steps={[{"text": "Wait for all current signing steps and the final result.", "x": 50, "y": 75}]} />

## 9. Locate the completed output

The app creates a separate output rather than replacing the input. Use the completed row to open/reveal the result. Retain the unchanged original with detached XML.

<GuideScreenshot src="/img/guide/linux/en/success.png" alt="Locate the completed output" steps={[{"text": "Open the file directly from its row.", "x": 72, "y": 40}, {"text": "Use the folder button to show the saved file in its folder.", "x": 80, "y": 40}]} />

## 10. Recover from a failed item

A batch may contain completed and failed items. Keep completed outputs, read the failed item’s message and correct the cause before starting a new deliberate request. There is no automatic PIN retry or repair of malformed input.

<GuideScreenshot src="/img/guide/linux/en/failure.png" alt="Recover from a failed item" steps={[{"text": "Read the affected file’s error before deciding on another request.", "x": 36, "y": 48}]} />

## 11. Verify a PDF

Verification needs neither a card nor a PIN. Open Verify and choose or drop a signed PDF/XML. Multiple selections are supported. Read every signature rather than relying on a filename or visual stamp. Checks run offline and do not establish current certificate revocation status.

<GuideScreenshot src="/img/guide/linux/en/verify.png" alt="Verify a PDF" steps={[{"text": "Open Verify and choose a signed file.", "x": 50, "y": 3}, {"text": "Read the overall result and number of signatures.", "x": 50, "y": 24}, {"text": "Inspect each author, integrity and trust check.", "x": 27, "y": 68}]} />

## 12. Inspect certificate and technical details

Scroll through the result, then expand Certificate details and Technical details. Integrity, cryptographic signature, certificate trust and timestamp are separate checks. Certificate issuer organization information is not the signer’s personal identifier.

<GuideScreenshot src="/img/guide/linux/en/certificate.png" alt="Inspect certificate and technical details" steps={[{"text": "Expand Certificate details to inspect the issuer and validity.", "x": 29, "y": 37}, {"text": "Read the fields for this signature. Select the heading again to collapse the details.", "x": 29, "y": 55}]} />

## 13. Recognize a modified document

An invalid result can mean the document bytes no longer match what was signed. Obtain an intact signed copy from the sender and verify that copy. Adding a stamp or renaming the file does not repair it.

<GuideScreenshot src="/img/guide/linux/en/invalid.png" alt="Recognize a modified document" steps={[{"text": "Read the invalid verdict.", "x": 49, "y": 22}, {"text": "Inspect the failed integrity/signature check.", "x": 47, "y": 63}]} />

## 14. Distinguish unconfirmed trust

An unconfirmed/unknown chain is different from proven document modification. Check integrity and signature separately, then apply your recipient’s certificate policy before relying on the file.

<GuideScreenshot src="/img/guide/linux/en/untrusted.png" alt="Distinguish unconfirmed trust" steps={[{"text": "Read the unconfirmed verdict.", "x": 48, "y": 22}, {"text": "Inspect the trust-chain check separately.", "x": 70, "y": 75}]} />

## 15. Recognize an unsigned file

No recognized signature means this file has no signature the app can verify. A scanned signature image or visible stamp is not a substitute. Ask for the actual electronic signed output.

<GuideScreenshot src="/img/guide/linux/en/unsigned.png" alt="Recognize an unsigned file" steps={[{"text": "Read the no-signature verdict before sending the file as signed.", "x": 49, "y": 22}]} />

## 16. Verify detached XML with its original

For detached XAdES, put the exact unchanged original beside the XML, using the name referenced by the signature, then select the XML again in Verify. This Linux version has no inline Choose originals picker: the original-file relationship is resolved from the XML’s folder. A missing original prevents a complete integrity conclusion.

<GuideScreenshot src="/img/guide/linux/en/verify.png" alt="Verify detached XML with its original" steps={[{"text": "Keep the detached XML and original together, then choose the XML again in Verify.", "x": 50, "y": 3}]} />

## 17. Find signed documents

In **Signed documents**, you can also find encrypted and decrypted files. Select a signed file to view signature details. An encrypted file offers decryption; its ciphertext is not sent to signature verification. Decrypted files retain their output type and can be opened or exported.

Documents contains a signed-output collection and separate operation History. Entries point to actual files and do not replace a backup. A missing or moved file needs to be selected again at its new location.

<GuideScreenshot src="/img/guide/linux/en/documents.png" alt="Find signed documents" steps={[{"text": "Select the filename to inspect its signing details.", "x": 28, "y": 23}, {"text": "Open the file directly from its row.", "x": 67, "y": 23}, {"text": "Use the folder button to show the saved file in its folder.", "x": 76, "y": 23}]} />

## 18. Open signing details

Select a saved filename to verify its current contents in the details window. The example uses a fictional signer and a self-signed certificate, so its trust chain is unknown. Open the document or its folder from the bottom of the window.

<GuideScreenshot src="/img/guide/linux/en/details.png" alt="Open signing details" steps={[{"text": "Read the verification outcome and check the signer.", "x": 37, "y": 36}, {"text": "Open the document or show it in its folder.", "x": 65, "y": 72}]} />

## 19. Clear history while keeping documents

Switch to History, choose Clear list and read the confirmation before accepting it. Clearing history removes operation entries, not signed files or the separate Signed documents collection. Return to Signed documents afterward.

<GuideScreenshot src="/img/guide/linux/en/history.png" alt="Clear history while keeping documents" steps={[{"text": "Select History to review recent operations.", "x": 14, "y": 10}, {"text": "Choose Clear list and confirm history-only removal.", "x": 73, "y": 18}]} />

<GuideScreenshot src="/img/guide/linux/en/history-confirm.png" alt="Clear history while keeping documents" start={3} steps={[{"x": 57, "y": 55, "text": "Read the history-only confirmation, then choose Clear list or Cancel. Signed documents remain available."}]} />

## 20. Choose language and appearance

Select a card in [**Preferences → Cards and devices**](./linux/saved-cards.md) to review its certificate, add a photo or manage the stored PIN. You can skip the photo and sign right away.

In **Preferences → General**, turn on **Demo mode** and confirm to try fictional cards and sample documents. The results are simulations and do not count as valid signatures. Return to the original window to sign with your own card.

<GuideScreenshot src="/img/guide/linux/en/settings-current.png" alt="Signing settings" caption="Signing settings" steps={[{"text": "Choose the signing method and open Saved cards.", "x": 24, "y": 47}]} />

### Use a custom stamp

Open the **Stamp** section of settings. Choose the coat of arms, no picture or a custom image. Select a PNG, JPEG or simple SVG and check the preview. Set the signing reason and choose whether the app name appears. Website requests use the standard reason.

<GuideScreenshot src="/img/guide/linux/en/stamp-settings.png" alt="Stamp settings" caption="Stamp settings" steps={[{"text": "Use Picture to choose your artwork.", "x": 74, "y": 40}]} />

### Check a reader

In **Diagnostics**, use the device report to check a reader or token without entering a PIN. The report identifies devices; signing still requires a supported profile and eligible certificate. Review the report before sharing it.

For an intermittent problem, turn on **Diagnostic log** in the same section, reproduce the issue once and switch logging off. Review the log before you share it. You can delete it here too.

## 21. Manage saved PINs and website access

Unlock the system keyring when asked. Save a PIN only on your own account. For website signing, check the browser connection in Preferences and keep the app running.

<GuideScreenshot src="/img/guide/linux/en/settings.png" alt="Preferences" caption="Preferences" steps={[{"text": "Open the device report under Diagnostics.", "x": 16, "y": 46}]} />

### USB tokens in 0.2.28

Open **Preferences → Cards and devices → USB tokens**. The stable **USB tokens** switch controls native profiles independently of optional installed clients. It starts on for a new installation and preserves an earlier explicit off choice after an update. Native ePass2003 and IDPrime do not require the experimental switch.

On supported desktop editions, **Installed client software** contains separate experimental opt-ins for the original SafeNet Java profile and ACS CryptoMate64. Compatible client software must already be installed. Where protected storage is available, these paths offer a choice to save the PIN. It is stored only after a successful operation with a verified signature. Saved client PINs stay separate from native token PINs and roles.

## 22. Keep the app available in the background

Scroll lower in Preferences for background and startup options. Run in background keeps the browser connection available after closing the window. Start at sign-in launches background detection. Show the app on card insertion works while the app is already running in the background; it is not a separate always-on reader service.

<GuideScreenshot src="/img/guide/linux/en/background.png" alt="Keep the app available in the background" steps={[{"text": "Choose background operation and startup if required.", "x": 68, "y": 42}, {"text": "Choose whether insertion should open the running app.", "x": 68, "y": 61}]} />

## 23. Find the version and update safely

Open the application menu → About eSemnBun to find the installed version and website. Use the application’s Check for updates command when available, or your original package channel. Install a compatible replacement package; the update check does not silently replace your app. Include app/OS versions and the reader model in support requests, never your PIN.

<GuideScreenshot src="/img/guide/linux/en/about.png" alt="Find the version and update safely" steps={[{"text": "Open About eSemnBun.", "x": 58, "y": 49}, {"text": "Read the version and website before requesting support.", "x": 50, "y": 56}]} />

## 24. Open help and application commands

The application menu contains Preferences, About, Check for Updates and Quit. Open [troubleshooting](/docs/troubleshooting) for online help. Closing the window may leave the app running when background mode is enabled; choose Quit to end it. For terminal automation continue with the Linux CLI guide.

<GuideScreenshot src="/img/guide/linux/en/menu.png" alt="Open help and application commands" steps={[{"text": "Open the application menu.", "x": 89, "y": 3}, {"text": "Choose the intended Preferences, Help, update or Quit action.", "x": 89, "y": 14}]} />

## 25. Approve a local MCP signing request

Use the desktop app with demo mode off. Keep it open while your client is connected.

1. Open **Preferences → General → Local automation → Local MCP server**. Select a dedicated folder. Authorized clients can use `get_pdf_folder` to see the absolute folder path and `verify_pdf` to check a PDF by name without another prompt. MCP cannot list the folder.
2. Put `Contract.pdf` directly in that folder. Use a regular PDF up to 32 MiB. Enable MCP and wait for the server to start.
3. Add a client. Choose a preset and give the client a name you’ll recognize. The presets cover Google Antigravity CLI, Claude Code, Cline CLI, Codex, Cursor, Gemini CLI, GitHub Copilot CLI, Kiro, OpenCode and Zed.
4. Create and copy the configuration. Merge the eSemnBun entry into the client’s private settings. For another Streamable HTTP client, use `http://127.0.0.1:18481/mcp` and paste the copied value, including `Bearer`, into its `Authorization` header.
5. Paste promptly. The app clears its copy from the clipboard after 60 seconds. Keep the secret out of chat. If you lose it, revoke the client and add it again.

<GuideScreenshot src="/img/guide/linux/en/mcp.png" alt="MCP" caption="MCP" steps={[{"text": "Choose a dedicated folder before enabling MCP.", "x": 19, "y": 46}]} />

### Review an MCP signing request

1. Try `verify_pdf` with `Contract.pdf` first. To sign, choose a card reader or paired phone in eSemnBun. Ask the client to prepare the file with `prepare_signing`. Give the exact filename without a folder path.
   For 2–10 PDFs totaling up to 32 MiB, ask the client to use `prepare_signing_batch` once. Preview each PDF and adjust its stamp separately. One approval covers the entire list.
2. You have five minutes to review the client name, document, pages and signer. If the client proposed a stamp, adjust its pages, size or position before approving. Reject any unexpected request.
3. Approve in eSemnBun. If using a phone, confirm on that phone. Never send a PIN to the client.
4. Check `get_job` for each saved `output_filename`. When `output_path` is available, have the agent verify the file against `output_sha256` before returning it. If a batch fails or is cancelled, some files may already be signed. Check the folder and never resubmit automatically.

Revoke individual clients to end their access. Changing or forgetting the folder revokes all clients and leaves your files in place.

## Use government websites in your own browser

Open **Browser** and choose a saved tile (including MPass) or enter a website address. The site opens in your default browser. To save a site in eSemnBun, copy its address, return to the app and choose **Bookmarks → Add bookmark**. Use **Manage bookmarks** to edit or remove saved sites. In Preferences, enable Browser connection and open the intended supported service on this same Linux machine. Keep eSemnBun running. Check the exact requesting site, document list, card and operation in the consent/PIN dialog before approving. Optional website stamps are configured separately. Enable legacy MoldSign Desktop access only for the client software you intend to use. The packaged HTTPS identity is used automatically; Import replaces it only when deliberately configured. Never bypass a browser certificate warning. If another bridge owns the ports, finish its operation and resolve the conflict before reconnecting. Website consent, keyring retrieval and live portal completion are not demonstrated by these isolated captures.

### USB token PIN saving

In the candidate apps on supported platforms, the app’s PIN prompt for native ePass2003 browser requests offers optional saving whenever protected storage is available, just as PDF signing does. Each USB website request still needs fresh consent and protected retrieval of a saved PIN. The app stores a newly entered browser PIN only after the matching operation succeeds and its signature is verified. This expanded saving flow in the browser remains pending focused acceptance.

The desktop SafeNet MPass route remains a release-gated candidate. With protected storage available, optional PIN saving uses a separate entry from native PDF PINs and roles, only after a successful operation whose signature eSemnBun verifies. Every sign-in still requires fresh consent and protected retrieval. Compatible SAC remains a separate installation and explicit opt-in. iOS and Android cannot use this desktop integration.

## Recover safely

No reader: check PC/SC, CCID, cable and adapter. Empty reader: insert/reinsert the card and wait. Wrong holder: select the right card before PIN entry. Incorrect or blocked PIN: stop and contact the card provider when necessary; eSemnBun cannot unblock it. Unavailable file: select the actual current file, not an old entry. Missing original: restore the unchanged detached original beside XML. For support use a fictional example and never send PINs, confidential documents or full identity-card data.

<!-- file-protection-guides -->

## Encrypt a file with a password

Open the main menu in the window header, then **Protect files → Encrypt**, **Decrypt** or **Remove file**. Select a file you can read; scroll the form when needed.

No card is needed. Create a password for this file and send it to the recipient through a separate trusted channel. This is not your card PIN. Encryption creates a separate output; keep the original until you have checked the result.

Choose **Password** and select AES-128, AES-192 or AES-256. AES-256 is the default. To encrypt for a recipient, choose **RSA certificate** and select their public encryption certificate (.cer or .der). By default, use a certificate intended for encryption. **Card public key compatibility** explicitly allows the card’s public RSA key. Exporting it or encrypting a file does not prove that the card can decrypt; the matching card must support the required private-key operation.

<GuideScreenshot src="/img/guide/linux/en/protect-password-light.png" alt="Encrypt a file with a password" steps={[{"text": "Choose the file to encrypt.", "x": 50, "y": 31}, {"text": "Select AES-128, AES-192 or AES-256. AES-256 is selected by default.", "x": 45, "y": 52}, {"text": "Enter and confirm a new file password.", "x": 31, "y": 64}, {"text": "Choose Encrypt, then save the encrypted copy.", "x": 50, "y": 85}]} />

<GuideScreenshot src="/img/guide/linux/en/protect-certificate-light.png" alt="Encrypt for an RSA recipient" steps={[{"text": "Select RSA certificate.", "x": 42.7, "y": 44}, {"text": "Choose the recipient’s public encryption certificate.", "x": 50.0, "y": 58}, {"text": "To encrypt for your own card, connect its reader and read its encryption certificate.", "x": 49.8, "y": 63}, {"text": "Use Card public key compatibility only when the workflow requires the card’s public RSA key.", "x": 36.5, "y": 53}]} />

Choose **Encrypt** or **Decrypt**, then **Save a copy** and select a new output location. After saving, the file appears in **Documents → Signed documents**. Use the close button in the window header when finished. The original is kept.

The **Signed documents** list also includes encrypted and decrypted files. Use the filename and operation label to identify the result. Encryption does not create a digital signature; encrypted files must be decrypted before you can open or verify their contents.

## Decrypt a received file

Open the main menu in the window header, then **Protect files → Encrypt**, **Decrypt** or **Remove file**. Select a file you can read; scroll the form when needed.

For a password-encrypted file, obtain the password from the sender through a separate trusted channel. The file specifies the AES key size. For an RSA-encrypted file, connect the card that holds the recipient’s matching encryption key, read the card and authorize decryption with its PIN.

<GuideScreenshot src="/img/guide/linux/en/protect-decrypt-light.png" alt="Decrypt a received file" steps={[{"text": "Choose the encrypted file. Its contents determine the decryption method.", "x": 50, "y": 31}, {"text": "For a password-encrypted file, enter the password supplied by the sender.", "x": 30, "y": 55}, {"text": "Choose Decrypt and save the result in a new file.", "x": 50, "y": 85}]} />

<GuideScreenshot src="/img/guide/linux/en/protect-rsa-decrypt-light.png" alt="For an RSA file, connect the recipient’s card and reader and choose Read my card. Authorize with that card’s PIN." steps={[{"text": "For an RSA file, connect the recipient’s card and reader and choose Read my card. Authorize with that card’s PIN.", "x": 49.7, "y": 60}]} />

Open and check the saved output before relying on it. MoldSign-compatible encryption does not authenticate file contents: successful decryption alone does not prove integrity or the correct password.

Choose **Encrypt** or **Decrypt**, then **Save a copy** and select a new output location. After saving, the file appears in **Documents → Signed documents**. Use the close button in the window header when finished. The original is kept.

The **Signed documents** list also includes encrypted and decrypted files. Use the filename and operation label to identify the result. Encryption does not create a digital signature; encrypted files must be decrypted before you can open or verify their contents.

## Remove a local file

Open the main menu in the window header, then **Protect files → Encrypt**, **Decrypt** or **Remove file**. Select a file you can read; scroll the form when needed.

Desktop only. This permanently removes one supported regular local file after confirmation. It cannot guarantee erasure from SSDs, snapshots, backups or other copies. Unsupported locations and links are refused. Mobile document providers do not support this operation.

<GuideScreenshot src="/img/guide/linux/en/protect-remove-light.png" alt="Remove a local file" steps={[{"text": "Choose the file and read its name and the removal warning.", "x": 50, "y": 31}, {"text": "Confirm removal only after checking the selected file.", "x": 36, "y": 80}, {"text": "Choose Remove file to complete the operation.", "x": 50, "y": 85}]} />

## Sign with the card on your phone

Use a paired phone to read your card when you have no reader on the computer. The phone returns the signature over Bluetooth. Documents stay on the computer. Enter the signing PIN only on the phone.

You need Bluetooth on both devices and eSemnBun on a phone that can sign with your card: an iPhone, or an Android phone with NFC or a USB reader.

1. Open **Sign** and choose **Phone** in the **Card reader / Phone** choice in the header bar. The first time, choose **Connect a phone…**. Turn Bluetooth on; if the system asks, allow eSemnBun to use it.
2. The computer shows a connection code. On an iPhone, open the Camera, point it at the code and open the eSemnBun link. On Android, open eSemnBun, then **Settings → Sign on a computer → Connect a computer**, and scan the code there. The code is valid for five minutes and works once.
3. Confirm on the phone, then type on the phone the six digits that the computer now shows. Connect only a phone you are holding.
4. Keep eSemnBun open on the phone while you sign. The status line under the card changes from **Open eSemnBun on ‹phone›** to **‹phone› is connected**. The card shown is the one chosen on the phone.
5. Add documents and sign as usual. Follow the status line: **Confirm on your phone**, **Hold the card to the phone**, then **Signing…**. For several documents the phone asks for the PIN once and for the card once per document.

The phone answers only while eSemnBun is open on its screen. If it is locked or another app is in front, the connection ends and the computer says so; open the app on the phone and try again. A wrong PIN is never tried again automatically.

While **Phone** is chosen, websites that sign through eSemnBun are offered the card on the phone, and only that card: in **Browser** and in another browser on this computer. The request appears on the phone with the website next to the computer's name. Approve it and type the PIN there; nothing is asked on the computer. For several documents from one site the phone asks once, then for the card once per document. Keep the eSemnBun window open on the computer: the phone is not looked for behind a closed window. A local automation request (MCP) follows the same choice: review and approve the PDF on the computer, then confirm on the phone and type the PIN there. File decryption still needs a card reader on this computer.

To remove a phone, use **Phone options** next to the choice or **Preferences → Phone for signing**, then **Forget ‹phone›**. On the phone, open **Settings → Sign on a computer** and choose **Forget** next to this computer. Forgetting the last phone also deletes this computer's connection key.

<GuideScreenshot src="/img/guide/linux/en/phone.png" alt="Phone connection" caption="Phone connection" steps={[{"text": "Choose Phone to sign with your paired device.", "x": 12, "y": 4}]} />

## Your card, photo and PIN

Signing and reading your photo are separate actions. You can sign without scanning the back. Reading the photo and personal details never needs the signing PIN.

Open **Preferences → Cards and devices**. Choose a card you used for signing or select **Add card** with the card in a connected reader. Check the name and certificate before you continue.

<GuideScreenshot src="/img/guide/linux/en/saved-pins.png" alt="Saved cards" caption="Saved cards" steps={[{"text": "Choose View details to unlock a saved photo.", "x": 18, "y": 28}]} />

### Add photo and details

Open the card’s photo and details. Choose the card reader to read the chip.

Scan all three lines at the bottom of the back of the card. You can also select a photo or enter the three values shown on the front. Check the document number, birth date and **document expiry**. The signing certificate can expire on a different date.

For automatic text recognition, install Tesseract 5 with English language data if prompted. Manual entry works without Tesseract.

Return the same card to the reader. Start the read, check the portrait and choose whether to save the copy. To use a paired phone instead, select the card on that phone, request its saved details and approve the transfer on the phone.

<GuideScreenshot src="/img/guide/linux/en/identity.png" alt="Photo and document details" caption="Photo and document details" steps={[{"text": "Check the document expiry against the date printed on the card.", "x": 79, "y": 74}]} />

### Save your signing PIN

With the matching card in the reader, choose **Set PIN**. Enter the existing signing PIN and unlock your system keyring if prompted. Saving it leaves the PIN on the card unchanged. The card checks the PIN when you sign.

After updating, look for your existing card first. If you see only a saved PIN or an earlier copy, insert the same card in your reader so the app can match its signing certificate. Check the holder before making changes.

### Preview or remove a card

You can unlock the saved copy without the card. Copy individual values or export the photo to a file. Set the unlock duration below the card list, or lock the details immediately when finished. The signing PIN is protected separately. To save it on this computer, insert the matching card, choose the PIN action and enter the existing signing PIN.

Deleting the saved PIN leaves the card and photo in place. Deleting the saved copy removes the photo and personal details. Removing the entire card also clears its saved PIN and associated data on this device. Signed documents and exported photos stay where you saved them.

To choose a preferred card, open its menu and set it as the default. If the system keyring is locked, unlock it before saving a PIN.

### Saved USB token PINs

When protected storage is available, saving a native token PIN is optional and off until you choose it. The saved credential belongs to the exact token, certificate and PIN role: **User PIN** and **Signature PIN** stay separate even if their values happen to match. Choose the correct role and certificate before approving. A dedicated signature PIN signs one document per operation. Manage or remove saved token PINs on the **USB tokens** settings page, including when the token is disconnected. Removing a saved PIN leaves the token PIN unchanged.

The PIN is stored in Secret Service only after a successful signature. Reuse requires explicit local confirmation; it does not promise a separate operating-system unlock prompt.

### Installed-client PINs

Where protected storage is available, desktop installed-client prompts also offer a choice to save the PIN. It is stored only after a successful operation with a verified signature. These entries stay separate from native token PINs and roles. Reuse does not bypass request approval or protected retrieval. The SAC MPass candidate remains release-gated and has its own entry; every sign-in still needs fresh consent and protected retrieval.

### Change the eID PIN

For an eligible eID in a reader connected to this device, open the selected card’s **Card options → Change PIN**. This action is also available from its settings or details. Token PIN changes are not available in eSemnBun.

---
title: Windows — desktop app
sidebar_position: 6
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Windows desktop app

Use Windows 10 version 1809 or later or Windows 11. To sign, use your eID and its signing PIN. A saved photo is optional. Verification works without the card.

## Install the appropriate edition

Use the **MSI** from [GitHub Releases](https://github.com/xfreebird/smartcard/releases/latest) for standalone installation, or install [eSemnBun from Microsoft Store](https://apps.microsoft.com/detail/9pdpr6rnt42s?hl=en-US&gl=MD). Choose the architecture listed for your machine in the release assets. An unsigned development MSIX can require a signing certificate and is not a substitute for the public MSI.

1. Run the MSI and complete the installation, or install from the store.
2. Open **eSemnBun** from Start. The main window appears on the first launch.
3. Connect the reader. The miniLector uses the Windows CCID driver and Smart Card service.
4. Insert the card and wait for its certificate. Check the holder and expiry before signing.

With several cards connected, select the correct holder in the carousel. Check the signing certificate’s expiry. The card can show your portrait once you read or unlock it. You can sign while the placeholder is visible.

### Choose and inspect your card

<GuideScreenshot src="/img/guide/windows/en/cards-current.png" alt="Open Settings and choose Cards and readers to inspect the selected holder, certificate and connected reader." steps={[{"text": "Open Settings and choose Cards and readers to inspect the selected holder, certificate and connected reader.", "x": 49, "y": 40}, {"text": "Use the card carousel to choose the intended holder before signing.", "x": 30, "y": 56}]} />

### USB tokens in 0.2.28

Compatible native ePass2003 and SafeNet eToken IDPrime profiles, including compatible Fusion devices, can sign directly. Check the [profiles and limits](/devices/); a model name alone does not establish support. In **Sign**, choose **Card reader or USB token**, connect the token and select its exact signing certificate before continuing.

If **Phone** is selected, switch to **Card reader or USB token** for a token connected to this computer. Keep the token connected until signing finishes.

## Sign documents from the app or Explorer

In **Sign**, drag documents to the dashed drop zone or choose **Choose files…**. Where the installed edition provides an Explorer context-menu integration, you can send selected files into eSemnBun from Explorer as well.

1. Add the files and check the format beside each one.
2. For PDFs, use **PAdES-T** to embed the signature in the PDF. XAdES produces XML; detached XML must be kept with the original document.
3. Confirm the selected identity, choose **Sign**, and review the authorization request before entering the card PIN or authenticating a saved entry.
4. Keep the reader connected until completion. Use the result actions to open or locate output files.

Batch authorization applies to the approved document list and selected card. If an item fails, inspect its error before retrying. Completed outputs should not be confused with unsigned inputs. See [signing formats and errors](/docs/signing).

### Prepare the signing batch

<GuideScreenshot src="/img/guide/windows/en/queue.png" alt="Prepare the signing batch" steps={[{"x": 90.59, "y": 71, "text": "Choose files or drop them into the dashed area."}, {"x": 33.764, "y": 54, "text": "Check the file format; use Stamp off to add an optional PDF stamp."}, {"x": 88.561, "y": 96, "text": "Check the selected card and choose Sign for the listed batch."}]} />

### Position a visible PDF stamp

<GuideScreenshot src="/img/guide/windows/en/stamp.png" alt="Position a visible PDF stamp" steps={[{"x": 18.542, "y": 85, "text": "Drag the stamp to move it and a corner to resize it. Its text follows the application language."}, {"x": 69.28, "y": 34, "text": "Choose the selected page or all pages; optionally reuse the placement for all queued PDFs."}, {"x": 93.635, "y": 96, "text": "Choose Apply to save the placement before signing."}]} />

### Review signing authorization

<GuideScreenshot src="/img/guide/windows/en/pin.png" alt="Review signing authorization" steps={[{"x": 50, "y": 41, "text": "Check the selected identity and the complete document list."}, {"x": 50, "y": 64, "text": "Enter the physical card’s signing PIN only after checking the request. Never guess or retry automatically."}]} />

### Locate completed outputs

<GuideScreenshot src="/img/guide/windows/en/success.png" alt="Locate completed outputs" steps={[{"text": "Open the file directly from its row.", "x": 80, "y": 21}, {"text": "Use the folder button to show the saved file in its folder.", "x": 90, "y": 21}]} />

### Different page sizes

Choose one page, all pages or a page range. On a PDF with both portrait and landscape pages, check each selected page in the preview. Drag the stamp away from text and resize it from a corner. The artwork keeps its proportions. [Choose a custom image](./windows/preferences.md) in settings. A visible stamp alone cannot prove who signed.

To move the stamp on just one of several pages, turn off **Same place on every page**. Open that page and adjust its stamp. Leave the switch on to move all the stamps together.

## Verify and inspect activity

Open **Verify** and choose or drop in a signed PDF/XML file. A detached XML signature also needs the original document. Inspect the signer, integrity, certificate chain, and available timestamp checks. A valid filename or green card status does not establish that a document signature is valid.

**Documents → History** records recent operations and provides actions for available files. Clearing history does not remove the signed documents themselves.

### Choose a document to verify

<GuideScreenshot src="/img/guide/windows/en/verify.png" alt="Choose a document to verify" steps={[{"x": 5.351, "y": 16, "text": "Open Verify. Verification needs no card or PIN."}, {"x": 60.148, "y": 28, "text": "Choose or drop the signed PDF or XML. Supply unchanged originals for detached XML when requested."}]} />

### Read the verification outcome

<GuideScreenshot src="/img/guide/windows/en/summary.png" alt="Read the verification outcome" steps={[{"x": 36.808, "y": 40, "text": "Check the overall outcome, then inspect each signature’s author and signing time."}, {"x": 42.897, "y": 85, "text": "Read the integrity, signature and trust checks individually. Scroll down for offline limits and certificate details."}]} />

### Inspect verification details

<GuideScreenshot src="/img/guide/windows/en/results.png" alt="Inspect verification details" steps={[{"text": "Expand Technical details to inspect the signature format and identifier.", "x": 44, "y": 48}, {"text": "Read the fields for this signature. Select the heading again to collapse the details.", "x": 49, "y": 65}]} />

## Settings, PINs, and tray controls

Select a card in [**Settings → Cards and devices**](./windows/saved-cards.md) to review its certificate, add a photo or manage the stored PIN. You can skip the photo and sign right away.

The tray icon gives access to the app and its actions. Closing the main window can leave eSemnBun running; use **Quit** when you intend to stop it. In Settings, configure whether to open at sign-in or when a reader/card is inserted. Enable the relevant option first, then reconnect the reader to check the behavior.

In **Settings**, turn on **Demo mode** and confirm to try fictional cards and sample documents. The results are simulations and do not count as valid signatures. Turn it off before signing with your own card. Open **About** for the installed version and website.

### Adjust language and appearance

<GuideScreenshot src="/img/guide/windows/en/settings-current.png" alt="Signing settings" caption="Signing settings" steps={[{"text": "Open Saved cards in Settings to manage your cards.", "x": 24, "y": 28}]} />

### Browser connection and local requests

<GuideScreenshot src="/img/guide/windows/en/lower.png" alt="Browser connection and local requests" steps={[{"x": 24.631, "y": 18, "text": "Enable Browser connection for the intended website on this computer."}, {"text": "To add a website stamp, open Stamp in Settings and enable the option for website signing."}]} />

### Find your installed version

<GuideScreenshot src="/img/guide/windows/en/about.png" alt="Find your installed version" steps={[{"x": 61.162, "y": 32, "text": "Open About in Settings and note the installed app version when reporting a problem."}]} />

### Use a custom stamp

Open the **Stamp** section of settings. Choose the coat of arms, no picture or a custom image. Select a PNG, JPEG or simple SVG and check the preview. Set the signing reason and choose whether the app name appears. Website requests use the standard reason.

<GuideScreenshot src="/img/guide/windows/en/stamp-settings.png" alt="Stamp settings" caption="Stamp settings" steps={[{"text": "Choose the image to show beside the stamp text.", "x": 74, "y": 36}]} />

### Check a reader

In **Diagnostics**, use the device report to check a reader or token without entering a PIN. The report identifies devices; signing still requires a supported profile and eligible certificate. Review the report before sharing it.

For an intermittent problem, turn on **Diagnostic log** in the same section, reproduce the issue once and switch logging off. Review the log before you share it. You can delete it here too.

### USB tokens in 0.2.28

Open **Settings → Cards and devices → USB tokens**. The stable **USB tokens** switch controls native profiles independently of optional installed clients. It starts on for a new installation and preserves an earlier explicit off choice after an update. Native ePass2003 and IDPrime do not require the experimental switch.

On supported desktop editions, **Installed client software** contains separate experimental opt-ins for the original SafeNet Java profile and ACS CryptoMate64. Compatible client software must already be installed. Where protected storage is available, these paths offer a choice to save the PIN. It is stored only after a successful operation with a verified signature. Saved client PINs stay separate from native token PINs and roles.

## Use the browser bridge

Open **Browser** and choose a saved tile (including MPass) or enter a website address. Choose **In app** or **External browser**. When the service is stopped, choose **Start and open** to continue to the selected site. On an open page, **Bookmarks → Save this page** fills in its title and address. Confirm the icon and save. If it is already saved, choose **Edit this bookmark**. From an external browser, copy the address and add it in eSemnBun. **Manage bookmarks** opens the saved list. **Add bookmark** opens a blank form. Choose an existing entry to edit it; confirm removal to delete it. The address bar stays in the top toolbar on Browser home and on the open page. Press **Ctrl+L** to select the address and **Enter** to open it.

Enable **Browser connection** in Settings. Open a supported service in a browser on the same Windows computer. When a request arrives, check its site, files, and selected card before authorization.

If another MoldSign server owns the ports, finish active vendor operations and use the offered conflict-resolution action where available. Only one bridge can use ports 18480/18443 at a time. If the browser asks for local-network access, grant it for the intended service so it can contact the local bridge. See [browser services](/docs/browser).

<GuideScreenshot src="/img/guide/windows/en/lower.png" alt="Browser connection" steps={[{"x": 25.138, "y": 18, "text": "Enable Browser connection only while using a supported website."}, {"text": "To add a website stamp, open Stamp in Settings and enable the option for website signing."}]} />

### USB token PIN saving

In the candidate apps on supported platforms, the app’s PIN prompt for native ePass2003 browser requests offers optional saving whenever protected storage is available, just as PDF signing does. Each USB website request still needs fresh consent and protected retrieval of a saved PIN. The app stores a newly entered browser PIN only after the matching operation succeeds and its signature is verified. This expanded saving flow in the browser remains pending focused acceptance.

The desktop SafeNet MPass route remains a release-gated candidate. With protected storage available, optional PIN saving uses a separate entry from native PDF PINs and roles, only after a successful operation whose signature eSemnBun verifies. Every sign-in still requires fresh consent and protected retrieval. Compatible SAC remains a separate installation and explicit opt-in. iOS and Android cannot use this desktop integration.

## Update or resolve a problem

Microsoft Store installations update through the store. Standalone builds offer update checks that lead to the download page; install the replacement MSI from the release.

| Symptom | Next step |
| --- | --- |
| Reader missing | Check Device Manager for the smart-card reader; reconnect it and verify the Smart Card service. |
| Certificate does not load | Reinsert the card and allow the read to finish. |
| Wrong identity | Select the intended card before entering its PIN. |
| Browser port occupied | Stop the competing recognized server, then reconnect. |
| Saved PIN unavailable | Use manual PIN entry and review Windows authentication/settings. |
| Document fails | Inspect its error, preserve the source, and correct the cause before retrying. |

Stop after an incorrect-PIN result and verify the PIN rather than guessing. Report app/Windows versions, MSI or Store edition, architecture, reader model, and reproduction steps. See [troubleshooting](/docs/troubleshooting).

### Recover when no reader is detected

<GuideScreenshot src="/img/guide/windows/en/none.png" alt="Recover when no reader is detected" steps={[{"x": 60.148, "y": 32, "text": "Read the connection guidance, reconnect the USB reader and insert the card."}, {"x": 88.561, "y": 13, "text": "Read the card again after correcting the connection. A PIN error requires a deliberate stop, not another guess."}]} />

## Find and open saved documents

In **Signed documents**, you can also find encrypted and decrypted files. Select a signed file to view signature details. An encrypted file offers decryption; its ciphertext is not sent to signature verification. Decrypted files retain their output type and can be opened or exported.

Choose a filename to inspect its signing details. The buttons beside it open the file and show its folder. The row menu offers verification and file protection. History lists recent operations. Clearing history keeps the saved files.

### Find signed documents

<GuideScreenshot src="/img/guide/windows/en/documents.png" alt="Find signed documents" steps={[{"text": "Select the filename to inspect its signing details.", "x": 38, "y": 23}, {"text": "Open the file directly from its row.", "x": 85, "y": 23}, {"text": "Use the folder button to show the saved file in its folder.", "x": 91, "y": 23}]} />

### Inspect a saved document

<GuideScreenshot src="/img/guide/windows/en/details.png" alt="Inspect a saved document" steps={[{"text": "Read the verification outcome and check the signer.", "x": 42, "y": 28}, {"text": "Choose Show document to locate the file.", "x": 47, "y": 87}]} />

## Approve local signing requests (MCP)

Use the desktop app with demo mode off. Keep it open while your client is connected.

1. Open **Settings → Local automation**. Select a dedicated folder. Authorized clients can use `get_pdf_folder` to see the absolute folder path and `verify_pdf` to check a PDF by name without another prompt. MCP cannot list the folder.
2. Put `Contract.pdf` directly in that folder. Use a regular PDF up to 32 MiB. Enable MCP and wait for the server to start.
3. Add a client. Choose a preset and give the client a name you’ll recognize. The presets cover Google Antigravity CLI, Claude Code, Cline CLI, Codex, Cursor, Gemini CLI, GitHub Copilot CLI, Kiro, OpenCode and Zed.
4. Create and copy the configuration. Merge the eSemnBun entry into the client’s private settings. For another Streamable HTTP client, use `http://127.0.0.1:18481/mcp` and paste the copied value, including `Bearer`, into its `Authorization` header.
5. Paste promptly. The app clears its copy from the clipboard after 60 seconds. Keep the secret out of chat. If you lose it, revoke the client and add it again.

<GuideScreenshot src="/img/guide/windows/en/mcp.png" alt="MCP" caption="MCP" steps={[{"text": "Review the list of clients and revoke access for any you no longer use.", "x": 19, "y": 48}]} />

### Review an MCP signing request

1. Try `verify_pdf` with `Contract.pdf` first. To sign, choose a card reader or paired phone in eSemnBun. Ask the client to prepare the file with `prepare_signing`. Give the exact filename without a folder path.
   For 2–10 PDFs totaling up to 32 MiB, ask the client to use `prepare_signing_batch` once. Preview each PDF and adjust its stamp separately. One approval covers the entire list.
2. You have five minutes to review the client name, document, pages and signer. If the client proposed a stamp, adjust its pages, size or position before approving. Reject any unexpected request.
3. Approve in eSemnBun. If using a phone, confirm on that phone. Never send a PIN to the client.
4. Check `get_job` for each saved `output_filename`. When `output_path` is available, have the agent verify the file against `output_sha256` before returning it. If a batch fails or is cancelled, some files may already be signed. Check the folder and never resubmit automatically.

Revoke individual clients to end their access. Changing or forgetting the folder revokes all clients and leaves your files in place.

## Encrypt a file with a password

Open **Protect files** at the bottom of the navigation bar and choose **Encrypt**, **Decrypt** or **Remove file**. Select a file you can read; scroll the form when needed.

No card is needed. Create a password for this file and send it to the recipient through a separate trusted channel. This is not your card PIN. Encryption creates a separate output; keep the original until you have checked the result.

Choose **Password** and select AES-128, AES-192 or AES-256. AES-256 is the default. To encrypt for a recipient, choose **RSA certificate** and select their public encryption certificate (.cer or .der). By default, use a certificate intended for encryption. **Card public key compatibility** explicitly allows the card’s public RSA key. Exporting it or encrypting a file does not prove that the card can decrypt; the matching card must support the required private-key operation.

<GuideScreenshot src="/img/guide/windows/en/protect-password-light.png" alt="Encrypt a file with a password" steps={[{"text": "Choose the file to encrypt.", "x": 36, "y": 29}, {"text": "Select AES-128, AES-192 or AES-256. AES-256 is selected by default.", "x": 59, "y": 50}, {"text": "Enter and confirm a new file password.", "x": 41, "y": 63}, {"text": "Choose Encrypt, then save the encrypted copy.", "x": 41, "y": 88}]} />

<GuideScreenshot src="/img/guide/windows/en/protect-certificate-light.png" alt="Encrypt for an RSA recipient" steps={[{"text": "Select RSA certificate.", "x": 47.7, "y": 41}, {"text": "Choose the recipient’s public encryption certificate.", "x": 39.6, "y": 60}, {"text": "To encrypt for your own card, connect its reader and read its encryption certificate.", "x": 35.7, "y": 66}, {"text": "Use Card public key compatibility only when the workflow requires the card’s public RSA key.", "x": 38.9, "y": 50}]} />

Choose **Encrypt** or **Decrypt**, then **Save a copy** and select a new output location. After saving, the file appears in **Documents → Signed documents**. Choose **Close** to close the completed operation. The original is kept.

The **Signed documents** list also includes encrypted and decrypted files. Use the filename and operation label to identify the result. Encryption does not create a digital signature; encrypted files must be decrypted before you can open or verify their contents.

## Decrypt a received file

Open **Protect files** at the bottom of the navigation bar and choose **Encrypt**, **Decrypt** or **Remove file**. Select a file you can read; scroll the form when needed.

For a password-encrypted file, obtain the password from the sender through a separate trusted channel. The file specifies the AES key size. For an RSA-encrypted file, connect the card that holds the recipient’s matching encryption key, read the card and authorize decryption with its PIN.

<GuideScreenshot src="/img/guide/windows/en/protect-decrypt-light.png" alt="Decrypt a received file" steps={[{"text": "Choose the encrypted file. Its contents determine the decryption method.", "x": 33, "y": 33}, {"text": "For a password-encrypted file, enter the password supplied by the sender.", "x": 40, "y": 60}, {"text": "Choose Decrypt and save the result in a new file.", "x": 39, "y": 84}]} />

<GuideScreenshot src="/img/guide/windows/en/protect-rsa-decrypt-light.png" alt="For an RSA file, connect the recipient’s card and reader and choose Read my card. Authorize with that card’s PIN." steps={[{"text": "For an RSA file, connect the recipient’s card and reader and choose Read my card. Authorize with that card’s PIN.", "x": 36.4, "y": 61}]} />

Open and check the saved output before relying on it. MoldSign-compatible encryption does not authenticate file contents: successful decryption alone does not prove integrity or the correct password.

Choose **Encrypt** or **Decrypt**, then **Save a copy** and select a new output location. After saving, the file appears in **Documents → Signed documents**. Choose **Close** to close the completed operation. The original is kept.

The **Signed documents** list also includes encrypted and decrypted files. Use the filename and operation label to identify the result. Encryption does not create a digital signature; encrypted files must be decrypted before you can open or verify their contents.

## Remove a local file

Open **Protect files** at the bottom of the navigation bar and choose **Encrypt**, **Decrypt** or **Remove file**. Select a file you can read; scroll the form when needed.

Desktop only. This permanently removes one supported regular local file after confirmation. It cannot guarantee erasure from SSDs, snapshots, backups or other copies. Unsupported locations and links are refused. Mobile document providers do not support this operation.

<GuideScreenshot src="/img/guide/windows/en/protect-remove-light.png" alt="Remove a local file" steps={[{"text": "Choose the file and read its name and the removal warning.", "x": 33, "y": 43}, {"text": "Confirm removal only after checking the selected file.", "x": 38, "y": 61}, {"text": "Choose Remove file to complete the operation.", "x": 39, "y": 74}]} />

## Sign with the card on your phone

Use a paired phone to read your card when you have no reader on the computer. The phone returns the signature over Bluetooth. Documents stay on the computer. Enter the signing PIN only on the phone.

You need Bluetooth on both devices and eSemnBun on a phone that can sign with your card: an iPhone, or an Android phone with NFC or a USB reader.

1. Open **Sign** and choose **Phone** in the **Card reader / Phone** choice in the title row of the Sign page. The first time, choose **Connect a phone…**. Turn Bluetooth on; if the system asks, allow eSemnBun to use it.
2. The computer shows a connection code. On an iPhone, open the Camera, point it at the code and open the eSemnBun link. On Android, open eSemnBun, then **Settings → Sign on a computer → Connect a computer**, and scan the code there. The code is valid for five minutes and works once.
3. Confirm on the phone, then type on the phone the six digits that the computer now shows. Connect only a phone you are holding.
4. Keep eSemnBun open on the phone while you sign. The status line under the card changes from **Open eSemnBun on ‹phone›** to **‹phone› is connected**. The card shown is the one chosen on the phone.
5. Add documents and sign as usual. Follow the status line: **Confirm on your phone**, **Hold the card to the phone**, then **Signing…**. For several documents the phone asks for the PIN once and for the card once per document.

The phone answers only while eSemnBun is open on its screen. If it is locked or another app is in front, the connection ends and the computer says so; open the app on the phone and try again. A wrong PIN is never tried again automatically.

While **Phone** is chosen, websites that sign through eSemnBun are offered the card on the phone, and only that card: in **Browser** and in another browser on this computer. The request appears on the phone with the website next to the computer's name. Approve it and type the PIN there; nothing is asked on the computer. For several documents from one site the phone asks once, then for the card once per document. Keep the eSemnBun window open on the computer: the phone is not looked for behind a closed window. A local automation request (MCP) follows the same choice: review and approve the PDF on the computer, then confirm on the phone and type the PIN there. File decryption still needs a card reader on this computer.

To remove a phone, use **Phone options** next to the choice or **Settings → Phone for signing**, then **Forget ‹phone›**. On the phone, open **Settings → Sign on a computer** and choose **Forget** next to this computer. Forgetting the last phone also deletes this computer's connection key.

## Your card, photo and PIN

Signing and reading your photo are separate actions. You can sign without scanning the back. Reading the photo and personal details never needs the signing PIN.

Open **Settings → Cards and devices**. Choose a card you used for signing or select **Add card** with the card in a connected reader. Check the name and certificate before you continue.

<GuideScreenshot src="/img/guide/windows/en/saved-cards.png" alt="Saved cards" caption="Saved cards" steps={[{"text": "Select Preview to open your saved copy.", "x": 84, "y": 31}]} />

### Add photo and details

Open the card’s photo and details. Choose the card reader to read the chip.

Scan all three lines at the bottom of the back of the card. You can also select a photo or enter the three values shown on the front. Check the document number, birth date and **document expiry**. The signing certificate can expire on a different date.

Return the same card to the reader. Start the read, check the portrait and choose whether to save the copy. To use a paired phone instead, select the card on that phone, request its saved details and approve the transfer on the phone.

<GuideScreenshot src="/img/guide/windows/en/identity.png" alt="Photo and document details" caption="Photo and document details" steps={[{"text": "Check the document expiry against the date printed on the card.", "x": 79, "y": 43}]} />

### Save your signing PIN

Choose **Save PIN** on the card and enter your current signing PIN twice. Windows Hello protects the saved PIN on this computer. Saving it leaves the PIN on the card unchanged. The card checks the PIN when you sign.

After updating, look for your existing card first. If you see only a saved PIN or an earlier copy, insert the same card in your reader so the app can match its signing certificate. Check the holder before making changes.

### Preview or remove a card

You can unlock the saved copy without the card. Copy individual values or export the photo to a file. Set the unlock duration below the card list, or lock the details immediately when finished. The signing PIN is protected separately. To save it on this computer, insert the matching card, choose the PIN action and enter the existing signing PIN.

Deleting the saved PIN leaves the card and photo in place. Deleting the saved copy removes the photo and personal details. Removing the entire card also clears its saved PIN and associated data on this device. Signed documents and exported photos stay where you saved them.

### Saved USB token PINs

When protected storage is available, saving a native token PIN is optional and off until you choose it. The saved credential belongs to the exact token, certificate and PIN role: **User PIN** and **Signature PIN** stay separate even if their values happen to match. Choose the correct role and certificate before approving. A dedicated signature PIN signs one document per operation. Manage or remove saved token PINs on the **USB tokens** settings page, including when the token is disconnected. Removing a saved PIN leaves the token PIN unchanged.

The PIN is stored only after a successful signature. Reuse requires device authentication when available.

### Installed-client PINs

Where protected storage is available, desktop installed-client prompts also offer a choice to save the PIN. It is stored only after a successful operation with a verified signature. These entries stay separate from native token PINs and roles. Reuse does not bypass request approval or protected retrieval. The SAC MPass candidate remains release-gated and has its own entry; every sign-in still needs fresh consent and protected retrieval.

### Change the eID PIN

For an eligible eID in a reader connected to this device, open the selected card’s **Card options → Change PIN**. This action is also available from its settings or details. Token PIN changes are not available in eSemnBun.

---
title: "macOS — illustrated desktop guide"
sidebar_position: 2
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# macOS — illustrated desktop guide

macOS 15+. To sign, use your eID and its signing PIN. A saved photo is optional. Verification works without the card.

## Install and connect your reader

Install eSemnBun from the Mac App Store or open the [DMG](/downloads/), drag eSemnBun to Applications and open the installed copy. Both editions include MCP. For terminal commands, install the [separate CLI](./macos-cli.md).

To sign, you need macOS 15 or later, a supported electronic ID and its signing PIN. For **Card reader or USB token**, connect a compatible USB reader to your Mac, using a USB-C adapter if needed. For **Phone**, pair a phone that can use your card over NFC or a compatible reader.

Both the Mac App Store and standalone editions detect compatible USB readers and inserted cards while eSemnBun is running. The Mac App Store edition also supports compatible websites in an external browser; using the built-in Browser is optional.

<GuideScreenshot src="/img/guide/macos/en/connect.png" alt="Install and connect your reader" steps={[{"x": 5, "y": 12, "text": "Open Sign in the sidebar."}, {"x": 59, "y": 26, "text": "Connect the USB reader. This empty state changes when the reader is detected."}]} />

### USB tokens in 0.2.28

Compatible native ePass2003 and SafeNet eToken IDPrime profiles, including compatible Fusion devices, can sign directly. Check the [profiles and limits](/devices/); a model name alone does not establish support. In **Sign**, choose **Card reader or USB token**, connect the token and select its exact signing certificate before continuing.

If **Phone** is selected, switch to **Card reader or USB token** for a token connected to this computer. Keep the token connected until signing finishes.

## Insert the card

The certificate is read without a PIN. Wait for the holder and expiry before starting a signature. The private signing key stays on the card.

<GuideScreenshot src="/img/guide/macos/en/empty-reader.png" alt="Insert the card" steps={[{"x": 59, "y": 26, "text": "Insert the card into the detected reader and leave it connected."}]} />

## Choose the identity and inspect its certificate

Check the name and certificate of the card selected for signing. The card shows a silhouette until you read or unlock its photo. Open **Settings → Cards & tokens → Connected devices** to inspect another card or token without changing the signer. To refresh the reader, use the control at the top right or the card’s context menu after the current operation finishes.

<GuideScreenshot src="/img/guide/macos/en/cards-current.png" alt="Open Card in the sidebar to inspect the holder and signing certificate." steps={[{"text": "Open Card in the sidebar to inspect the holder and signing certificate.", "x": 10, "y": 31}, {"text": "Expand Signing certificate to check its expiry.", "x": 63, "y": 22}]} />

## Add documents and choose their format

A PDF normally uses PAdES-T: the signature stays inside the PDF. Other files normally use detached XAdES-T: the XML and unchanged original belong together. Use the format control on a queued file when a recipient requires a different supported format. The row menu removes an unintended file.

<GuideScreenshot src="/img/guide/macos/en/sign.png" alt="Add documents and choose their format" steps={[{"x": 5, "y": 12, "text": "Open Sign."}, {"x": 67, "y": 61, "text": "Choose files, or drop files into the dashed area. Add the whole batch before signing."}, {"x": 40, "y": 51, "text": "Check each filename and its format. The PDF stamp control sits beside its format."}, {"x": 92, "y": 96, "text": "Check the selected card, then choose the floating Sign button at the bottom-right, or press ⌘Return. The button shows the batch size and stays visible while you scroll."}]} />

## Place a visible stamp on a PDF

Open Stamp off/Edit stamp on a queued PDF. A visible stamp is optional and does not replace the cryptographic signature. On a multipage PDF choose the page in the preview before applying.

Stamp text follows the selected app language (Romanian, English or Russian).

Open the **Stamp** tab in **Settings** to choose the reason for PDFs you sign in the app and whether to show the “Signed with eSemnBun” line. Use the coat of arms of Moldova, choose **No picture** or select a custom SVG, PNG or JPEG with the file picker.

<GuideScreenshot src="/img/guide/macos/en/stamp.png" alt="Place a visible stamp on a PDF" steps={[{"x": 95, "y": 11, "text": "Enable Visible stamp."}, {"x": 12, "y": 52, "text": "Drag the stamp to position it; drag a corner to resize it."}, {"x": 94, "y": 31, "text": "Choose the selected page or all pages; optionally apply the setting to all queued PDFs."}, {"x": 92, "y": 95, "text": "Choose Apply to return to the signing queue."}]} />

### Different page sizes

Choose one page, all pages or a page range. On a PDF with both portrait and landscape pages, check each selected page in the preview. Drag the stamp away from text and resize it from a corner. The artwork keeps its proportions. [Choose a custom image](./macos/preferences.md) in settings. A visible stamp alone cannot prove who signed.

To move the stamp on just one of several pages, turn off **Same place on every page**. Open that page and adjust its stamp. Leave the switch on to move all the stamps together.

## Authorize the displayed batch

Use the signing PIN of the selected physical card, not your Mac login password. Stop after an incorrect-PIN result and verify the identity/PIN before another deliberate attempt. The remaining-attempt counter is a card safety limit. A new batch asks again.

<GuideScreenshot src="/img/guide/macos/en/pin.png" alt="Authorize the displayed batch" steps={[{"x": 50, "y": 33, "text": "Check the holder and every listed document. Cancel if anything is unexpected."}, {"x": 50, "y": 49, "text": "Enter the card PIN in the protected boxes."}, {"x": 78, "y": 60, "text": "Choose Remember PIN only if you want this card’s PIN stored in Keychain and unlocked by device authentication."}, {"x": 85, "y": 75, "text": "Choose Sign after the PIN is complete; keep the reader connected until completion."}]} />

## Wait for signing and the timestamp

Leave the reader connected while the app signs and obtains a timestamp. Timestamp/network failures and malformed input are different from an incorrect PIN. Read the actual error before deciding what to do next.

<GuideScreenshot src="/img/guide/macos/en/progress.png" alt="Wait for signing and the timestamp" steps={[{"x": 59, "y": 46, "text": "Wait for the current signing step to finish."}]} />

## Find, preview and share the completed output

In **Sign**, find the completed files under **Signed documents**. Here and in **Documents**, click **Signatures** beside a signed file to see its signature details. Click **Preview** to view the file itself.

Standalone macOS normally writes a new file beside the source, with a signed suffix, without overwriting the original. The App Store edition uses its permitted storage and explicit export/share actions. Keep a detached XML together with its original.

In the Mac App Store edition, you can also choose a folder in **Settings → General → Documents** to automatically receive copies of signed documents. Choose the folder in the system dialog to grant access.

<GuideScreenshot src="/img/guide/macos/en/export-folder.png" alt="Choose a folder for automatic copies of signed documents from the Mac App Store edition." steps={[{"text": "Choose a folder for automatic copies of signed documents from the Mac App Store edition.", "x": 14, "y": 53}]} />

<GuideScreenshot src="/img/guide/macos/en/success.png" alt="Use Preview beside the completed filename. The adjacent controls save a copy, share the document or reveal it in Finder." steps={[{"text": "Use Preview beside the completed filename. The adjacent controls save a copy, share the document or reveal it in Finder.", "x": 73, "y": 50}]} />

## Recover from a failed document

A batch can contain successful and failed items. Keep completed outputs. Correct the failed input or connection before starting another deliberate operation; there is no automatic PIN retry. An unchanged malformed PDF will fail again.

<GuideScreenshot src="/img/guide/macos/en/file-error.png" alt="Recover from a failed document" steps={[{"x": 42, "y": 56, "text": "Read the error on the affected file; use its row menu to remove it if necessary."}]} />

## Verify a PDF and every signature

Verification does not require a reader or PIN. It checks the file you selected, not a visual stamp or a filename. Offline checks do not establish current certificate revocation status.

<GuideScreenshot src="/img/guide/macos/en/verify.png" alt="Read the document verdict first. Expand each signer to inspect that signature." steps={[{"text": "Read the document verdict first. Expand each signer to inspect that signature.", "x": 37, "y": 30}]} />

## Read integrity, trust and certificate details

A valid cryptographic signature, intact document, trusted chain and timestamp are separate checks. Scroll for all certificate and technical fields. Do not interpret an issuer’s registration number as the signer’s personal identifier.

<GuideScreenshot src="/img/guide/macos/en/certificate.png" alt="Open Certificate details to inspect the signer’s public certificate, issuer and fingerprint." steps={[{"text": "Open Certificate details to inspect the signer’s public certificate, issuer and fingerprint.", "x": 39, "y": 70}]} />

<GuideScreenshot src="/img/guide/macos/en/technical.png" alt="Expand Technical details under a signature to read the verification report. Select the same row again to collapse it." steps={[{"text": "Expand Technical details under a signature to read the verification report. Select the same row again to collapse it.", "x": 39, "y": 76}]} />

## Verify detached XML with its original

Add the XML in Verify. When the document digest cannot be checked, choose the original file(s) using the result’s Choose originals action. Supply the exact unchanged original, not the signed XML itself. Re-read the updated integrity result. An XML alone may be insufficient for a recipient.

<GuideScreenshot src="/img/guide/macos/en/verify-original.png" alt="Verify detached XML with its original" steps={[{"x": 38, "y": 13, "text": "Add the detached XML signature."}, {"x": 40, "y": 42, "text": "Read the missing-original/incomplete result and provide the original requested by the result."}]} />

## Recognize a modified or invalid signature

An invalid result is not repaired by renaming the file or adding a stamp. Request an intact signed copy from its sender and verify that copy.

<GuideScreenshot src="/img/guide/macos/en/verify-invalid.png" alt="Recognize a modified or invalid signature" steps={[{"x": 38, "y": 30, "text": "Read the document’s invalid status, then expand the author to identify the failed check."}]} />

## Distinguish unconfirmed trust

Unconfirmed trust is different from proven document modification. Read the signature and trust-chain details, and follow your recipient’s certificate policy before relying on the document.

<GuideScreenshot src="/img/guide/macos/en/verify-untrusted.png" alt="Distinguish unconfirmed trust" steps={[{"x": 54, "y": 30, "text": "Read the unconfirmed-trust status and expand its details."}]} />

## Recognize an unsigned document

A visible signature image or stamp is not proof of an electronic signature. If no recognized signature is present, ask for the actual signed output rather than a screenshot or scanned copy.

<GuideScreenshot src="/img/guide/macos/en/verify-unsigned.png" alt="Recognize an unsigned document" steps={[{"x": 43, "y": 30, "text": "Check the no-signature result before sharing the file as signed."}]} />

## Find a saved signed document

In **Documents → Signed documents**, you’ll find signed, encrypted and decrypted files. Click **Signatures** beside a signed file to see its signature details. Decrypt an encrypted file before checking its signatures. You can open or export the decrypted copy.

Documents and operation History are separate collections. Entries refer to files; if a file has moved or disappeared, choose the file again from its new location for verification.

<GuideScreenshot src="/img/guide/macos/en/documents.png" alt="Select a filename to inspect its signatures. Use the adjacent actions to preview or share the file." steps={[{"text": "Select a filename to inspect its signatures. Use the adjacent actions to preview or share the file.", "x": 88, "y": 18}]} />

Under **Signed documents** in Sign or Documents, choose **Signatures** beside a signed file to inspect the signatures without leaving the list.

## Inspect and hand off a saved document

The details modal uses the same verification presentation as Verify. Inspecting a saved document does not replace the files in the Verify workspace. Preview is a file preview, not a separate security validation.

<GuideScreenshot src="/img/guide/macos/en/details.png" alt="Expand a signer to see the checks. Use Preview or Share below the report." steps={[{"text": "Expand a signer to see the checks. Use Preview or Share below the report.", "x": 13, "y": 50}]} />

## Clear operation history while keeping documents

In **History**, click the trash button and confirm to clear only the operation list. Your files remain in **Signed documents**.

<GuideScreenshot src="/img/guide/macos/en/history.png" alt="Find the filename, outcome and date in History. Switch to Signed documents to act on an output file." steps={[{"text": "Find the filename, outcome and date in History. Switch to Signed documents to act on an output file.", "x": 42, "y": 10}]} />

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

## Set language, appearance and system discovery

In **Settings → General**, turn on **Demo mode** and confirm to try fictional cards and sample documents. The results are simulations and do not count as valid signatures. Turn it off before signing with your own card. You can also change the app language and appearance here.

Open **Settings → Cards & tokens**. Choose **Connected devices** to view a card or token, save its PIN or pair a phone. **USB tokens** manages token support and saved token PINs. **Saved ID cards** contains the ID cards stored on this Mac; use **Add ID card** to register one.

In **Settings → Stamp**, you can also turn on **Show stamp when signing on websites**. Websites use the standard signing reason.

For Spotlight/Siri discovery, enable Find signed documents in Siri and Spotlight. Only readable app-owned signed PDF/XML filenames and dates are exposed. Document bodies, certificate identities and PINs are not indexed. In standalone macOS this excludes arbitrary files beside your originals; only eligible app-owned imports qualify. Disable discovery to remove this index.

<GuideScreenshot src="/img/guide/macos/en/settings.png" alt="General settings" caption="Earlier General settings layout" steps={[{"text": "Choose the language and appearance in General.", "x": 92, "y": 34.6}]} />

Select a card in [**Settings → Cards & tokens → Saved ID cards**](./macos/saved-cards.md) to review its certificate, add a photo or manage its saved details. To view a connected card or token, save a PIN or pair a phone, open **Connected devices** in the same tab.

### Use a custom stamp

Open the **Stamp** section of settings. Choose the coat of arms, no picture or a custom image. Select a PNG, JPEG or simple SVG and check the preview. Set the signing reason and choose whether the app name appears. Website requests use the standard reason.

<GuideScreenshot src="/img/guide/macos/en/stamp-settings.png" alt="Stamp settings" caption="Stamp settings" steps={[{"text": "Check the picture in the preview.", "x": 74, "y": 48}]} />

### Check a reader

In **Diagnostics**, use the device report to check a reader or token without entering a PIN. The report identifies devices; signing still requires a supported profile and eligible certificate. Review the report before sharing it.

For an intermittent problem, turn on **Diagnostic log** in the same section, reproduce the issue once and switch logging off. Review the log before you share it. You can delete it here too.

<GuideScreenshot src="/img/guide/macos/en/diagnostics.png" alt="Diagnostics in General settings" caption="Diagnostics in General settings" steps={[{"text": "Use the device report to check a reader.", "x": 23, "y": 87}]} />

### USB tokens in 0.2.28

Open **Settings → Cards & tokens → USB tokens**. The stable **USB tokens** switch controls native profiles independently of optional installed clients. It starts on for a new installation and preserves an earlier explicit off choice after an update. Native ePass2003 and IDPrime do not require the experimental switch.

On supported desktop editions, **Installed client software** contains separate experimental opt-ins for the original SafeNet Java profile and ACS CryptoMate64. Compatible client software must already be installed. Where protected storage is available, these paths offer a choice to save the PIN. It is stored only after a successful operation with a verified signature. Saved client PINs stay separate from native token PINs and roles.

## Use Shortcuts and Siri

1. Open Apple **Shortcuts** and create a shortcut. In the action search, choose **eSemnBun**.
2. Add **Open Documents** to open the collection, **Prepare PDF for Signing** to stage a PDF, or **Verify PDF** to inspect PDF signatures offline. Supply a PDF to the file actions; the limit is 32 MiB.
3. Run the shortcut and review the foreground eSemnBun screen. Preparing a PDF does not sign it: connect the intended card and complete the normal Sign/PIN approval yourself.
4. Give the shortcut a memorable name and invoke it through Siri if Siri supports your system language and configuration. Inspect the full verification result in the app, including trust limitations.

The system’s suggested actions, newer Siri search/open presentation and language availability depend on your macOS/SDK version and Siri configuration. Live Siri invocation is not illustrated or claimed as validated here. No shortcut silently signs, changes a PIN or approves a website request.

## Find documents with Spotlight and resume with Handoff

1. Enable discovery in General as illustrated above. Sign an eligible app-owned PDF/XML and keep its file readable.
2. Open Spotlight with **⌘Space**, search its filename and select the eSemnBun result. The app opens the corresponding saved-document details when the entry is still eligible.
3. To resume on another Apple device, keep both devices signed into the same Apple Account with Bluetooth, Wi-Fi and Handoff enabled. Open Documents in eSemnBun, then use the system’s Handoff entry on the other device.
4. Handoff resumes **Documents navigation only**. It does not copy the file, transfer a PIN or continue a pending signature. Independently move the file through your chosen file-sharing method if needed.

Spotlight indexing is opt-in and limited; a file written beside its source by the standalone app is not automatically eligible.

## Approve a local automation request

### Connect a client to the built-in MCP server

The standalone and Mac App Store builds include this option. It’s off by default and works only while eSemnBun is running with Demo mode off. You don’t need the CLI.

1. Open **Settings → General → Local automation → Manage MCP…**. Click **Choose Folder…** and select a dedicated folder. Place the PDF directly in the folder (up to 32 MiB). Authorized clients can use `get_pdf_folder` to see the absolute folder path and `verify_pdf` to check a PDF by name without another prompt. MCP cannot list the folder.
2. Turn on **Enable MCP on this Mac**. Wait for **Running** before connecting a client.
3. Click **Add Client…** and choose your app from the **Client app** menu. Enter a unique **Client name** you’ll recognize on signing requests or keep the suggested name if one appears.
4. Follow the instructions for your app below. eSemnBun copies the secret token only once and clears it from the clipboard after 60 seconds. Keep it out of chats and shared files.
   - For Google Antigravity CLI (agy), Claude Code, Cline CLI, Codex, Cursor, Gemini CLI, GitHub Copilot CLI, Kiro, OpenCode (2.x) or Zed, open the private configuration file at the path shown. Click **Create and Copy** and merge the copied configuration into the file, keeping your existing settings.
   - If you chose **Other (Streamable HTTP)**, copy `http://127.0.0.1:18481/mcp` first. In the client, select Streamable HTTP, paste the server URL and add an `Authorization` header. Click **Create and Copy** in eSemnBun. Paste the entire copied value into that header. It already includes `Bearer`.
5. For signing, select your card reader or paired phone in eSemnBun and have your card ready. Ask the client to verify a PDF offline or prepare it for signing. Give the exact filename, such as `Contract.pdf`, without a folder path.

Signatures have no visible stamp by default. If you ask for one, the client can suggest only the pages, position and width.

> Prepare `Contract.pdf` for signing. Place a stamp near the bottom left of the last page, 40% of the page width.

For 2–10 PDFs totaling up to 32 MiB, ask the client to use `prepare_signing_batch` once. Preview each PDF and adjust its stamp separately. One approval covers the entire list.

### Review an MCP signing request

1. In **Review signing request** on the Mac, check the client name, each PDF page and the selected signer. Click **View details** to inspect the SHA-256 hashes of the PDF and signing certificate. You have five minutes to approve.
2. If the client suggested a stamp, edit it directly in the preview. Change the pages, drag the stamp to move it or drag a corner to resize it. The preview uses your local picture settings and the standard signing reason unless you choose another. Turn off **Show stamp in PDF** to sign without it.
3. Click **Reject** for an unexpected request. To sign, click **Approve signing** and follow the prompts in eSemnBun. If you selected **Phone**, confirm and enter your PIN on the phone.
4. Check `get_job` for each saved `output_filename`. When `output_path` is available, have the agent verify the file against `output_sha256` before returning it. If a batch fails or is cancelled, some files may already be signed. Check the folder and never resubmit automatically.

Only the requesting client can check the status or ask to cancel. The status stays `pending` until the outcome is final. Cancellation can’t undo signing already in progress.

Only eSemnBun shows your signing method, device status and PIN status. MCP never returns your PIN or the PDF contents. The client may share local paths, filenames, hashes and results with its provider.

Disconnect the client when finished. If you lose the token, choose **Revoke…** and add the client again. Changing the folder or choosing **Forget Folder…** turns off MCP and revokes all clients’ access.

<GuideScreenshot src="/img/guide/macos/en/mcp.png" alt="MCP" caption="MCP" steps={[{"text": "Choose a dedicated folder before enabling MCP.", "x": 19, "y": 62}]} />

<GuideScreenshot src="/img/guide/macos/en/mcp-client.png" alt="Client setup" caption="Client setup" steps={[{"text": "Choose the app that will request access.", "x": 76, "y": 24}]} />

<GuideScreenshot src="/img/guide/macos/en/mcp-review.png" alt="PDF approval" caption="PDF approval" steps={[{"text": "Check the document before signing.", "x": 23, "y": 28}]} />

## Browser settings and cleanup

1. Open **Settings → Browser connection** and enable responses when you need the local browser connection. Both the Mac App Store and standalone editions support the built-in Browser and compatible external browsers.
2. To use an external browser, keep eSemnBun running on the same Mac, connect the USB reader, insert your card and wait for its identity to appear. Visit a supported site and grant the browser’s requested local-network permission for that intended workflow. Review the site and selected identity in eSemnBun before approving a request.
3. If MoldSign occupies the ports, finish its operation and quit it. The standalone edition can offer a quit/reconnect action; in the Mac App Store edition, quit the conflicting app yourself, then retry the connection. For an unknown port owner, resolve the conflict before retrying. Never bypass a browser certificate warning.
4. In **Browser → bookmarks menu → Clear browsing data**, select cache, cookies and/or history, then confirm. Removing cookies can sign you out. It does not remove saved documents or saved PINs.

In **Settings → Stamp**, turn on **Show stamp when signing on websites** to choose the stamp position when a website requests a supported PDF signature. Website signing always uses the standard reason. The standalone edition additionally offers legacy desktop-client access; enable it only for the desktop software you intend to use. The Mac App Store edition does not accept browser requests containing arbitrary local file paths. See the [browser guide](/docs/browser) for service requirements.

<GuideScreenshot src="/img/guide/macos/en/bridge-settings.png" alt="Browser connection" caption="Browser connection" steps={[{"text": "Enable the connection before opening a website in another browser.", "x": 82, "y": 30}]} />

## Menu bar, startup, updates and help

1. Click the menu-bar eSemnBun icon to reopen the main window, Settings or About. Closing a window can leave the app running; choose **Quit** to end it.
2. In **Settings → General**, scroll to startup settings. Choose **Start at sign-in** if desired. If macOS asks for approval, use **System Settings → General → Login Items**.
3. Enable **Open the app when a reader or card is inserted** at first launch or in **Settings → General**, and approve the background item in System Settings if macOS asks. A separate helper then opens eSemnBun on insertion, even after Quit. This works in both the Mac App Store and standalone editions.
4. In standalone installations, use **Check for updates** and install the newer DMG. App Store copies update through the App Store. Keep the same distribution when updating.
5. Use **About eSemnBun** to find the installed version; use Help or the [support page](/support) with app/macOS version, reader/adapter model and reproduction steps. Never send a PIN.

<GuideScreenshot src="/img/guide/macos/en/onboarding.png" alt="Choose whether to start at sign-in or open eSemnBun when a reader or card is inserted. You can change either setting later." steps={[{"text": "Choose whether to start at sign-in or open eSemnBun when a reader or card is inserted. You can change either setting later.", "x": 37, "y": 51}]} />

<GuideScreenshot src="/img/guide/macos/en/menu-bar.png" alt="Open eSemnBun from the menu bar to check the current card and access recent documents." steps={[{"text": "Check the card in the menu bar and choose Sign or Verify.", "x": 23, "y": 56}]} />

## Recover safely

| What you see | Next action |
| --- | --- |
| No reader | Reconnect the compatible reader/adapter; try a direct USB connection. |
| Reader detected, no card | Insert/reinsert the card and wait for its certificate. |
| Card read error | Reinsert the card and inspect the error before another operation. |
| Wrong holder | Select the correct card before PIN entry. |
| Incorrect PIN / few attempts left | Stop and confirm the PIN; repeated guesses can block the card. |
| File moved / unavailable | Select its new location for verification; a missing file is not an invalid signature. |
| Store edition cannot write beside input | Use its Export/Share destination controls. |
| No Spotlight result | Check opt-in, app ownership, file readability and indexing time. |

For signing with a reader and verifying from Terminal, see the [macOS CLI guide](./macos-cli.md).

<!-- file-protection-guides -->

## Encrypt a file with a password

In **Documents**, select **Protect files** in the toolbar. In the form, choose **Encrypt** or **Decrypt**, then select a file you can read.

No card is needed. Create a password for this file and send it to the recipient through a separate trusted channel. This is not your card PIN. Encryption creates a separate output; keep the original until you have checked the result.

Choose **Password** and select AES-128, AES-192 or AES-256. AES-256 is the default. To encrypt for a recipient, choose **RSA certificate** and select their public encryption certificate (.cer or .der). By default, use a certificate intended for encryption. **Card public key compatibility** explicitly allows the card’s public RSA key. Exporting it or encrypting a file does not prove that the card can decrypt; the matching card must support the required private-key operation.

<GuideScreenshot src="/img/guide/macos/en/documents-protection-light.png" alt="In Documents, open Protect files using the shield in the toolbar." steps={[{"text": "Open Protect files in the Documents toolbar.", "x": 91, "y": 11}]} />

<GuideScreenshot src="/img/guide/macos/en/protect-password-light.png" alt="Select the source file and Password. Choose the AES key size, enter and confirm a password, then choose Encrypt." steps={[{"text": "Select the source file and Password. Choose the AES key size, enter and confirm a password, then choose Encrypt.", "x": 81, "y": 57}]} />

<GuideScreenshot src="/img/guide/macos/en/protect-certificate-light.png" alt="Choose RSA certificate, then select the recipient’s public encryption certificate. Encryption does not require the recipient’s PIN." steps={[{"text": "Choose RSA certificate, then select the recipient’s public encryption certificate. Encryption does not require the recipient’s PIN.", "x": 29.5, "y": 60.7}, {"text": "Use Card public key compatibility only when the workflow requires the card’s public RSA key.", "x": 24.5, "y": 49.1}]} />

<GuideScreenshot src="/img/guide/macos/en/protect-complete-light.png" alt="The result is saved in Documents. Choose Save a copy to export it, or Done to return." steps={[{"text": "The result is saved in Documents. Choose Save a copy to export it, or Done to return.", "x": 50, "y": 66}]} />

Choose **Encrypt** or **Decrypt**. The new output is saved automatically in **Documents → Signed documents**. Choose **Done** to return, or **Save a copy** to export it to Files or another location. The original is kept.

The **Signed documents** list also includes encrypted and decrypted files. Use the filename and operation label to identify the result. Encryption alone does not sign a file. Decrypt it before opening or verifying its contents.

## Decrypt a received file

In **Documents**, select **Protect files** in the toolbar. In the form, choose **Encrypt** or **Decrypt**, then select a file you can read.

For a password-encrypted file, obtain the password from the sender through a separate trusted channel. The file specifies the AES key size. For an RSA-encrypted file in the app, connect the card that holds the recipient’s matching encryption key, read the card and authorize decryption with its PIN.

<GuideScreenshot src="/img/guide/macos/en/documents-protection-light.png" alt="In Documents, open Protect files using the shield in the toolbar." steps={[{"text": "Open Protect files in the Documents toolbar.", "x": 91, "y": 11}]} />

<GuideScreenshot src="/img/guide/macos/en/protect-decrypt-light.png" alt="Select the encrypted file. When Password appears, enter the password the sender shared separately and choose Decrypt." steps={[{"text": "Select the encrypted file. When Password appears, enter the password the sender shared separately and choose Decrypt.", "x": 89, "y": 50}]} />

<GuideScreenshot src="/img/guide/macos/en/protect-rsa-decrypt.png" alt="For an RSA file, connect the recipient’s card and reader and choose Read my card. Authorize with that card’s PIN." steps={[{"text": "For an RSA file, connect the recipient’s card and reader and choose Read my card. Authorize with that card’s PIN.", "x": 20.3, "y": 57}]} />

<GuideScreenshot src="/img/guide/macos/en/protect-decrypt-complete-light.png" alt="The result is saved in Documents. Choose Save a copy to export it, or Done to return." steps={[{"text": "The result is saved in Documents. Choose Save a copy to export it, or Done to return.", "x": 50, "y": 66}]} />

Open and check the saved output before relying on it. MoldSign-compatible encryption does not authenticate file contents: successful decryption alone does not prove integrity or the correct password.

Choose **Encrypt** or **Decrypt**. The new output is saved automatically in **Documents → Signed documents**. Choose **Done** to return, or **Save a copy** to export it to Files or another location. The original is kept.

The **Signed documents** list also includes encrypted and decrypted files. Use the filename and operation label to identify the result. Encryption alone does not sign a file. Decrypt it before opening or verifying its contents.

## Remove a local file

In **Documents**, select **Protect files** in the toolbar. Choose **Remove file** and select the file to remove.

Desktop only. This permanently removes one supported regular local file after confirmation. It cannot guarantee erasure from SSDs, snapshots, backups or other copies. Unsupported locations and links are refused. Mobile document providers do not support this operation.

<GuideScreenshot src="/img/guide/macos/en/protect-remove-light.png" alt="Confirm the exact filename before choosing Remove file. The app asks for confirmation before removal." steps={[{"text": "Confirm the exact filename before choosing Remove file. The app asks for confirmation before removal.", "x": 50, "y": 95}]} />

## Sign with the card on your phone

A paired phone uses your card and returns the signature over Bluetooth. Your documents stay on the Mac. You enter the signing PIN only on the phone.

Turn on Bluetooth on both devices. Your iPhone or Android phone needs eSemnBun and either NFC or a compatible reader.

1. Choose **Phone** in the **Sign** toolbar, or open **Settings → Cards & tokens → Connected devices** and choose **Phone**. Click **Connect a phone…** and allow Bluetooth access if asked.
2. The computer shows a connection code. On an iPhone, open the Camera, point it at the code and open the eSemnBun link. On Android, open eSemnBun, then **Settings → Sign on a computer → Connect a computer**, and scan the code there. The code is valid for five minutes and works once.
3. Confirm on the phone, then type on the phone the six digits that the computer now shows. Connect only a phone you are holding.
4. Keep eSemnBun open on the phone while you sign. The status line under the card changes from **Open eSemnBun on ‹phone›** to **‹phone› is connected**. The card shown is the one chosen on the phone.
5. Add documents and sign as usual. Follow the status line: **Confirm on your phone**, **Hold the card to the phone**, then **Signing…**. For several documents the phone asks for the PIN once and for the card once per document.

The phone answers only while eSemnBun is open on its screen. If it is locked or another app is in front, the connection ends and the computer says so; open the app on the phone and try again. A wrong PIN is never tried again automatically.

While **Phone** is chosen, websites that sign through eSemnBun are offered the card on the phone, and only that card: in **Browser** and in another browser on this computer. The request appears on the phone with the website next to the computer's name. Approve it and type the PIN there; nothing is asked on the computer. For several documents from one site the phone asks once, then for the card once per document. A local automation request (MCP) follows the same choice: review and approve the PDF on the computer, then confirm on the phone and type the PIN there. File decryption still needs a card reader on this computer.

To remove a phone, open **Phone options** and choose **Forget ‹phone›**. On the phone, open **Settings → Sign on a computer** and choose **Forget** next to this computer. Forgetting the last phone also deletes this computer’s connection key.

<GuideScreenshot src="/img/guide/macos/en/phone.png" alt="Phone connection" caption="Phone connection" steps={[{"text": "Select Connect a phone to pair a phone.", "x": 59, "y": 71}]} />

## Your card, photo and PIN

Signing and reading your photo are separate actions. You can sign without scanning the back. Reading the photo and personal details never needs the signing PIN.

<GuideScreenshot src="/img/guide/macos/en/saved-cards.png" alt="Saved cards" caption="Saved cards" steps={[{"text": "Choose Preview to unlock the saved photo and details.", "x": 77, "y": 35}]} />

### Add a card or its photo and details

After you sign successfully with a reader connected to this Mac, the card appears in **Settings → Cards & tokens → Saved ID cards** even if you leave the PIN unsaved. Signing with a phone doesn’t add the card automatically on the Mac.

Click **Add ID card** to register a card without signing. If the card is already listed and needs a photo, expand it and click **Add details**. Both let you choose **Card reader** or **Phone**. This changes the signing method throughout the app. Neither action requires a signing PIN.

**Card reader**

1. Insert the card, select its reader if several are connected and click **Read card** to open the scanner.
2. Show the back of the card to the camera, choose a photo of it or enter the document number, birth date and expiry date. Check all three values.
3. Put the same card back in the reader if you removed it. Click **Read card** again and leave the card in place until the photo appears.

**Phone**

1. Keep eSemnBun open on the paired phone. Wait for the connection and check the card selected on the phone. The Mac uses the signing certificate sent over that live connection.
2. To register a new card, click **Add ID card**. The Mac saves only its signing certificate and closes the window. The photo and PIN stay on the phone.
3. To see the photo afterwards, expand that card in **Saved ID cards**. If the Mac already has a copy, choose **Preview** and unlock it. Otherwise, click **Add details** and choose **Phone**.
4. To request the saved copy from your iPhone, choose **Get details from iPhone**. On your iPhone, check the Mac’s name, approve the transfer and authenticate.

If you read the chip or received a copy from an iPhone, review the result. Choose **Save photo and details** only if you want a protected copy in Keychain on this Mac.

### Manage a saved card

Expand a card under **On this Mac**. Check the card reference and, if available, expand **Signing certificate** to check its expiry. Opening this entry keeps your current signer selected.

- In **Photo and details**, click **Preview** to open your saved copy without reading the chip. Use Touch ID or your Mac password when prompted. This works without the card, even if the app only shows a card reference.
- For a fresh read, insert the same card, open its details on the **Card** tab and choose **Read from chip**. The app can reuse the document number, birth date and expiry date from the unlocked copy, so you can skip scanning the back.
- To save a **Signing PIN** on this Mac, open **Settings → Cards & tokens → Connected devices**, select the matching card and click **Save PIN**. Enter it twice. When signing with **Phone**, the PIN stays on the phone.

Click the **…** next to the card name to open **Card options**. Choose what to remove and confirm.

- **Delete saved PIN** keeps the card and its other saved details.
- **Delete saved copy** removes the photo and document details, including any fields previously saved separately for chip reads.
- **Delete saved details** appears if you saved only the three fields for chip reads. You can still use them to read the same card until you delete them.
- **Forget card** removes the card and all its saved data from this Mac. **Your signed documents and exported files stay where you saved them.**

If you have several saved PINs, **Delete all PINs** appears below the list.

### Choose when to unlock again

At the bottom of **Settings → Cards & tokens → Saved ID cards**, set **Keep details unlocked** to **Ask every time**, 1, 5, 15, 30 or 60 minutes, or **Until Mac locks**. The default is 15 minutes from each card’s first unlock. Reopening the copy doesn’t restart the timer. **Lock now** locks all saved copies. This setting never unlocks a signing PIN.

<GuideScreenshot src="/img/guide/macos/en/identity.png" alt="Photo and document details" caption="Photo and document details" steps={[{"text": "Check the document expiry against the date printed on the card.", "x": 79, "y": 51}]} />

### Saved USB token PINs

When protected storage is available, saving a native token PIN is optional and off until you choose it. The saved credential belongs to the exact token, certificate and PIN role: **User PIN** and **Signature PIN** stay separate even if their values happen to match. Choose the correct role and certificate before approving. A dedicated signature PIN signs one document per operation. Manage or remove saved token PINs on the **USB tokens** settings page, including when the token is disconnected. Removing a saved PIN leaves the token PIN unchanged.

Open **Settings → Cards & tokens → Connected devices** to save a PIN from a connected token’s details, or save it after successful signing. A manually saved PIN is marked unverified until the token accepts it in a successful signature. Reuse requires device authentication.

### Installed-client PINs

Where protected storage is available, desktop installed-client prompts also offer a choice to save the PIN. It is stored only after a successful operation with a verified signature. These entries stay separate from native token PINs and roles. Reuse does not bypass request approval or protected retrieval. The SAC MPass candidate remains release-gated and has its own entry; every sign-in still needs fresh consent and protected retrieval.

### Change the eID PIN

For an eligible eID in a reader connected to this device, open the selected card’s **Card options → Change PIN**. This action is also available from its settings or details. Token PIN changes are not available in eSemnBun.

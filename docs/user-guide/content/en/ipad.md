---
title: iPad
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# iPad

To sign, use your eID and its signing PIN. A saved photo is optional. Verification works without the card.

Install [eSemnBun](/downloads/). Use a compatible USB reader on iPad. Lightning readers may need a powered [adapter](/devices). Signing over NFC is available on compatible iPhones.

## Connect the reader and insert your card

Use an active Moldovan electronic identity card with a valid signing certificate and its signing PIN.

### Sign with a USB card reader

For USB, connect the reader with the appropriate [adapter](/devices), select **Card reader or USB token** in **Sign**, and insert the card. When several cards are connected, select the intended holder before continuing.

<GuideScreenshot src="/img/guide/ipad/en/reader-sign.png" alt="The Sign screen with a USB card reader selected" steps={[{"text": "Check that the cardholder’s name appears after you insert the card.", "x": 43, "y": 35}]} />

### USB tokens in 0.2.28

Compatible native ePass2003 and SafeNet eToken IDPrime profiles, including compatible Fusion devices, can sign directly. Check the [profiles and limits](/devices/); a model name alone does not establish support. In **Sign**, choose **Card reader or USB token**, connect the token and select its exact signing certificate before continuing.

USB tokens use this USB choice, not NFC. On iPhone or Android, NFC remains available for a compatible eID; on iPad use a compatible USB connection. Keep the token connected until signing finishes.

## Choose the identity that will sign

If **Sign** shows a card, check the cardholder’s name before signing. To check whether a PIN is saved or view the signing certificate, open **Settings → Cards and devices** and tap a registered card. Viewing a card keeps your signing selection unchanged.

<GuideScreenshot src="/img/guide/ipad/en/cards-current.png" alt="Select a connected card for signing" caption="Select a connected card for signing" steps={[{"text": "Check the signing card before continuing.", "x": 44, "y": 35}]} />

<GuideScreenshot src="/img/guide/ipad/en/batch-current.png" alt="Review the selected document before tapping Continue." steps={[{"text": "Review the selected document before tapping Continue.", "x": 37, "y": 18}]} />

<GuideScreenshot src="/img/guide/ipad/en/consent-current.png" alt="Check the cardholder and website before approving a signature." steps={[{"text": "Check the cardholder and website before approving a signature.", "x": 34, "y": 62}]} />

## Add documents and choose a signature format

### Choose how to sign

With USB, keep the reader connected and the card inserted until the signature and timestamp are complete.

Open Sign and choose files from Files or a cloud provider. Download cloud-only documents first if access fails. You can also send files from another app through its share sheet to the eSemnBun extension. Expand the file list, inspect each name, remove unintended files from its options, and choose the requested format. PDFs use PAdES-T; other files use XAdES. Detached XML must travel with its unchanged original. XAdES-BES has no timestamp, T adds one, and C adds certificate/status references. Enveloping XML includes its source content. Timestamped signing requires the public trust services.

<GuideScreenshot src="/img/guide/ipad/en/sign.png" alt="Confirm the selected holder before signing." steps={[{"text": "Confirm the selected holder before signing.", "x": 33, "y": 45}, {"text": "Open the menu to add more documents.", "x": 73, "y": 18}, {"text": "Open a document’s options to choose its format or add a stamp.", "x": 73, "y": 26}, {"text": "Review the list, then tap Continue.", "x": 55, "y": 91}]} />

## Place a visible stamp in a PDF

Open a queued PDF’s options and choose Add/Edit stamp. A visible stamp is optional artwork; the cryptographic signature remains the actual signing proof. Position the stamp away from existing text.

Stamp text follows the selected app language (Romanian, English or Russian).

In **Settings → Stamp**, choose the reason for PDFs you sign in the app and whether to show the “Signed with eSemnBun” line. Use the coat of arms of Moldova, choose **No picture** or select a custom SVG, PNG or JPEG from Files. You can also pick an image from Photos.

<GuideScreenshot src="/img/guide/ipad/en/stamp.png" alt="Drag the stamp to move it; drag its corner handles to resize it." steps={[{"text": "Drag the stamp to move it. Drag a corner to resize it.", "x": 44, "y": 51}, {"text": "Choose one page, all pages or Chosen to specify a range.", "x": 45, "y": 64}, {"text": "Optionally apply the placement to all queued PDFs, then choose Apply.", "x": 73, "y": 28}]} />

### Different page sizes

Choose one page, all pages or a page range. On a PDF with both portrait and landscape pages, check each selected page in the preview. Drag the stamp away from text and resize it from a corner. The artwork keeps its proportions. [Choose a custom image](./ipad/preferences.md) in settings. A visible stamp alone cannot prove who signed.

To move the stamp on just one of several pages, turn off **Same place on every page**. Open that page and adjust its stamp. Leave the switch on to move all the stamps together.

## Review the request and authorize signing

For website requests, inspect the requesting origin and the whole document list before allowing the operation. Cancel unexpected requests. For a local batch, review the queued documents and PIN sheet. Each new batch needs approval; a batch session covers only the listed documents and selected card.

<GuideScreenshot src="/img/guide/ipad/en/consent.png" alt="Check the requesting website and intended operation." steps={[{"text": "Check the requesting website and intended operation.", "x": 31, "y": 50}, {"text": "Review all documents; allow only a request you initiated.", "x": 72, "y": 70}]} />
<GuideScreenshot src="/img/guide/ipad/en/pin.png" alt="Check the holder and selected filenames." steps={[{"text": "Check the holder and selected filenames.", "x": 47, "y": 22}, {"text": "Enter the correct QSCD signing PIN in the protected field.", "x": 35, "y": 28.5}, {"text": "Use Remember PIN only on a trusted personal device; later access requires the offered device authentication.", "x": 68, "y": 32}, {"text": "Choose Sign to authorize, or Cancel to stop.", "x": 69, "y": 56}]} />

## Wait for completion and save the signed output

Keep the reader and card connected while signing and obtaining the timestamp.

In **Sign**, find the completed files under **Signed documents**. Tap **Share** beside a file to save it in Files or send it to another app. You can also share it later from **Documents**. Include the original file with a detached XML signature.

<GuideScreenshot src="/img/guide/ipad/en/progress.png" alt="Wait for the current signing stage to finish without removing the card." steps={[{"text": "Wait for the current signing stage to finish without removing the card.", "x": 28, "y": 9}]} />
<GuideScreenshot src="/img/guide/ipad/en/success.png" alt="Select the completed file to open it. Use Share beside its name to send a copy." steps={[{"text": "Select the completed file to open it. Use Share beside its name to send a copy.", "x": 36, "y": 13}]} />

## Recover from a failed document

Read the error on the affected item. Keep outputs that already completed and correct the input or connection before starting another deliberate batch. There is no automatic PIN retry. If the PIN is incorrect, stop and confirm the PIN and selected card; after three incorrect attempts the card can be blocked. The app cannot unblock it. Reconnecting cannot repair an invalid PDF.

<GuideScreenshot src="/img/guide/ipad/en/file-error.png" alt="Read the error on the failed item before making another attempt." steps={[{"text": "Read the error on the failed item before making another attempt.", "x": 39, "y": 29}]} />

## Verify a signed PDF and inspect its certificate

Verification needs a file, not a reader or PIN. In Verify, choose the signed PDF or XML. Expand each signature, then its certificate and technical sections. Check every signature when a file is countersigned. Offline results distinguish document integrity, cryptographic signature, embedded trust and timestamp information; they are not a current revocation check.

<GuideScreenshot src="/img/guide/ipad/en/verify-current.png" alt="The Verify screen" steps={[{"text": "Choose a signed PDF or XML file to verify.", "x": 49, "y": 91}]} />

<GuideScreenshot src="/img/guide/ipad/en/verify.png" alt="Read the document verdict first. Expand each signer to inspect that signature." steps={[{"text": "Read the document verdict first. Expand each signer to inspect that signature.", "x": 25, "y": 14}, {"text": "Use Clear results in the navigation bar to clear this verification session.", "x": 95, "y": 4}]} />
<GuideScreenshot src="/img/guide/ipad/en/certificate.png" alt="Open Certificate details to inspect the signer’s public certificate, issuer and fingerprint." steps={[{"text": "Open Certificate details to inspect the signer’s public certificate, issuer and fingerprint.", "x": 26, "y": 43}]} />

<GuideScreenshot src="/img/guide/ipad/en/technical.png" alt="Expand Technical details under a signature to read the verification report. Select the same row again to collapse it." steps={[{"text": "Expand Technical details under a signature to read the verification report. Select the same row again to collapse it.", "x": 26, "y": 47}]} />

## Supply the original for a detached XML signature

A detached XML signature cannot prove the original document’s digest until its unchanged source is available. In the incomplete result, use Choose originals and select the matching original files in the system picker. Wait for the result to update. Selecting another file changes the evidence; a missing original alone does not prove modification.

<GuideScreenshot src="/img/guide/ipad/en/incomplete.png" alt="Read which original is missing." caption="Native iPad portrait capture; unused canvas or surrounding sheet space cropped for legibility." steps={[{"text": "Read which original is missing.", "x": 26, "y": 14}, {"text": "Choose the unchanged original files and wait for the updated check.", "x": 31, "y": 23}]} />

## Understand an unexpected verification result

Invalid means a signature or document-integrity check failed. Unconfirmed trust means the embedded chain is not confirmed; it is different from a proven altered document. Unsigned or unrecognized means no supported signature was found. Do not treat the filename or a green file icon as proof. An inaccessible saved file is unavailable, not necessarily unsigned.

<GuideScreenshot src="/img/guide/ipad/en/invalid.png" alt="Read the failed checks; obtain the correct signed file or unchanged original from its sender." caption="Native iPad portrait capture; unused canvas or surrounding sheet space cropped for legibility." steps={[{"text": "Read the failed checks; obtain the correct signed file or unchanged original from its sender.", "x": 26, "y": 14}]} />
<GuideScreenshot src="/img/guide/ipad/en/untrusted.png" alt="Read the trust warning separately from integrity and signature checks." caption="Native iPad portrait capture; unused canvas or surrounding sheet space cropped for legibility." steps={[{"text": "Read the trust warning separately from integrity and signature checks.", "x": 26, "y": 14}]} />
<GuideScreenshot src="/img/guide/ipad/en/unsigned.png" alt="Confirm that you chose the signed output, then inspect whether any supported signature was found." caption="Native iPad portrait capture; unused canvas or surrounding sheet space cropped for legibility." steps={[{"text": "Confirm that you chose the signed output, then inspect whether any supported signature was found.", "x": 26, "y": 14}]} />

## Find a saved document and open its signing details

In **Documents → Signed documents**, you’ll find signed, encrypted and decrypted files. Select a signed file to view signature details. Decrypt an encrypted file before checking its signatures. You can open or export the decrypted copy.

Open Documents and select a saved item. The signing-details modal uses the same verification presentation as Verify and does not replace the current Verify workspace. Preview opens the content; Share exports the chosen file. If a file has moved or is unreadable, choose it again from its real location.

<GuideScreenshot src="/img/guide/ipad/en/documents.png" alt="Select a filename to inspect its signatures. Use the adjacent actions to preview or share the file." steps={[{"text": "Select a filename to inspect its signatures. Use the adjacent actions to preview or share the file.", "x": 18, "y": 20}]} />
<GuideScreenshot src="/img/guide/ipad/en/details.png" alt="Expand a signer to see the checks. Use Preview or Share below the report." steps={[{"text": "Expand a signer to see the checks. Use Preview or Share below the report.", "x": 35, "y": 46}]} />

## Clear recent history while keeping saved documents

In Documents, switch to History, choose Clear list and confirm. Clearing history removes only the operation list. Your files remain in **Signed documents**. To delete an exported file, manage it in Files or its storage provider.

<GuideScreenshot src="/img/guide/ipad/en/history.png" alt="Find the filename, outcome and date in History. Switch to Signed documents to act on an output file." steps={[{"text": "Find the filename, outcome and date in History. Switch to Signed documents to act on an output file.", "x": 17, "y": 22}]} />

## Log in or sign on a website

Open **Browser** and choose **In app** or **Alongside app**. Tap a site in **Favorites**, including MPass, or enter its address in the top toolbar. Tap the site name to edit its full address. The signing method appears beside Bookmarks. Keep eSemnBun visible when signing alongside another browser.

Tap the indicator beside Bookmarks to check the reader and choose a connected card. This choice also applies in **Sign**.

<GuideScreenshot src="/img/guide/ipad/en/browser.png" alt="Favorites, the address field and signing status on iPad." steps={[{"x": 59, "y": 16, "text": "Tap MPass in Favorites to open the site."}, {"x": 34, "y": 4, "text": "Tap the address field to open another website."}, {"x": 88, "y": 4, "text": "Check the active signing method. Tap the indicator if it needs attention."}, {"x": 96, "y": 4, "text": "Open Bookmarks to add or edit a saved site."}]} />

On an open page, **Bookmarks → Save this page** fills in its title and address. Confirm the icon and save. If it is already saved, choose **Edit this bookmark**. From an external browser, copy the address and add it in eSemnBun. **Manage bookmarks** opens the saved list. **Add bookmark** opens a blank form. Choose an existing entry to edit it; confirm removal to delete it.

### USB token PIN saving

In the candidate apps on supported platforms, the app’s PIN prompt for native ePass2003 browser requests offers optional saving whenever protected storage is available, just as PDF signing does. Each USB website request still needs fresh consent and protected retrieval of a saved PIN. The app stores a newly entered browser PIN only after the matching operation succeeds and its signature is verified. This expanded saving flow in the browser remains pending focused acceptance.

## Change language, appearance and privacy preferences

Select a card in [**Settings → Cards and devices**](./ipad/saved-cards.md) to review its certificate, add a photo or manage the stored PIN. You can skip the photo and sign right away.

<GuideScreenshot src="/img/guide/ipad/en/settings.png" alt="Signing settings" caption="Signing settings" steps={[{"text": "Find saved cards under Signing.", "x": 14, "y": 19}]} />

Change language and appearance in Settings. In **Settings**, turn on **Demo mode** and confirm to try fictional cards and sample documents. The results are simulations and do not count as valid signatures. Turn it off before signing with your own card.

### Use a custom stamp

Open the **Stamp** section of settings. Choose the coat of arms, no picture or a custom image. Select a PNG, JPEG or simple SVG and check the preview. Set the signing reason and choose whether the app name appears. Website requests use the standard reason.

### Check a reader

In **Diagnostics**, use the device report to check a reader or token without entering a PIN. The report identifies devices; signing still requires a supported profile and eligible certificate. Review the report before sharing it.

For an intermittent problem, turn on **Diagnostic log** in the same section, reproduce the issue once and switch logging off. Review the log before you share it. You can delete it here too.

### USB tokens in 0.2.28

Open **Settings → Cards and devices → USB tokens**. The stable **USB tokens** switch controls native profiles independently of optional installed clients. It starts on for a new installation and preserves an earlier explicit off choice after an update. Native ePass2003 and IDPrime do not require the experimental switch.

## Use Shortcuts, Siri, Spotlight and Handoff

In Apple Shortcuts, create a shortcut, add an action, search eSemnBun and choose Open Documents, Prepare PDF for Signing or Verify PDF. Supply a PDF to the prepare/verify actions. Prepare opens eSemnBun with the PDF queued; you still review and approve signing in the foreground. Verify returns an offline result and opens the details. PDF input is limited to 32 MiB. Run a configured shortcut from Shortcuts or an available Siri phrase; Siri never receives your card PIN.

1. Open Shortcuts, add an action and search for eSemnBun.
2. Choose Open Documents, Prepare PDF for Signing or Verify PDF; provide a PDF when required.
3. Run the shortcut. Review the prepared queue or offline result in eSemnBun; signing still needs your approval.

For document search, enable Find signed documents in Siri and Spotlight in Settings, complete a signed app-owned PDF/XML, then search its filename in Spotlight. The opt-in index exposes filenames and dates, not document bodies, PINs or certificate identity. Current system Open/Search schemas require supported OS/SDK features; suggestions depend on your device, language and system settings. With Handoff enabled on compatible Apple devices, open Documents on one device and use its continuation affordance on the other. Handoff resumes Documents navigation; it does not transfer a PDF, PIN or card session. Siri, Spotlight and Handoff availability should be checked on your installed build; these documentation captures demonstrate app controls rather than a live cross-device result.

## Use iPad windows and Files alongside signing

This guide uses native iPad captures, not enlarged phone screenshots. The layout follows available window width. In a wider window, keep the card and file controls visible together; in a narrow window, expect compact navigation. Use Files beside eSemnBun to locate documents and choose or drag them where the system permits. If a split window hides controls, enlarge it or scroll before signing. Keep the app active for a website request. The captures below show the native portrait window; they do not establish that every multitasking gesture has been exercised.

## Get help without sharing secrets

In **Sign**, tap **How it works** and scroll to **Card problems?** for troubleshooting steps.

For no reader, check the cable, adapter and power. For an empty reader, reinsert the card and wait. For a repeated card error, stop the operation before reconnecting. For a locked PIN, contact the official card provider. When requesting [support](/support), include app/iOS versions, reader and adapter models and reproduction steps with a fictional sample. Never send your PIN, private identity details or confidential documents.

<GuideScreenshot src="/img/guide/ipad/en/help.png" alt="How it works" caption="How it works" steps={[{"text": "Open help from the signing screen to check card problems.", "x": 31, "y": 70}]} />

## Other guides

[iPhone](./ios.md) · [macOS](./macos.md) · [Windows](./windows.md) · [Linux](./linux.md) · [Android](./android.md) · [Android tablet](./android-tablet.md)

<!-- file-protection-guides -->

## Encrypt a file with a password

In **Documents**, choose **Protect files** in the toolbar. When space is limited, open the More (…) menu to find it. In the form, choose **Encrypt** or **Decrypt**, then select a file you can read.

No card is needed. Create a password for this file and send it to the recipient through a separate trusted channel. This is not your card PIN. Encryption creates a separate output; keep the original until you have checked the result.

Choose **Password** and select AES-128, AES-192 or AES-256. AES-256 is the default. To encrypt for a recipient, choose **RSA certificate** and select their public encryption certificate (.cer or .der). By default, use a certificate intended for encryption. **Card public key compatibility** explicitly allows the card’s public RSA key. Exporting it or encrypting a file does not prove that the card can decrypt; the matching card must support the required private-key operation.

<GuideScreenshot src="/img/guide/ipad/en/documents-protection-light.png" alt="Tap the shield in the Documents toolbar to open Protect files." steps={[{"text": "Tap the shield in the Documents toolbar to open Protect files.", "x": 72, "y": 4}]} />

<GuideScreenshot src="/img/guide/ipad/en/protect-password-light.png" alt="Select the source file and Password. Choose the AES key size, enter and confirm a password, then choose Encrypt." steps={[{"text": "Select the source file and Password. Choose the AES key size, enter and confirm a password, then choose Encrypt.", "x": 34, "y": 60}]} />

<GuideScreenshot src="/img/guide/ipad/en/protect-certificate-light.png" alt="Choose RSA certificate, then select the recipient’s public encryption certificate. Encryption does not require the recipient’s PIN." steps={[{"text": "Choose RSA certificate, then select the recipient’s public encryption certificate. Encryption does not require the recipient’s PIN.", "x": 35, "y": 63}, {"text": "Use Card public key compatibility only when the workflow requires the card’s public RSA key.", "x": 30.1, "y": 57.5}]} />

<GuideScreenshot src="/img/guide/ipad/en/protect-complete-light.png" alt="The result is saved in Documents. Choose Save a copy to export it, or Done to return." steps={[{"text": "The result is saved in Documents. Choose Save a copy to export it, or Done to return.", "x": 51, "y": 59}]} />

Choose **Encrypt** or **Decrypt**. The new output is saved automatically in **Documents → Signed documents**. Choose **Done** to return, or **Save a copy** to export it to Files or another location. The original is kept.

The **Signed documents** list also includes encrypted and decrypted files. Use the filename and operation label to identify the result. Encryption alone does not sign a file. Decrypt it before opening or verifying its contents.

## Decrypt a received file

In **Documents**, choose **Protect files** in the toolbar. When space is limited, open the More (…) menu to find it. In the form, choose **Encrypt** or **Decrypt**, then select a file you can read.

For a password-encrypted file, obtain the password from the sender through a separate trusted channel. The file specifies the AES key size. For an RSA-encrypted file in the app, connect the card that holds the recipient’s matching encryption key, read the card and authorize decryption with its PIN.

<GuideScreenshot src="/img/guide/ipad/en/documents-protection-light.png" alt="Tap the shield in the Documents toolbar to open Protect files." steps={[{"text": "Tap the shield in the Documents toolbar to open Protect files.", "x": 72, "y": 4}]} />

<GuideScreenshot src="/img/guide/ipad/en/protect-decrypt-light.png" alt="Select the encrypted file. When Password appears, enter the password the sender shared separately and choose Decrypt." steps={[{"text": "Select the encrypted file. When Password appears, enter the password the sender shared separately and choose Decrypt.", "x": 34, "y": 56}]} />

<GuideScreenshot src="/img/guide/ipad/en/protect-rsa-decrypt.png" alt="For an RSA file, connect the recipient’s card and reader and choose Read my card. Authorize with that card’s PIN." steps={[{"text": "For an RSA file, connect the recipient’s card and reader and choose Read my card. Authorize with that card’s PIN.", "x": 32, "y": 63}]} />

<GuideScreenshot src="/img/guide/ipad/en/protect-decrypt-complete-light.png" alt="The result is saved in Documents. Choose Save a copy to export it, or Done to return." steps={[{"text": "The result is saved in Documents. Choose Save a copy to export it, or Done to return.", "x": 51, "y": 59}]} />

Open and check the saved output before relying on it. MoldSign-compatible encryption does not authenticate file contents: successful decryption alone does not prove integrity or the correct password.

Choose **Encrypt** or **Decrypt**. The new output is saved automatically in **Documents → Signed documents**. Choose **Done** to return, or **Save a copy** to export it to Files or another location. The original is kept.

The **Signed documents** list also includes encrypted and decrypted files. Use the filename and operation label to identify the result. Encryption alone does not sign a file. Decrypt it before opening or verifying its contents.

## Sign on a computer

Your iPad can be the card reader of a computer that runs eSemnBun on macOS, Windows or Linux. The computer sends only what a signature needs: the names of the documents, the website if one asked, and a cryptographic hash. Documents stay on the computer and the PIN stays on this iPad.

1. On the computer, open eSemnBun, then **Sign**, choose **Phone** and **Connect a phone…**. It shows a connection code.
2. Open the Camera on this iPad, point it at the code and open the eSemnBun link.
3. In **Connect this phone to ‹computer›?** choose **Connect**. Allow Bluetooth when the system asks: eSemnBun uses it only to talk to the computers you connected. Connect only a computer you are using right now.
4. Type the six digits that the computer now shows.
5. Open **Settings → Sign on a computer**. **Card used** shows the card the computer will sign with. An iPad has no NFC: connect a card reader and insert the card, as for signing on the iPad itself.
6. Keep eSemnBun open while you sign on the computer. Each batch arrives as a request that names the computer, the documents and the card holder. Refuse it or choose **Sign**, enter the PIN or use the saved one, then leave the card in the connected reader until the computer reports the result. The PIN is asked once per batch.

A computer can reach this iPad only while eSemnBun is open on its screen. Leaving the app ends the connection and forgets the PIN of the batch. A wrong PIN is never tried again automatically; the computer is told how many attempts remain.

What was signed appears in the app's history as **Signed for ‹computer›**. To stop trusting a computer, open **Settings → Sign on a computer** and choose **Forget** next to it. Forgetting the last computer also deletes this iPad's connection key.

### Share a saved card with your computer

To show a saved portrait on your computer, select the matching card on this device. In the desktop app, choose **Phone** and request the card details. Check the computer name on this device. Choose **Share once** and unlock the saved copy only if you want that computer to receive the portrait and all saved details, including your IDNP and any saved address. The computer can save a copy. This request uses no signing PIN and signs nothing.

## Your card, photo and PIN

Signing and reading your photo are separate actions. You can sign without scanning the back. Reading the photo and personal details never needs the signing PIN.

Open **Settings → Cards and devices**. Successful signing registers the card even if you skip saving the PIN. To add a card without signing, tap **+**. To complete an existing entry, choose it and open **Photo and details**.

<GuideScreenshot src="/img/guide/ipad/en/saved-cards.png" alt="Saved cards" caption="Saved cards" steps={[{"text": "Choose a card to see what is saved on this device.", "x": 32, "y": 38}]} />

### Read and save

Scan all three lines at the bottom of the back of the card. You can also select a photo or enter the three values shown on the front. Check the document number, birth date and **document expiry**. The signing certificate can expire on a different date.

**Card reader.** Connect the reader, insert the same card and choose **Read from reader**. Leave it in place until you see the result.

Check the preview. Tap **Save card** to keep a protected copy on this device. **Close** leaves without saving. After saving, unlock the copy to view it without the physical card, copy a field or export the portrait to Files or Photos. An exported picture remains outside the app.

<GuideScreenshot src="/img/guide/ipad/en/identity.png" alt="Photo and document details" caption="Photo and document details" steps={[{"text": "Check the document number, then scroll down to compare the expiry with your card.", "x": 61, "y": 66}]} />

### Choose a card and manage the PIN

If several cards are saved, open the one you want and choose **Set as default**. For a reader, always check which card is inserted before signing.

With a signing certificate registered, open **PIN** to save your existing signing PIN. This does not change the PIN on the card. The card checks it when you sign.

After an update, check the existing entries before adding a card again. If an older copy has no signing certificate, read the same card to link the two. A matching name alone cannot identify a card.

Deleting the saved PIN leaves the card and photo in place. Deleting the saved copy removes the photo and personal details. Removing the entire card also clears its saved PIN and associated data on this device. Signed documents and exported photos stay where you saved them.

### Saved USB token PINs

When protected storage is available, saving a native token PIN is optional and off until you choose it. The saved credential belongs to the exact token, certificate and PIN role: **User PIN** and **Signature PIN** stay separate even if their values happen to match. Choose the correct role and certificate before approving. A dedicated signature PIN signs one document per operation. Manage or remove saved token PINs on the **USB tokens** settings page, including when the token is disconnected. Removing a saved PIN leaves the token PIN unchanged.

Apple can save a PIN from a connected token’s details or after successful signing. A manually saved PIN is marked unverified until the token accepts it in a successful signature. Reuse requires device authentication.

### Change the eID PIN

For an eligible eID in a reader connected to this device, open the selected card’s **Card options → Change PIN**. This action is also available from its settings or details. Token PIN changes are not available in eSemnBun.

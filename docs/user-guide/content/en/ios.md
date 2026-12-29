---
title: iPhone
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# iPhone

Choose NFC on a compatible device or connect a USB card reader. To sign, use your eID and its signing PIN. A saved photo is optional. Verification works without the card.

For USB, connect the reader using the appropriate [adapter](/devices). Lightning devices may need a powered Lightning adapter.

## Use NFC or a USB reader

Install [eSemnBun](/downloads/) and open **Sign**. You can choose how to sign before selecting a document.

In **Sign**, choose **NFC** to sign with a contactless card. Choose the document first. Review the files and confirm the PIN, then hold the card still against the device when prompted. One scan covers the batch. **Read card** opens the optional photo and details workflow.

<GuideScreenshot src="/img/guide/iphone/en/nfc-sign.png" alt="Signing over NFC" caption="Signing over NFC" steps={[{"text": "Choose a document to start signing.", "x": 48, "y": 86}]} />

### Sign with a USB card reader

For USB, connect the reader with the appropriate [adapter](/devices), select **Card reader or USB token** in **Sign**, and insert the card. When several cards are connected, select the intended holder before continuing.

<GuideScreenshot src="/img/guide/iphone/en/reader-sign.png" alt="The Sign screen with a USB card reader selected" steps={[{"text": "Check that the cardholder’s name appears after you insert the card.", "x": 38, "y": 24}]} />

### USB tokens in 0.2.28

Compatible native ePass2003 and SafeNet eToken IDPrime profiles, including compatible Fusion devices, can sign directly. Check the [profiles and limits](/devices/); a model name alone does not establish support. In **Sign**, choose **Card reader or USB token**, connect the token and select its exact signing certificate before continuing.

USB tokens use this USB choice, not NFC. On iPhone or Android, NFC remains available for a compatible eID; on iPad use a compatible USB connection. Keep the token connected until signing finishes.

## Choose the identity that will sign

The first card you register with a signing certificate becomes your default. Adding more cards leaves that choice unchanged. **Sign** and **Browser** use the same signing method and card.

If **Sign** shows a card, check the cardholder’s name before signing. To check whether a PIN is saved or view the signing certificate, open **Settings → Cards and devices** and tap a registered card. Viewing a card keeps your signing selection unchanged. NFC and USB use the same saved PIN for the same card.

<GuideScreenshot src="/img/guide/iphone/en/cards-current.png" alt="Select a connected card for signing" caption="Select a connected card for signing" steps={[{"text": "Check the signing card before continuing.", "x": 18, "y": 23}]} />

<GuideScreenshot src="/img/guide/iphone/en/batch-current.png" alt="Review the selected document before tapping Continue." steps={[{"text": "Review the selected document before tapping Continue.", "x": 37, "y": 34}]} />

## Add documents and choose a signature format

### Choose how to sign

Choose **With your phone · NFC** in **Sign** and add your document. Tap **Continue**, review the request and confirm your signing PIN. Hold the card near the phone’s NFC antenna until the app reports completion.

With USB, keep the reader connected and the card inserted until the signature and timestamp are complete.

Open Sign and choose files from Files or a cloud provider. Download cloud-only documents first if access fails. You can also send files from another app through its share sheet to the eSemnBun extension. Expand the file list, inspect each name, remove unintended files from its options, and choose the requested format. PDFs use PAdES-T; other files use XAdES. Detached XML must travel with its unchanged original. XAdES-BES has no timestamp, T adds one, and C adds certificate/status references. Enveloping XML includes its source content. Timestamped signing requires the public trust services.

<GuideScreenshot src="/img/guide/iphone/en/sign.png" alt="Confirm the selected holder before signing." steps={[{"text": "Confirm the selected holder before signing.", "x": 13, "y": 57}, {"text": "Open the menu to add more documents.", "x": 89, "y": 34}, {"text": "Expand the file list and open a document’s options to choose its format or add a stamp.", "x": 73, "y": 34}, {"text": "Review the list, then tap Continue.", "x": 68, "y": 86}]} />

## Place a visible stamp in a PDF

Open a queued PDF’s options and choose Add/Edit stamp. A visible stamp is optional artwork; the cryptographic signature remains the actual signing proof. Position the stamp away from existing text.

Stamp text follows the selected app language (Romanian, English or Russian).

In **Settings → Stamp**, choose the reason for PDFs you sign in the app and whether to show the “Signed with eSemnBun” line. Use the coat of arms of Moldova, choose **No picture** or select a custom SVG, PNG or JPEG from Files. You can also pick an image from Photos.

<GuideScreenshot src="/img/guide/iphone/en/stamp.png" alt="Drag the stamp to move it; drag its corner handles to resize it." steps={[{"text": "Drag the stamp to move it. Drag a corner to resize it.", "x": 30, "y": 57}, {"text": "Choose one page, all pages or Chosen to specify a range.", "x": 25, "y": 81}, {"text": "Optionally apply the placement to all queued PDFs, then choose Apply.", "x": 87, "y": 12}]} />

### Different page sizes

Choose one page, all pages or a page range. On a PDF with both portrait and landscape pages, check each selected page in the preview. Drag the stamp away from text and resize it from a corner. The artwork keeps its proportions. [Choose a custom image](./ios/preferences.md) in settings. A visible stamp alone cannot prove who signed.

To move the stamp on just one of several pages, turn off **Same place on every page**. Open that page and adjust its stamp. Leave the switch on to move all the stamps together.

## Review the request and authorize signing

For website requests, inspect the requesting origin and the whole document list before allowing the operation. Cancel unexpected requests. For a local batch, review the queued documents and PIN sheet. Each new batch needs approval; a batch session covers only the listed documents and selected card.

<GuideScreenshot src="/img/guide/iphone/en/consent.png" alt="Check the requesting website and intended operation." steps={[{"text": "Check the requesting website and intended operation.", "x": 16, "y": 54}, {"text": "Review all documents; allow only a request you initiated.", "x": 86, "y": 91}]} />
<GuideScreenshot src="/img/guide/iphone/en/pin.png" alt="Check the holder and selected filenames." steps={[{"text": "Check the holder and selected filenames.", "x": 49, "y": 24}, {"text": "Enter the correct QSCD signing PIN in the protected field.", "x": 8, "y": 34}, {"text": "Use Remember PIN only on a trusted personal device; later access requires the offered device authentication.", "x": 86, "y": 40}, {"text": "Choose Sign to authorize, or Cancel to stop.", "x": 88, "y": 61}]} />

## Wait for completion and save the signed output

For NFC, hold the card in place until the app completes the scan. For USB, keep the reader connected and the card inserted until signing and timestamping finish.

In **Sign**, find the completed files under **Signed documents**. Tap **Share** beside a file to save it in Files or send it to another app. You can also share it later from **Documents**. Include the original file with a detached XML signature.

After successful NFC signing, eSemnBun saves the card’s public signing certificate on this iPhone. If the photo and details aren’t saved yet, tap **Add card details** to read them separately without a signing PIN. You can skip this step or do it later in **Settings → Cards and devices**.

<GuideScreenshot src="/img/guide/iphone/en/progress.png" alt="Wait for the current signing stage to finish without removing the card." steps={[{"text": "Wait for the current signing stage to finish without removing the card.", "x": 10, "y": 18}]} />
<GuideScreenshot src="/img/guide/iphone/en/success.png" alt="Select the completed file to open it. Use Share beside its name to send a copy." steps={[{"text": "Select the completed file to open it. Use Share beside its name to send a copy.", "x": 39, "y": 23}]} />

## Recover from a failed document

Read the error on the affected item. Keep outputs that already completed and correct the input or connection before starting another deliberate batch. There is no automatic PIN retry. If the PIN is incorrect, stop and confirm the PIN and selected card; after three incorrect attempts the card can be blocked. The app cannot unblock it. Reconnecting cannot repair an invalid PDF.

<GuideScreenshot src="/img/guide/iphone/en/file-error.png" alt="Read the error on the failed item before making another attempt." steps={[{"text": "Read the error on the failed item before making another attempt.", "x": 50, "y": 53}]} />

## Verify a signed PDF and inspect its certificate

Verification needs a file, not a reader or PIN. In Verify, choose the signed PDF or XML. Expand each signature, then its certificate and technical sections. Check every signature when a file is countersigned. Offline results distinguish document integrity, cryptographic signature, embedded trust and timestamp information; they are not a current revocation check.

<GuideScreenshot src="/img/guide/iphone/en/verify-current.png" alt="The Verify screen" steps={[{"text": "Choose a signed PDF or XML file to verify.", "x": 50, "y": 86}]} />

<GuideScreenshot src="/img/guide/iphone/en/verify.png" alt="Read the document verdict first. Expand each signer to inspect that signature." steps={[{"text": "Read the document verdict first. Expand each signer to inspect that signature.", "x": 34, "y": 26}, {"text": "Use Clear results in the navigation bar to clear this verification session.", "x": 91, "y": 10}]} />
<GuideScreenshot src="/img/guide/iphone/en/certificate.png" alt="Open Certificate details to inspect the signer’s public certificate, issuer and fingerprint." steps={[{"text": "Open Certificate details to inspect the signer’s public certificate, issuer and fingerprint.", "x": 40, "y": 16}]} />

<GuideScreenshot src="/img/guide/iphone/en/technical.png" alt="Expand Technical details under a signature to read the verification report. Select the same row again to collapse it." steps={[{"text": "Expand Technical details under a signature to read the verification report. Select the same row again to collapse it.", "x": 35, "y": 65}]} />

## Supply the original for a detached XML signature

A detached XML signature cannot prove the original document’s digest until its unchanged source is available. In the incomplete result, use Choose originals and select the matching original files in the system picker. Wait for the result to update. Selecting another file changes the evidence; a missing original alone does not prove modification.

<GuideScreenshot src="/img/guide/iphone/en/incomplete.png" alt="Read which original is missing." steps={[{"text": "Read which original is missing.", "x": 43, "y": 29}, {"text": "Choose the unchanged original files and wait for the updated check.", "x": 45, "y": 44}]} />

## Understand an unexpected verification result

Invalid means a signature or document-integrity check failed. Unconfirmed trust means the embedded chain is not confirmed; it is different from a proven altered document. Unsigned or unrecognized means no supported signature was found. Do not treat the filename or a green file icon as proof. An inaccessible saved file is unavailable, not necessarily unsigned.

<GuideScreenshot src="/img/guide/iphone/en/invalid.png" alt="Read the failed checks; obtain the correct signed file or unchanged original from its sender." steps={[{"text": "Read the failed checks; obtain the correct signed file or unchanged original from its sender.", "x": 40, "y": 26}]} />
<GuideScreenshot src="/img/guide/iphone/en/untrusted.png" alt="Read the trust warning separately from integrity and signature checks." steps={[{"text": "Read the trust warning separately from integrity and signature checks.", "x": 49, "y": 26}]} />
<GuideScreenshot src="/img/guide/iphone/en/unsigned.png" alt="Confirm that you chose the signed output, then inspect whether any supported signature was found." steps={[{"text": "Confirm that you chose the signed output, then inspect whether any supported signature was found.", "x": 48, "y": 26}]} />

## Find a saved document and open its signing details

In **Documents → Signed documents**, you’ll find signed, encrypted and decrypted files. Select a signed file to view signature details. Decrypt an encrypted file before checking its signatures. You can open or export the decrypted copy.

Open Documents and select a saved item. The signing-details modal uses the same verification presentation as Verify and does not replace the current Verify workspace. Preview opens the content; Share exports the chosen file. If a file has moved or is unreadable, choose it again from its real location.

<GuideScreenshot src="/img/guide/iphone/en/documents.png" alt="Select a filename to inspect its signatures. Use the adjacent actions to preview or share the file." steps={[{"text": "Select a filename to inspect its signatures. Use the adjacent actions to preview or share the file.", "x": 35, "y": 42}]} />
<GuideScreenshot src="/img/guide/iphone/en/details.png" alt="Expand a signer to see the checks. Use Preview or Share below the report." steps={[{"text": "Expand a signer to see the checks. Use Preview or Share below the report.", "x": 27.9, "y": 39}]} />

## Clear recent history while keeping saved documents

In Documents, switch to History, choose Clear list and confirm. Clearing history removes only the operation list. Your files remain in **Signed documents**. To delete an exported file, manage it in Files or its storage provider.

<GuideScreenshot src="/img/guide/iphone/en/history.png" alt="Find the filename, outcome and date in History. Switch to Signed documents to act on an output file." steps={[{"text": "Find the filename, outcome and date in History. Switch to Signed documents to act on an output file.", "x": 73, "y": 43}]} />

## Log in or sign on a website

Open **Browser**. On iPhone, tap a site in **Favorites**, including MPass, or enter its address above the app tabs. The site opens in eSemnBun. Tap the site name to edit its full address. On an unfolded iPhone Duo, the address field is at the top. Choose **Alongside app** to open an external browser and keep eSemnBun visible for signing.

<GuideScreenshot src="/img/guide/iphone/en/browser.png" alt="Favorites, the address field and signing status on iPhone." steps={[{"x": 17, "y": 40, "text": "Tap MPass in Favorites to open the site."}, {"x": 50, "y": 87, "text": "Tap the address field to open another website."}, {"x": 66, "y": 10, "text": "Check the active signing method. Tap the indicator if it needs attention."}, {"x": 90, "y": 10, "text": "Open Bookmarks to add or edit a saved site."}]} />

Tap the indicator beside Bookmarks to change the signing method or card for both **Browser** and **Sign**. An exclamation mark means you need to select or read a card, or connect a reader and insert the card.

<GuideScreenshot src="/img/guide/iphone/en/browser-authentication.png" alt="Signing method in Browser" caption="Signing method in Browser" steps={[{"text": "Tap the NFC indicator to check or change your signing card.", "x": 74, "y": 10}]} />

On an open page, **Bookmarks → Save this page** fills in its title and address. Confirm the icon and save. If it is already saved, choose **Edit this bookmark**. From an external browser, copy the address and add it in eSemnBun. **Manage bookmarks** opens the saved list. **Add bookmark** opens a blank form. Choose an existing entry to edit it; confirm removal to delete it.

### USB token PIN saving

In the candidate apps on supported platforms, the app’s PIN prompt for native ePass2003 browser requests offers optional saving whenever protected storage is available, just as PDF signing does. Each USB website request still needs fresh consent and protected retrieval of a saved PIN. The app stores a newly entered browser PIN only after the matching operation succeeds and its signature is verified. This expanded saving flow in the browser remains pending focused acceptance.

## Change language, appearance and privacy preferences

Select a card in [**Settings → Cards and devices**](./ios/saved-cards.md) to review its certificate, add a photo or manage the stored PIN. You can skip the photo and sign right away.

The icon next to **Default method** shows waves for NFC and a card for the reader. Tap it to change the method. **Sign** and **Browser** use the same choice. Change the default card in **Saved cards**.

<GuideScreenshot src="/img/guide/iphone/en/settings.png" alt="Signing settings" caption="Signing settings" steps={[{"text": "Find saved cards under Signing.", "x": 17, "y": 35}]} />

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

## Use a smaller or wider iPhone window

Portrait uses compact tabs. Rotate the phone or expand a supported device/window when you need more space for the card and files. Scroll to reach document options and the PIN review when the keyboard reduces available space. Device posture and rotation support follow iOS; do not assume a foldable posture is identical to a standard landscape phone.

## Get help without sharing secrets

In **Sign**, tap **How it works** and scroll to **Card problems?** for troubleshooting steps.

For no reader, check the cable, adapter and power. For an empty reader, reinsert the card and wait. For a repeated card error, stop the operation before reconnecting. For a locked PIN, contact the official card provider. When requesting [support](/support), include app/iOS versions, reader and adapter models and reproduction steps with a fictional sample. Never send your PIN, private identity details or confidential documents.

If the NFC session is interrupted, keep the card near the antenna until the scan closes. Confirm the selected card and PIN before retrying a failed PIN entry. You can switch to a compatible USB reader in Sign.

<GuideScreenshot src="/img/guide/iphone/en/help.png" alt="How it works" caption="How it works" steps={[{"text": "Open help from the signing screen to check card problems.", "x": 19, "y": 85}]} />

## Other guides

[iPad](./ipad.md) · [macOS](./macos.md) · [Windows](./windows.md) · [Linux](./linux.md) · [Android](./android.md) · [Android tablet](./android-tablet.md)

<!-- file-protection-guides -->

## Encrypt a file with a password

In **Documents**, select the **Protect files** shield in the toolbar. In the form, choose **Encrypt** or **Decrypt**, then select a file you can read.

No card is needed. Create a password for this file and send it to the recipient through a separate trusted channel. This is not your card PIN. Encryption creates a separate output; keep the original until you have checked the result.

Choose **Password** and select AES-128, AES-192 or AES-256. AES-256 is the default. To encrypt for a recipient, choose **RSA certificate** and select their public encryption certificate (.cer or .der). By default, use a certificate intended for encryption. **Card public key compatibility** explicitly allows the card’s public RSA key. Exporting it or encrypting a file does not prove that the card can decrypt; the matching card must support the required private-key operation.

<GuideScreenshot src="/img/guide/iphone/en/documents-protection-light.png" alt="In Documents, open Protect files using the shield in the toolbar." steps={[{"text": "In Documents, open Protect files using the shield in the toolbar.", "x": 91, "y": 9}]} />

<GuideScreenshot src="/img/guide/iphone/en/protect-password-light.png" alt="Select the source file and Password. Choose the AES key size, enter and confirm a password, then choose Encrypt." steps={[{"text": "Select the source file and Password. Choose the AES key size, enter and confirm a password, then choose Encrypt.", "x": 81, "y": 57}]} />

<GuideScreenshot src="/img/guide/iphone/en/protect-certificate-light.png" alt="Choose RSA certificate, then select the recipient’s public encryption certificate. Encryption does not require the recipient’s PIN." steps={[{"text": "Choose RSA certificate, then select the recipient’s public encryption certificate. Encryption does not require the recipient’s PIN.", "x": 43.1, "y": 69}, {"text": "Use Card public key compatibility only when the workflow requires the card’s public RSA key.", "x": 35.2, "y": 55.2}]} />

<GuideScreenshot src="/img/guide/iphone/en/protect-complete-light.png" alt="The result is saved in Documents. Choose Save a copy to export it, or Done to return." steps={[{"text": "The result is saved in Documents. Choose Save a copy to export it, or Done to return.", "x": 50, "y": 68}]} />

Choose **Encrypt** or **Decrypt**. The new output is saved automatically in **Documents → Signed documents**. Choose **Done** to return, or **Save a copy** to export it to Files or another location. The original is kept.

The **Signed documents** list also includes encrypted and decrypted files. Use the filename and operation label to identify the result. Encryption alone does not sign a file. Decrypt it before opening or verifying its contents.

## Decrypt a received file

In **Documents**, select the **Protect files** shield in the toolbar. In the form, choose **Encrypt** or **Decrypt**, then select a file you can read.

For a password-encrypted file, obtain the password from the sender through a separate trusted channel. The file specifies the AES key size. For an RSA-encrypted file in the app, connect the card that holds the recipient’s matching encryption key, read the card and authorize decryption with its PIN.

<GuideScreenshot src="/img/guide/iphone/en/documents-protection-light.png" alt="In Documents, open Protect files using the shield in the toolbar." steps={[{"text": "In Documents, open Protect files using the shield in the toolbar.", "x": 91, "y": 9}]} />

<GuideScreenshot src="/img/guide/iphone/en/protect-decrypt-light.png" alt="Select the encrypted file. When Password appears, enter the password the sender shared separately and choose Decrypt." steps={[{"text": "Select the encrypted file. When Password appears, enter the password the sender shared separately and choose Decrypt.", "x": 83, "y": 54}]} />

<GuideScreenshot src="/img/guide/iphone/en/protect-rsa-decrypt.png" alt="For an RSA file, connect the recipient’s card and reader and choose Read my card. Authorize with that card’s PIN." steps={[{"text": "For an RSA file, connect the recipient’s card and reader and choose Read my card. Authorize with that card’s PIN.", "x": 30.8, "y": 68}]} />

<GuideScreenshot src="/img/guide/iphone/en/protect-decrypt-complete-light.png" alt="The result is saved in Documents. Choose Save a copy to export it, or Done to return." steps={[{"text": "The result is saved in Documents. Choose Save a copy to export it, or Done to return.", "x": 50, "y": 68}]} />

Open and check the saved output before relying on it. MoldSign-compatible encryption does not authenticate file contents: successful decryption alone does not prove integrity or the correct password.

Choose **Encrypt** or **Decrypt**. The new output is saved automatically in **Documents → Signed documents**. Choose **Done** to return, or **Save a copy** to export it to Files or another location. The original is kept.

The **Signed documents** list also includes encrypted and decrypted files. Use the filename and operation label to identify the result. Encryption alone does not sign a file. Decrypt it before opening or verifying its contents.

## Sign on a computer

Your iPhone can be the card reader of a computer that runs eSemnBun on macOS, Windows or Linux. The computer sends only what a signature needs: the names of the documents, the website if one asked, and a cryptographic hash. Documents stay on the computer and the PIN stays on this iPhone.

1. On the computer, open eSemnBun, then **Sign**, choose **Phone** and **Connect a phone…**. It shows a connection code.
2. Open the Camera on this iPhone, point it at the code and open the eSemnBun link.
3. In **Connect this phone to ‹computer›?** choose **Connect**. Allow Bluetooth when the system asks: eSemnBun uses it only to talk to the computers you connected. Connect only a computer you are using right now.
4. Type the six digits that the computer now shows.
5. Open **Settings → Sign on a computer**. **Card used** shows the card the computer will sign with. If none is shown, choose **Read the card** and hold the card to the iPhone, or choose a card on the Sign screen.
6. Keep eSemnBun open while you sign on the computer. Each batch arrives as a request that names the computer, the documents and the card holder. Refuse it or choose **Sign**, enter the PIN or use the saved one, then hold the card to the iPhone for each document, or leave it in a connected reader. The PIN is asked once per batch.

A computer can reach this iPhone only while eSemnBun is open on its screen. Leaving the app ends the connection and forgets the PIN of the batch. A wrong PIN is never tried again automatically; the computer is told how many attempts remain.

What was signed appears in the app's history as **Signed for ‹computer›**. To stop trusting a computer, open **Settings → Sign on a computer** and choose **Forget** next to it. Forgetting the last computer also deletes this iPhone's connection key.

### Share a saved card with your computer

To show a saved portrait on your computer, select the matching card on this device. In the desktop app, choose **Phone** and request the card details. Check the computer name on this device. Choose **Share once** and unlock the saved copy only if you want that computer to receive the portrait and all saved details, including your IDNP and any saved address. The computer can save a copy. This request uses no signing PIN and signs nothing.

## Your card, photo and PIN

Signing and reading your photo are separate actions. You can sign without scanning the back. Reading the photo and personal details never needs the signing PIN.

Open **Settings → Cards and devices**. Successful signing registers the card even if you skip saving the PIN. To add a card without signing, tap **+**. To complete an existing entry, choose it and open **Photo and details**.

<GuideScreenshot src="/img/guide/iphone/en/saved-cards.png" alt="Saved cards" caption="Saved cards" steps={[{"text": "Choose a card to see what is saved on this device.", "x": 18, "y": 27}]} />

### Read and save

Scan all three lines at the bottom of the back of the card. You can also select a photo or enter the three values shown on the front. Check the document number, birth date and **document expiry**. The signing certificate can expire on a different date.

**NFC.** Choose **Read via NFC** and hold the card still against the device. If asked to read the signing certificate, present the same card again. The certificate links this copy to the card you use for signing.

**Card reader.** Connect the reader, insert the same card and choose **Read from reader**. Leave it in place until you see the result.

Check the preview. Tap **Save card** to keep a protected copy on this device. **Close** leaves without saving. After saving, unlock the copy to view it without the physical card, copy a field or export the portrait to Files or Photos. An exported picture remains outside the app.

<GuideScreenshot src="/img/guide/iphone/en/identity.png" alt="Photo and document details" caption="Photo and document details" steps={[{"text": "Check the document expiry against the date printed on the card.", "x": 79, "y": 91}]} />

### Choose a card and manage the PIN

The first card with a signing certificate becomes the default. Select another registered card and choose **Set as default** to change it. **Sign** and **Browser** share the method and card selection. You still need the physical card when signing.

With a signing certificate registered, open **PIN** to save your existing signing PIN. This does not change the PIN on the card. The card checks it when you sign.

After an update, check the existing entries before adding a card again. If an older copy has no signing certificate, read the same card to link the two. A matching name alone cannot identify a card.

Deleting the saved PIN leaves the card and photo in place. Deleting the saved copy removes the photo and personal details. Removing the entire card also clears its saved PIN and associated data on this device. Signed documents and exported photos stay where you saved them.

### Saved USB token PINs

When protected storage is available, saving a native token PIN is optional and off until you choose it. The saved credential belongs to the exact token, certificate and PIN role: **User PIN** and **Signature PIN** stay separate even if their values happen to match. Choose the correct role and certificate before approving. A dedicated signature PIN signs one document per operation. Manage or remove saved token PINs on the **USB tokens** settings page, including when the token is disconnected. Removing a saved PIN leaves the token PIN unchanged.

Apple can save a PIN from a connected token’s details or after successful signing. A manually saved PIN is marked unverified until the token accepts it in a successful signature. Reuse requires device authentication.

### Change the eID PIN

For an eligible eID in a reader connected to this device, open the selected card’s **Card options → Change PIN**. This action is also available from its settings or details. Token PIN changes are not available in eSemnBun.

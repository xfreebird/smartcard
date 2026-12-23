---
title: iPhone
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# iPhone

Starting with eSemnBun 0.2.12, compatible iPhones and Android devices can sign with a compatible contactless card over NFC. A compatible USB reader remains available. Use an active Moldovan electronic identity card with a valid signing certificate and its signing PIN. Install or update through your device’s channel on [Downloads](/downloads).

For USB, connect the reader using the appropriate [adapter](/devices). Lightning devices may need a powered Lightning adapter.

## Connect the reader and insert your card

Use an active Moldovan electronic identity card with a valid signing certificate and its signing PIN.

### Sign over NFC

Starting with eSemnBun 0.2.12, compatible iPhones and Android devices can sign with a compatible contactless card over NFC. A compatible USB reader remains available. Choose **With your phone · NFC** in **Sign** and add your document. Tap **Continue**, review the request and confirm your signing PIN. Hold the card near the phone’s NFC antenna until the app reports completion.

<GuideScreenshot src="/img/guide/iphone/en/nfc-sign.png" alt="The Sign screen with NFC selected" steps={[{"text": "The Sign screen with NFC selected", "x": 36, "y": 56}]} />

### Sign with a USB card reader

For USB, connect the reader with the appropriate [adapter](/devices), select **With a card reader** in **Sign**, and insert the card. When several cards are connected, select the intended holder before continuing.

<GuideScreenshot src="/img/guide/iphone/en/reader-sign.png" alt="The Sign screen with a USB card reader selected" steps={[{"text": "The Sign screen with a USB card reader selected", "x": 38, "y": 59}]} />

## Choose the identity that will sign

The first card you register with a signing certificate becomes your default. Adding more cards leaves that choice unchanged. **Sign** and **Browser** use the same signing method and card.

If **Sign** shows a card, check the cardholder’s name before signing. To check whether a PIN is saved or view the signing certificate, open **Settings → Signing → Saved cards** and tap a registered card. Viewing a card keeps your signing selection unchanged. NFC and USB use the same saved PIN for the same card.

<GuideScreenshot src="/img/guide/iphone/en/cards-current.png" alt="Card settings in an earlier version of eSemnBun." caption="Card settings in an earlier version of eSemnBun." steps={[{"text": "In the current app, open Settings → Signing → Saved cards to check a registered card’s PIN status and certificate.", "x": 29, "y": 34}]} />

<GuideScreenshot src="/img/guide/iphone/en/batch-current.png" alt="Review the selected document before tapping Continue." steps={[{"text": "Review the selected document before tapping Continue.", "x": 37, "y": 28}]} />

## Add documents and choose a signature format

### Choose how to sign

Choose **With your phone · NFC** in **Sign** and add your document. Tap **Continue**, review the request and confirm your signing PIN. Hold the card near the phone’s NFC antenna until the app reports completion.

For USB, connect the reader with the appropriate [adapter](/devices), select **With a card reader** in **Sign**, and insert the card. When several cards are connected, select the intended holder before continuing. With USB, keep the reader connected and the card inserted until the signature and timestamp are complete.

Open Sign and choose files from Files or a cloud provider. Download cloud-only documents first if access fails. You can also send files from another app through its share sheet to the eSemnBun extension. Expand the file list, inspect each name, remove unintended files from its options, and choose the requested format. PDFs use PAdES-T; other files use XAdES. Detached XML must travel with its unchanged original. XAdES-BES has no timestamp, T adds one, and C adds certificate/status references. Enveloping XML includes its source content. Timestamped signing requires the public trust services.

<GuideScreenshot src="/img/guide/iphone/en/sign.png" alt="Confirm the selected holder before signing." steps={[{"text": "Confirm the selected holder before signing.", "x": 45, "y": 28}, {"text": "Choose files, or add more documents to the current queue.", "x": 50, "y": 69}, {"text": "Expand the queue, then open an individual file’s options to choose its format, stamp or removal.", "x": 78, "y": 53}, {"text": "Review the complete queue, then tap the floating Sign button near the bottom.", "x": 68, "y": 85.5}]} />

## Place a visible stamp in a PDF

Open a queued PDF’s options and choose Add/Edit stamp. A visible stamp is optional artwork; the cryptographic signature remains the actual signing proof. Position the stamp away from existing text.

Stamp text follows the selected app language (Romanian, English or Russian).

In **Settings → Stamp**, choose the reason for PDFs you sign in the app and whether to show the “Signed with eSemnBun” line. Use the coat of arms of Moldova, choose **No picture** or select a custom SVG, PNG or JPEG from Files. You can also pick an image from Photos.

<GuideScreenshot src="/img/guide/iphone/en/stamp.png" alt="Drag the stamp to move it; drag its corner handles to resize it." steps={[{"text": "Drag the stamp to move it; drag its corner handles to resize it.", "x": 30, "y": 61}, {"text": "Select the page and choose Off, One page or All pages.", "x": 25, "y": 86}, {"text": "Optionally apply the placement to all queued PDFs, then choose Apply.", "x": 87, "y": 12}]} />

## Review the request and authorize signing

For website requests, inspect the requesting origin and the whole document list before allowing the operation. Cancel unexpected requests. For a local batch, review the queued documents and PIN sheet. Each new batch needs approval; a batch session covers only the listed documents and selected card.

<GuideScreenshot src="/img/guide/iphone/en/consent.png" alt="Check the requesting website and intended operation." steps={[{"text": "Check the requesting website and intended operation.", "x": 16, "y": 52}, {"text": "Review all documents; allow only a request you initiated.", "x": 86, "y": 91}]} />
<GuideScreenshot src="/img/guide/iphone/en/pin.png" alt="Check the holder and selected filenames." steps={[{"text": "Check the holder and selected filenames.", "x": 49, "y": 23}, {"text": "Enter the correct QSCD signing PIN in the protected field.", "x": 8, "y": 34}, {"text": "Use Remember PIN only on a trusted personal device; later access requires the offered device authentication.", "x": 86, "y": 40}, {"text": "Choose Sign to authorize, or Cancel to stop.", "x": 88, "y": 63}]} />

## Wait for completion and save the signed output

For NFC, hold the card in place until the app completes the scan. For USB, keep the reader connected and the card inserted until signing and timestamping finish.

In **Sign**, find the completed files under **Signed documents**. Tap **Share** beside a file to save it in Files or send it to another app. You can also share it later from **Documents**. Include the original file with a detached XML signature.

After successful NFC signing, eSemnBun saves the card’s public signing certificate on this iPhone. If the photo and details aren’t saved yet, tap **Add card details** to read them separately without a signing PIN. You can skip this step or do it later in **Settings → Signing → Saved cards**.

<GuideScreenshot src="/img/guide/iphone/en/progress.png" alt="Wait for the current signing stage to finish without removing the card." steps={[{"text": "Wait for the current signing stage to finish without removing the card.", "x": 10, "y": 45}]} />
<GuideScreenshot src="/img/guide/iphone/en/success.png" alt="Select the completed file to open it. Use Share beside its name to send a copy." steps={[{"text": "Select the completed file to open it. Use Share beside its name to send a copy.", "x": 39, "y": 29}]} />

## Recover from a failed document

Read the error on the affected item. Keep outputs that already completed and correct the input or connection before starting another deliberate batch. There is no automatic PIN retry. If the PIN is incorrect, stop and confirm the PIN and selected card; after three incorrect attempts the card can be blocked. The app cannot unblock it. Reconnecting cannot repair an invalid PDF.

<GuideScreenshot src="/img/guide/iphone/en/file-error.png" alt="Read the error on the failed item before making another attempt." steps={[{"text": "Read the error on the failed item before making another attempt.", "x": 50, "y": 72}]} />

## Verify a signed PDF and inspect its certificate

Verification needs a file, not a reader or PIN. In Verify, choose the signed PDF or XML. Expand each signature, then its certificate and technical sections. Check every signature when a file is countersigned. Offline results distinguish document integrity, cryptographic signature, embedded trust and timestamp information; they are not a current revocation check.

<GuideScreenshot src="/img/guide/iphone/en/verify-current.png" alt="The Verify screen" steps={[{"text": "The Verify screen", "x": 50, "y": 86}]} />

<GuideScreenshot src="/img/guide/iphone/en/verify.png" alt="Read the document verdict first. Expand each signer to inspect that signature." steps={[{"text": "Read the document verdict first. Expand each signer to inspect that signature.", "x": 34, "y": 37}, {"text": "Use Clear results in the navigation bar to clear this verification session.", "x": 91, "y": 10}]} />
<GuideScreenshot src="/img/guide/iphone/en/certificate.png" alt="Open Certificate details to inspect the signer’s public certificate, issuer and fingerprint." steps={[{"text": "Open Certificate details to inspect the signer’s public certificate, issuer and fingerprint.", "x": 40, "y": 72}]} />

<GuideScreenshot src="/img/guide/iphone/en/technical.png" alt="Expand Technical details under a signature to read the verification report. Select the same row again to collapse it." steps={[{"text": "Expand Technical details under a signature to read the verification report. Select the same row again to collapse it.", "x": 35, "y": 65}]} />

## Supply the original for a detached XML signature

A detached XML signature cannot prove the original document’s digest until its unchanged source is available. In the incomplete result, use Choose originals and select the matching original files in the system picker. Wait for the result to update. Selecting another file changes the evidence; a missing original alone does not prove modification.

<GuideScreenshot src="/img/guide/iphone/en/incomplete.png" alt="Read which original is missing." steps={[{"text": "Read which original is missing.", "x": 43, "y": 25}, {"text": "Choose the unchanged original files and wait for the updated check.", "x": 45, "y": 44}]} />

## Understand an unexpected verification result

Invalid means a signature or document-integrity check failed. Unconfirmed trust means the embedded chain is not confirmed; it is different from a proven altered document. Unsigned or unrecognized means no supported signature was found. Do not treat the filename or a green file icon as proof. An inaccessible saved file is unavailable, not necessarily unsigned.

<GuideScreenshot src="/img/guide/iphone/en/invalid.png" alt="Read the failed checks; obtain the correct signed file or unchanged original from its sender." steps={[{"text": "Read the failed checks; obtain the correct signed file or unchanged original from its sender.", "x": 40, "y": 25}]} />
<GuideScreenshot src="/img/guide/iphone/en/untrusted.png" alt="Read the trust warning separately from integrity and signature checks." steps={[{"text": "Read the trust warning separately from integrity and signature checks.", "x": 49, "y": 27}]} />
<GuideScreenshot src="/img/guide/iphone/en/unsigned.png" alt="Confirm that you chose the signed output, then inspect whether any supported signature was found." steps={[{"text": "Confirm that you chose the signed output, then inspect whether any supported signature was found.", "x": 48, "y": 27}]} />

## Find a saved document and open its signing details

In **Documents → Signed documents**, you’ll find signed, encrypted and decrypted files. Select a signed file to view signature details. Decrypt an encrypted file before checking its signatures. You can open or export the decrypted copy.

Open Documents and select a saved item. The signing-details modal uses the same verification presentation as Verify and does not replace the current Verify workspace. Preview opens the content; Share exports the chosen file. If a file has moved or is unreadable, choose it again from its real location.

<GuideScreenshot src="/img/guide/iphone/en/documents.png" alt="Select a filename to inspect its signatures. Use the adjacent actions to preview or share the file." steps={[{"text": "Select a filename to inspect its signatures. Use the adjacent actions to preview or share the file.", "x": 35, "y": 40}]} />
<GuideScreenshot src="/img/guide/iphone/en/details.png" alt="Expand a signer to see the checks. Use Preview or Share below the report." steps={[{"text": "Expand a signer to see the checks. Use Preview or Share below the report.", "x": 27.9, "y": 51.3}]} />

## Clear recent history while keeping saved documents

In Documents, switch to History, choose Clear list and confirm. Clearing history removes only the operation list. Your files remain in **Signed documents**. To delete an exported file, manage it in Files or its storage provider.

<GuideScreenshot src="/img/guide/iphone/en/history.png" alt="Find the filename, outcome and date in History. Switch to Signed documents to act on an output file." steps={[{"text": "Find the filename, outcome and date in History. Switch to Signed documents to act on an output file.", "x": 73, "y": 29}]} />

## Log in or sign on a website

Open **Browser**. On iPhone, tap a site in **Favorites**, including MPass, or enter its address above the app tabs. The site opens in eSemnBun. Tap the site name to edit its full address. On an unfolded iPhone Duo, the address field is at the top. Choose **Alongside app** to open an external browser and keep eSemnBun visible for signing.

<GuideScreenshot src="/img/guide/iphone/en/browser.png" alt="Favorites, the address field and signing status on iPhone." steps={[{"x": 16, "y": 39, "text": "Tap MPass in Favorites to open the site."}, {"x": 50, "y": 87, "text": "Tap the address field to open another website."}, {"x": 66, "y": 10, "text": "Check the active signing method. Tap the indicator if it needs attention."}, {"x": 90, "y": 10, "text": "Open Bookmarks to add or edit a saved site."}]} />

Tap the indicator beside Bookmarks to change the signing method or card for both **Browser** and **Sign**. An exclamation mark means you need to select or read a card, or connect a reader and insert the card.

<GuideScreenshot src="/img/guide/iphone/en/browser-authentication.png" alt="Browser settings in an earlier version of eSemnBun." caption="Browser settings in an earlier version of eSemnBun." steps={[{"text": "The current app uses Settings → Signing → Default method for both Sign and Browser.", "x": 83, "y": 71}]} />

On an open page, **Bookmarks → Save this page** fills in its title and address. Confirm the icon and save. If it is already saved, choose **Edit this bookmark**. From an external browser, copy the address and add it in eSemnBun. **Manage bookmarks** opens the saved list. **Add bookmark** opens a blank form. Choose an existing entry to edit it; confirm removal to delete it.

## Change language, appearance and privacy preferences

In **Settings**, Demo mode uses fictional data and produces no valid signatures. Turn it off to read your own card.

Choose Romanian, English, Russian or the system language, and Light, Dark or System appearance. About shows the installed version and support links.

In **Settings → Signing**, the icon beside **Default method** shows what’s selected. Waves mean **NFC** and a card means **Card reader**. Tap the row to switch if both are available. Changing the method in **Sign** or **Browser** updates both.

To change the card marked **Default**, open **Saved cards** under **Signing**. Select a card with a registered signing certificate and tap **Set as default**.

In **Settings → Stamp**, turn on **Show stamp when signing on websites** to choose the stamp position when a website requests a supported PDF signature. Website signing always uses the standard reason.

<GuideScreenshot src="/img/guide/iphone/en/cards-current.png" alt="Card settings in an earlier version of eSemnBun." caption="Card settings in an earlier version of eSemnBun." steps={[{"text": "In the current app, open Saved cards under Signing to choose your default card.", "x": 29, "y": 34}]} />

<GuideScreenshot src="/img/guide/iphone/en/saved-cards.png" alt="Saved cards in an earlier version of eSemnBun." caption="Saved cards in an earlier version of eSemnBun." steps={[{"text": "To find Forget card in the current version, open the card in Saved cards.", "x": 80, "y": 30}]} />

### Read a card and save its photo

Signing successfully adds the card to **Settings → Signing → Saved cards** even if you leave the PIN unsaved. You can also add the card by reading its photo and details. This read requires no signing PIN.

1. In **Saved cards**, tap **Read card** or **+**. Choose **NFC** or **Card reader**.
2. Scan all three lines on the back of the card, choose a photo of the back or enter the document number, birth date and expiry date manually. Check the three values against the card.
3. For NFC, tap **Read via NFC** and hold the card against the top of the iPhone until the scan finishes. With a reader, insert the same card and tap **Read from reader**.
4. Review the photo and details. During the same read, eSemnBun automatically checks whether the public signing certificate matches the document.
5. In the preview, tap **Save card** to keep the photo and details on this iPhone, linked to the signing card if there’s a match. Tap **Close** to leave without saving. Both buttons stay visible as you scroll.
6. Buttons to copy individual values and export the photo appear on this screen only after the card is saved. **Save PIN** also appears if the signing certificate matches and you haven’t already saved the PIN.

When you switch apps, eSemnBun keeps the fields you entered or scanned and the photo and details from a completed read in memory. Closing the card screen or losing access to protected data on your iPhone clears this draft. To reopen a saved copy after switching apps, authenticate again.

### Save the signing PIN

Saving the PIN is optional. For a registered signing card, open **Settings → Signing → Saved cards**, select the card and tap **Save PIN**. You don’t need a photo to manage the PIN or sign.

Enter the card’s existing signing PIN twice (4–8 digits). Keychain stores it only on this iPhone for use with both NFC and a card reader. The card checks the PIN only when you sign.

### Manage a saved card

You can save several cards. A saved photo alone can’t be used to sign.

Open **Saved cards** and tap the card you want. If two names match, check the card reference. The **PIN** row shows whether you’ve saved a PIN. If a **Signing certificate** is available, expand it to check its expiry.

Under **Photo and details**, tap **Read card** if you haven’t saved a copy yet. If you have a copy, tap **Unlock** and authenticate on your device to open it without the card. If it’s already open, tap **View**.

After an update, your saved cards appear here automatically. If a saved copy has no signing certificate, select its entry in **Saved cards** and tap **Link to card**. Read the same card again using NFC or a connected card reader. If the copy is unlocked, eSemnBun can fill in the three printed values so you can skip scanning the back. No signing PIN is needed.

- **Delete saved PIN** keeps the card and its photo. It does not change the PIN on the card or unblock it.
- **Delete saved copy** in the photo viewer removes just the photo and document details.
- **Forget card** removes this card, its saved PIN and linked copies from this device. **Your signed documents stay where you saved them.**

## Use Shortcuts, Siri, Spotlight and Handoff

In Apple Shortcuts, create a shortcut, add an action, search eSemnBun and choose Open Documents, Prepare PDF for Signing or Verify PDF. Supply a PDF to the prepare/verify actions. Prepare opens eSemnBun with the PDF queued; you still review and approve signing in the foreground. Verify returns an offline result and opens the details. PDF input is limited to 32 MiB. Run a configured shortcut from Shortcuts or an available Siri phrase; Siri never receives your card PIN.


1. Open Shortcuts, add an action and search for eSemnBun.
2. Choose Open Documents, Prepare PDF for Signing or Verify PDF; provide a PDF when required.
3. Run the shortcut. Review the prepared queue or offline result in eSemnBun; signing still needs your approval.

For document search, enable Find signed documents in Siri and Spotlight in Settings, complete a signed app-owned PDF/XML, then search its filename in Spotlight. The opt-in index exposes filenames and dates, not document bodies, PINs or certificate identity. Current system Open/Search schemas require supported OS/SDK features; suggestions depend on your device, language and system settings. With Handoff enabled on compatible Apple devices, open Documents on one device and use its continuation affordance on the other. Handoff resumes Documents navigation; it does not transfer a PDF, PIN or card session. Siri, Spotlight and Handoff availability should be checked on your installed build; these documentation captures demonstrate app controls rather than a live cross-device result.
<GuideScreenshot src="/img/guide/iphone/en/settings.png" alt="Enable document discovery only if you want signed filenames and dates available to Siri and Spotlight." steps={[{"text": "Enable document discovery only if you want signed filenames and dates available to Siri and Spotlight.", "x": 85, "y": 62.5}, {"text": "After creating a signed app-owned document, search its filename in Spotlight and open the result."}, {"text": "For Handoff, open Documents on one compatible device and choose its continuation affordance on the other."}]} />

## Use a smaller or wider iPhone window

Portrait uses compact tabs. Rotate the phone or expand a supported device/window when you need more space for the card and files. Scroll to reach document options and the PIN review when the keyboard reduces available space. Device posture and rotation support follow iOS; do not assume a foldable posture is identical to a standard landscape phone.

## Get help without sharing secrets

In **Sign**, tap **How it works** and scroll to **Card problems?** for troubleshooting steps.

For no reader, check the cable, adapter and power. For an empty reader, reinsert the card and wait. For a repeated card error, stop the operation before reconnecting. For a locked PIN, contact the official card provider. When requesting [support](/support), include app/iOS versions, reader and adapter models and reproduction steps with a fictional sample. Never send your PIN, private identity details or confidential documents.

If the NFC session is interrupted, keep the card near the antenna until the scan closes. Confirm the selected card and PIN before retrying a failed PIN entry. You can switch to a compatible USB reader in Sign.

## Other guides

[iPhone](./ios.md) · [iPad](./ipad.md) · [macOS](./macos.md) · [Android](./android.md) · [Linux](./linux.md)

<!-- file-protection-guides -->


## Encrypt a file with a password

In **Documents**, select the **Protect files** shield in the toolbar. In the form, choose **Encrypt** or **Decrypt**, then select a file you can read.

No card is needed. Create a password for this file and send it to the recipient through a separate trusted channel. This is not your card PIN. Encryption creates a separate output; keep the original until you have checked the result.

In version 0.2.13, choose **Password** and select AES-128, AES-192 or AES-256. AES-256 is the default. To encrypt for a recipient, choose **RSA certificate** and select their public encryption certificate (.cer or .der). By default, use a certificate intended for encryption. **Card public key compatibility** explicitly allows the card’s public RSA key. Exporting it or encrypting a file does not prove that the card can decrypt; the matching card must support the required private-key operation.

<GuideScreenshot src="/img/guide/iphone/en/documents-protection-light.png" alt="In Documents, open Protect files using the shield in the toolbar." steps={[{"text": "In Documents, open Protect files using the shield in the toolbar.", "x": 90, "y": 10}]} />

<GuideScreenshot src="/img/guide/iphone/en/protect-password-light.png" alt="Select the source file and Password. Choose the AES key size, enter and confirm a password, then choose Encrypt." steps={[{"text": "Select the source file and Password. Choose the AES key size, enter and confirm a password, then choose Encrypt.", "x": 81, "y": 55}]} />

<GuideScreenshot src="/img/guide/iphone/en/protect-certificate-light.png" alt="Choose RSA certificate, then select the recipient’s public encryption certificate. Encryption does not require the recipient’s PIN." steps={[{"text": "Choose RSA certificate, then select the recipient’s public encryption certificate. Encryption does not require the recipient’s PIN.", "x": 43.1, "y": 69.1}, {"text": "Use Card public key compatibility only when the workflow requires the card’s public RSA key.", "x": 35.2, "y": 55.2}]} />

<GuideScreenshot src="/img/guide/iphone/en/protect-complete-light.png" alt="The result is saved in Documents. Choose Save a copy to export it, or Done to return." steps={[{"text": "The result is saved in Documents. Choose Save a copy to export it, or Done to return.", "x": 50, "y": 68}]} />

Choose **Encrypt** or **Decrypt**. The new output is saved automatically in **Documents → Signed documents**. Choose **Done** to return, or **Save a copy** to export it to Files or another location. The original is kept.

The **Signed documents** list also includes encrypted and decrypted files. Use the filename and operation label to identify the result. Encryption alone does not sign a file. Decrypt it before opening or verifying its contents.


## Decrypt a received file

In **Documents**, select the **Protect files** shield in the toolbar. In the form, choose **Encrypt** or **Decrypt**, then select a file you can read.

For a password-encrypted file, obtain the password from the sender through a separate trusted channel. The file specifies the AES key size. For an RSA-encrypted file in version 0.2.13, connect the card that holds the recipient’s matching encryption key, read the card and authorize decryption with its PIN.

<GuideScreenshot src="/img/guide/iphone/en/documents-protection-light.png" alt="In Documents, open Protect files using the shield in the toolbar." steps={[{"text": "In Documents, open Protect files using the shield in the toolbar.", "x": 90, "y": 10}]} />

<GuideScreenshot src="/img/guide/iphone/en/protect-decrypt-light.png" alt="Select the encrypted file. When Password appears, enter the password the sender shared separately and choose Decrypt." steps={[{"text": "Select the encrypted file. When Password appears, enter the password the sender shared separately and choose Decrypt.", "x": 83, "y": 48}]} />

<GuideScreenshot src="/img/guide/iphone/en/protect-rsa-decrypt.png" alt="For an RSA file, connect the recipient’s card and reader and choose Read my card. Authorize with that card’s PIN." steps={[{"text": "For an RSA file, connect the recipient’s card and reader and choose Read my card. Authorize with that card’s PIN.", "x": 30.8, "y": 68.2}]} />

<GuideScreenshot src="/img/guide/iphone/en/protect-decrypt-complete-light.png" alt="The result is saved in Documents. Choose Save a copy to export it, or Done to return." steps={[{"text": "The result is saved in Documents. Choose Save a copy to export it, or Done to return.", "x": 50, "y": 68}]} />

Open and check the saved output before relying on it. MoldSign-compatible encryption does not authenticate file contents: successful decryption alone does not prove integrity or the correct password.

Choose **Encrypt** or **Decrypt**. The new output is saved automatically in **Documents → Signed documents**. Choose **Done** to return, or **Save a copy** to export it to Files or another location. The original is kept.

The **Signed documents** list also includes encrypted and decrypted files. Use the filename and operation label to identify the result. Encryption alone does not sign a file. Decrypt it before opening or verifying its contents.


## Sign on a computer

Your iPhone can be the card reader of a computer that runs eSemnBun on macOS, Windows or Linux. The computer sends only what a signature needs: the names of the documents, the website if one asked, and a cryptographic hash. Documents stay on the computer and the PIN stays on this iPhone. This journey is not illustrated yet. It applies to versions that show **Sign on a computer** in Settings.

1. On the computer, open eSemnBun, then **Sign**, choose **Phone** and **Connect a phone…**. It shows a connection code.
2. Open the Camera on this iPhone, point it at the code and open the eSemnBun link.
3. In **Connect this phone to ‹computer›?** choose **Connect**. Allow Bluetooth when the system asks: eSemnBun uses it only to talk to the computers you connected. Connect only a computer you are using right now.
4. Type the six digits that the computer now shows.
5. Open **Settings → Sign on a computer**. **Card used** shows the card the computer will sign with. If none is shown, choose **Read the card** and hold the card to the iPhone, or choose a card on the Sign screen.
6. Keep eSemnBun open while you sign on the computer. Each batch arrives as a request that names the computer, the documents and the card holder. Refuse it or choose **Sign**, enter the PIN or use the saved one, then hold the card to the iPhone for each document, or leave it in a connected reader. The PIN is asked once per batch.

A computer can reach this iPhone only while eSemnBun is open on its screen. Leaving the app ends the connection and forgets the PIN of the batch. A wrong PIN is never tried again automatically; the computer is told how many attempts remain.

What was signed appears in the app's history as **Signed for ‹computer›**. To stop trusting a computer, open **Settings → Sign on a computer** and choose **Forget** next to it. Forgetting the last computer also deletes this iPhone's connection key.

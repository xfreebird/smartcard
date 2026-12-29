---
title: Android tablet
sidebar_position: 5
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Android tablet

Choose NFC on a compatible device or connect a USB card reader. To sign, use your eID and its signing PIN. A saved photo is optional. Verification works without the card.

Numbered circles point to the controls used in each journey. Tap an image to enlarge it.

A wide tablet window uses a left navigation rail and keeps signing controls in the content area. Rotate to landscape for more room. In split screen or a narrow window, the same app switches to compact navigation; enlarge the window to restore the rail. These are native tablet captures, not enlarged phone images. For compact navigation, see the [phone guide](./android.md).

## Use NFC or a USB reader

Install [eSemnBun](/downloads/) and open **Sign**. You can choose how to sign before selecting a document.

In **Sign**, choose **NFC** to sign with a contactless card. Choose the document first. Review the files and confirm the PIN, then hold the card still against the device when prompted. One scan covers the batch. **Read card** opens the optional photo and details workflow.

<GuideScreenshot src="/img/guide/android-tablet/en/nfc-sign.png" alt="Signing over NFC" caption="Signing over NFC" steps={[{"text": "Choose a document to start signing.", "x": 48, "y": 93}]} />

### Sign with a USB card reader

For USB, connect the reader with the appropriate [adapter](/devices), select **Card reader or USB token** in **Sign**, and insert the card. When several cards are connected, select the intended holder before continuing.

<GuideScreenshot src="/img/guide/android-tablet/en/reader-sign.png" alt="The Sign screen with a USB card reader selected" steps={[{"text": "Check the cardholder and use View to open saved details.", "x": 65, "y": 29}]} />

### USB tokens in 0.2.28

Compatible native ePass2003 and SafeNet eToken IDPrime profiles, including compatible Fusion devices, can sign directly. Check the [profiles and limits](/devices/); a model name alone does not establish support. In **Sign**, choose **Card reader or USB token**, connect the token and select its exact signing certificate before continuing.

USB tokens use this USB choice, not NFC. On iPhone or Android, NFC remains available for a compatible eID; on iPad use a compatible USB connection. Keep the token connected until signing finishes.

## 2. Add files and prepare a batch

### Choose how to sign

Choose **With your phone · NFC** in **Sign** and add your document. Tap **Continue**, review the request and confirm your signing PIN. Hold the card near the device’s NFC antenna until the app reports completion. Android devices need NFC enabled.

For USB, connect the reader with the appropriate [adapter](/devices), select **Card reader or USB token** in **Sign**, and insert the card. When several cards are connected, select the intended holder before continuing. With USB, keep the reader connected and the card inserted until the signature and timestamp are complete.

The original input remains separate from the signed output. You can also share documents from Files or another app to eSemnBun.

<GuideScreenshot src="/img/guide/android-tablet/en/sign.png" alt="Add files and prepare a batch" steps={[{"text": "Check the selected reader and cardholder.", "x": 17.3, "y": 68}, {"text": "Tap Add another document to include more files.", "x": 47.4, "y": 52}, {"text": "Review the expanded document rows. Open each file menu to change its format, stamp, or remove it.", "x": 70, "y": 27}, {"text": "Tap Continue to review the request before you enter the PIN.", "x": 66, "y": 93}]} />

## 3. Choose PDF or XML signatures

PDF signature (PAdES-T) embeds the signature in a PDF. XAdES creates XML: keep the original beside a detached signature. Timestamped and validation-data formats need the relevant trust services. A visible stamp is optional and does not replace the digital signature.

<GuideScreenshot src="/img/guide/android-tablet/en/format.png" alt="Choose PDF or XML signatures" steps={[{"text": "Open the file’s three-dot menu. Choose the signature format for that file; remove a mistaken input from the same menu.", "x": 84.9, "y": 34}, {"text": "For PDFs, enable the visible-stamp option if you want to place a stamp before approval. XML signing here produces a detached signature; retain the original.", "x": 70, "y": 53}]} />

## 4. Place an optional visible stamp

The placement editor opens before the PIN request when a stamp is enabled. Review page content to avoid covering important text.

The stamp labels follow the app language chosen in General settings.

<GuideScreenshot src="/img/guide/android-tablet/en/stamp.png" alt="Place an optional visible stamp" steps={[{"text": "Drag the stamp on the page; use its resize handles to fit the available space.", "x": 38, "y": 57}, {"text": "Select a single page, all pages or specific pages.", "x": 46.1, "y": 80}, {"text": "Choose whether the placement applies to all queued PDFs, then tap Apply. Cancel returns without approving a signature.", "x": 93.9, "y": 96}]} />

### Different page sizes

Choose one page, all pages or a page range. On a PDF with both portrait and landscape pages, check each selected page in the preview. Drag the stamp away from text and resize it from a corner. The artwork keeps its proportions. [Choose a custom image](./android-tablet/preferences.md) in settings. A visible stamp alone cannot prove who signed.

To move the stamp on just one of several pages, turn off **Same place on every page**. Open that page and adjust its stamp. Leave the switch on to move all the stamps together.

## 5. Review and authorize

Check the holder, document names, format, and requesting website when one is shown. You can reuse a saved PIN for the selected card when device authentication is available. Never send your PIN in a support request.

<GuideScreenshot src="/img/guide/android-tablet/en/pin.png" alt="Review and authorize" steps={[{"text": "Enter the selected card’s signing PIN in the protected field. The approval covers only the listed request.", "x": 31.8, "y": 54}, {"text": "Tap Sign. Keep the app and reader available while the batch completes. Cancel if the request is unexpected.", "x": 60.9, "y": 63}]} />

## Follow signing progress

The progress card names the active stage: connecting, authentication, certificate read, PIN verification, signing, timestamping, revocation information, or writing the output. A stage can take time while an external service responds.

<GuideScreenshot src="/img/guide/android-tablet/en/sign-progress.png" alt="Follow signing progress" steps={[{"text": "After approval, watch the active stage and keep the reader connected. Wait for a completed result before opening or sharing the output.", "x": 8.0, "y": 16}, {"text": "If the operation reports an error, follow that message. Do not enter the PIN repeatedly or start another batch while the current request is active."}]} />

## Recover from a failed item

An error belongs to the affected file. Review the remaining rows and completed outputs; a failure is not evidence that every document failed. This illustration shows a timestamp-service error on one item in a mixed batch.

<GuideScreenshot src="/img/guide/android-tablet/en/sign-failure.png" alt="Recover from a failed item" steps={[{"text": "Read the message under the failed file. For a timestamp/network error, restore connectivity or wait for the service to recover. For an unreadable input, replace it with a valid source file.", "x": 45.2, "y": 33}, {"text": "Keep successful outputs, correct the cause, and deliberately start a new signing attempt only for the files that still need it. There is no automatic PIN retry; after a wrong-PIN warning, stop and confirm the card and PIN before any further attempt."}]} />

## 6. Open, save, or share the result

On Android 10 and later, ordinary signed output is saved under Downloads/eSemnBun. Keep both the XML and original document for detached XAdES. If one file fails, read its error and check completed files before starting another batch.

<GuideScreenshot src="/img/guide/android-tablet/en/results.png" alt="Open, save, or share the result" steps={[{"text": "Use the signatures button beside a file to inspect its signatures.", "x": 66, "y": 23}, {"text": "Use the Share icon beside the filename to send a copy.", "x": 70, "y": 23}, {"text": "View in Documents opens the saved library.", "x": 48.4, "y": 43}]} />

## 7. Check a signed document

Verification does not require the card or PIN. A green result refers to the checks shown, not to the filename or the presence of a visible stamp.

<GuideScreenshot src="/img/guide/android-tablet/en/verify-current.png" alt="The Verify screen" steps={[{"text": "Choose a signed PDF or XML. Read its verdict, signer and checks.", "x": 3.0, "y": 19}, {"text": "Expand Technical details to see the report, then tap again to collapse it.", "x": 53.0, "y": 48}, {"text": "Use the bottom button to choose another signed document.", "x": 53.0, "y": 93}, {"text": "Use Clear results in the navigation bar to clear this verification session.", "x": 97.5, "y": 8}]} />

## Understand an invalid signature

Invalid means that document integrity or the cryptographic signature check failed. It can indicate changed bytes or a damaged/incorrect signature. A valid-looking stamp, familiar filename, or recognized author does not override this result.

<GuideScreenshot src="/img/guide/android-tablet/en/verify-invalid.png" alt="Understand an invalid signature" steps={[{"text": "Read Invalid signature and the failed check. Do not treat this copy as verified.", "x": 3.0, "y": 21}, {"text": "Expand Technical details, compare with the sender’s original signed output, and request a fresh intact copy if needed. Check every listed signature when the document contains more than one.", "x": 53.0, "y": 51}]} />

## Understand an unconfirmed trust chain

Cannot be confirmed is distinct from Invalid signature. In this example the signature and document integrity pass, but the certificate is outside the recognized MDQSign chain. Missing original documents can also produce an unconfirmed result, with a different explanation.

<GuideScreenshot src="/img/guide/android-tablet/en/verify-unconfirmed.png" alt="Understand an unconfirmed trust chain" steps={[{"text": "Read the reason below Cannot be confirmed and inspect the separate Integrity, Signature, and Trust chain checks.", "x": 3.0, "y": 21}, {"text": "Inspect certificate details to identify the signer and issuer. Establish the required trust with the sender or receiving service before relying on the document. Offline integrity checks do not establish current revocation status or guarantee legal acceptance.", "x": 53.0, "y": 45}]} />

## Recognize an unsigned or unsupported file

No signature means the app found no signature it can read in the selected file. You may have selected the unsigned input, or the file may use an unsupported signature format. A picture of a signature is not an electronic signature.

<GuideScreenshot src="/img/guide/android-tablet/en/verify-none.png" alt="Recognize an unsigned or unsupported file" steps={[{"text": "Read No signature, then check that you selected the completed signed PDF or the XML signature rather than its unsigned original.", "x": 3.0, "y": 21}, {"text": "Choose the correct signed output and verify again. Ask the sender for a supported PDF/XML signature if the result remains unchanged.", "x": 53.0, "y": 93}]} />

## 8. Inspect certificate and technical details

An invalid signature differs from an unconfirmed trust chain. Missing originals or unavailable trust information can prevent a complete conclusion. Inspect the separate checks before relying on a document.

<GuideScreenshot src="/img/guide/android-tablet/en/certificate.png" alt="Inspect certificate and technical details" steps={[{"text": "Expand Certificate details to inspect the signer, issuer, serial number, public key, and fingerprint. Scroll within the screen if needed.", "x": 53.0, "y": 45}, {"text": "Expand Technical details for the checks behind the verdict; collapse it when finished.", "x": 53.0, "y": 57.1}]} />

<GuideScreenshot src="/img/guide/android-tablet/en/verify-technical.png" alt="Expanded technical details" steps={[{"text": "Read the diagnostics for this signature. Tap Technical details again to collapse the report.", "x": 38.4, "y": 50}]} />

## 9. Supply the original for detached XML

Detached XML contains a reference to the signed document. Its original bytes are needed to check the document digest.

<GuideScreenshot src="/img/guide/android-tablet/en/original.png" alt="Supply the original for detached XML" steps={[{"text": "Tap Choose the signed document and select the exact original named in the message.", "x": 3.0, "y": 33}, {"text": "Wait for the refreshed result. A modified or different original will not match the signature. Share the XML together with the matching original."}]} />

## 10. Find signed documents

In **Signed documents**, you can also find encrypted and decrypted files. Select a signed file to view signature details. An encrypted file offers decryption; its ciphertext is not sent to signature verification. Decrypted files retain their output type and can be opened or exported.

Documents contains a signed-output library and a separate activity history. A saved entry is a shortcut to a file, not a substitute for a backup.

<GuideScreenshot src="/img/guide/android-tablet/en/documents.png" alt="Find signed documents" steps={[{"text": "Choose the signatures icon to inspect the signed file.", "x": 64, "y": 21}, {"text": "Choose Share directly on the file row, or open More actions for Open, Verify, Protect files and Save as.", "x": 71, "y": 21}]} />

## 11. Read signing details without losing your list

The modal’s verdict is a fresh verification, not just a historical “signed” label. An unavailable file reports an access error; reselect a moved file in Verify.

<GuideScreenshot src="/img/guide/android-tablet/en/details.png" alt="Read signing details without losing your list" steps={[{"text": "Read the verification result and expand Technical details to inspect the checks.", "x": 29.1, "y": 65}, {"text": "Use Open or Share below the result. Close returns to the document list.", "x": 31.2, "y": 73}]} />

## 12. Clear history while keeping documents

History lists document operations and website requests. Clearing it does not clear Signed documents or delete signed files on storage.

<GuideScreenshot src="/img/guide/android-tablet/en/history.png" alt="Clear history while keeping documents" steps={[{"text": "Choose History to see the full filename, outcome and date for each operation.", "x": 41.8, "y": 14}, {"text": "Clear the activity list to remove history entries while keeping saved documents.", "x": 69.3, "y": 14}]} />

## 13. Sign on a website

Open **Browser** and choose a saved tile (including MPass) or enter a website address. Select **In app** or **External browser** before opening the site. You can turn the service on or off directly in Browser. If the service is off when you open a site, choose **Start and open** to continue to that address. The indicator beside Bookmarks shows the active signing method. Tap it to choose NFC or Card reader; an exclamation mark means that method needs attention. For NFC, read or select an identity. For a reader, connect it and insert your card.

Use only a service whose address and request you recognize. The app is independent from the Moldovan government; official sources are linked in Browser and About. Website appearance can differ from these illustrations.

<GuideScreenshot src="/img/guide/android-tablet/en/browser.png" alt="Sign on a website" steps={[{"text": "Tap the method icon to switch between NFC and the reader.", "x": 91, "y": 8}, {"text": "Turn on Browser service to sign in another browser on this device.", "x": 73, "y": 14}, {"text": "Choose In app and enter the address or open a bookmark.", "x": 59, "y": 19}, {"text": "To include a visible stamp on website requests, open Settings → Stamp. Check the website and card before approving."}]} />

<GuideScreenshot src="/img/guide/android-tablet/en/browser-authentication.png" alt="On compatible devices, open Authentication to choose NFC or a card reader." steps={[{"text": "Choose NFC or Card reader. The blue row is selected.", "x": 35, "y": 50}, {"text": "Choose a known card and check its serial number.", "x": 38, "y": 69}, {"text": "Use Read NFC card to identify another card. This step does not ask for a PIN.", "x": 51, "y": 77}]} />

Changing the signing method or selected NFC card here also changes it in **Sign**. Check the holder before you approve.

### USB token PIN saving

In the candidate apps on supported platforms, the app’s PIN prompt for native ePass2003 browser requests offers optional saving whenever protected storage is available, just as PDF signing does. Each USB website request still needs fresh consent and protected retrieval of a saved PIN. The app stores a newly entered browser PIN only after the matching operation succeeds and its signature is verified. This expanded saving flow in the browser remains pending focused acceptance.

## Use browser controls and services

Open **Browser** and choose a saved tile (including MPass) or enter a website address. On an open page, **Bookmarks → Save this page** fills in its title and address. Confirm the icon and save. If it is already saved, choose **Edit this bookmark**. From an external browser, copy the address and add it in eSemnBun.

<GuideScreenshot src="/img/guide/android-tablet/en/browser-menu.png" alt="Use browser controls and services" steps={[{"text": "Use the bookmark menu to open a saved service.", "x": 94, "y": 31}, {"text": "Dismiss the menu, enter a full HTTPS address, and tap Go. Use Back, Forward, and Reload to navigate; Close returns to the Browser workspace."}]} />

## Add a useful bookmark

On an open page, **Bookmarks → Save this page** fills in its title and address. Confirm the icon and save. If it is already saved, choose **Edit this bookmark**. From an external browser, copy the address and add it in eSemnBun.

<GuideScreenshot src="/img/guide/android-tablet/en/bookmark.png" alt="Add a useful bookmark" steps={[{"text": "Enter a title and the service URL.", "x": 38, "y": 40}, {"text": "Choose an icon, then Save. Cancel leaves bookmarks unchanged.", "x": 44, "y": 54}]} />

## Edit or remove bookmarks

**Manage bookmarks** opens the saved list. **Add bookmark** opens a blank form. Choose an existing entry to edit it; confirm removal to delete it.

<GuideScreenshot src="/img/guide/android-tablet/en/bookmarks.png" alt="Edit or remove bookmarks" steps={[{"text": "Tap a bookmark row to edit its title, URL, or icon; save the changes.", "x": 38, "y": 44}, {"text": "Use the trash button to remove a shortcut, or Add bookmark to create another. Close returns to browsing.", "x": 62, "y": 69}]} />

## Reset a website session

Open Bookmarks → Clear browsing data. Clearing cookies signs you out. Removing cookies or history closes the current page; app documents remain stored.

<GuideScreenshot src="/img/guide/android-tablet/en/browser-data.png" alt="Reset a website session" steps={[{"text": "Select cache, cookies, and/or browser history according to what you want to reset.", "x": 36, "y": 51}, {"text": "Tap Clear selected data to apply, or Cancel to keep the session.", "x": 61, "y": 60}]} />

## 14. Inspect or refresh the card

Select a card in [**Settings → Cards and devices**](./android-tablet/saved-cards.md) to review its certificate, add a photo or manage the stored PIN. You can skip the photo and sign right away.

<GuideScreenshot src="/img/guide/android-tablet/en/card.png" alt="Signing certificate" caption="Signing certificate" steps={[{"text": "Check the certificate expiry.", "x": 16, "y": 80}]} />

## 15. Language, appearance, demo, and support

Select a card in [**Settings → Cards and devices**](./android-tablet/saved-cards.md) to review its certificate, add a photo or manage the stored PIN. You can skip the photo and sign right away.

The icon next to **Default method** shows waves for NFC and a card for the reader. Tap it to change the method. **Sign** and **Browser** use the same choice. Change the default card in **Saved cards**.

<GuideScreenshot src="/img/guide/android-tablet/en/cards-current.png" alt="Signing settings" caption="Signing settings" steps={[{"text": "Find saved cards under Signing.", "x": 17, "y": 26}]} />

Change language and appearance in Settings. In **Settings**, turn on **Demo mode** and confirm to try fictional cards and sample documents. The results are simulations and do not count as valid signatures. Turn it off before signing with your own card.

### Use a custom stamp

Open the **Stamp** section of settings. Choose the coat of arms, no picture or a custom image. Select a PNG, JPEG or simple SVG and check the preview. Set the signing reason and choose whether the app name appears. Website requests use the standard reason.

### Check a reader

In **Diagnostics**, use the device report to check a reader or token without entering a PIN. The report identifies devices; signing still requires a supported profile and eligible certificate. Review the report before sharing it.

For an intermittent problem, turn on **Diagnostic log** in the same section, reproduce the issue once and switch logging off. Review the log before you share it. You can delete it here too.

<GuideScreenshot src="/img/guide/android-tablet/en/settings.png" alt="Diagnostics and help" caption="Diagnostics and help" steps={[{"text": "Review the diagnostic options.", "x": 19, "y": 69}]} />

### USB tokens in 0.2.28

Open **Settings → Cards and devices → USB tokens**. The stable **USB tokens** switch controls native profiles independently of optional installed clients. It starts on for a new installation and preserves an earlier explicit off choice after an update. Native ePass2003 and IDPrime do not require the experimental switch.

## Troubleshooting

| Problem | What to do |
| --- | --- |
| Reader missing | Check OTG/USB host support, adapter, and cable; reconnect and grant USB access. |
| Empty or unreadable card | Reinsert it and wait; use Re-read once the reader is ready. |
| Incorrect PIN or remaining-attempt warning | Stop and confirm the selected card and PIN. Repeated attempts can block the card. |
| Timestamp or network error | Check connectivity and the service error, then review completed outputs before retrying. |
| File moved or cloud-only | Download it locally, select it again, or open it from Verify. |
| Website login/download problem | Check the address and connection. Signed-in browser downloads may need an external browser. |

For background on result meanings, see [Signing and verification](/docs/signing). For reader and adapter choices, see [Devices](/devices).

<!-- file-protection-guides -->

If the NFC session is interrupted, keep the card near the antenna until the scan closes. Confirm the selected card and PIN before retrying a failed PIN entry. You can switch to a compatible USB reader in Sign.

## Encrypt a file with a password

Open **Documents**, then choose **More actions → Protect files** in the top toolbar. Choose **Encrypt** or **Decrypt**, then select a file you can read.

No card is needed. Create a password for this file and send it to the recipient through a separate trusted channel. This is not your card PIN. Encryption creates a separate output; keep the original until you have checked the result.

Choose **Password** and select AES-128, AES-192 or AES-256. AES-256 is the default. To encrypt for a recipient, choose **RSA certificate** and select their public encryption certificate (.cer or .der). By default, use a certificate intended for encryption. **Card public key compatibility** explicitly allows the card’s public RSA key. Exporting it or encrypting a file does not prove that the card can decrypt; the matching card must support the required private-key operation.

<GuideScreenshot src="/img/guide/android-tablet/en/protect-menu-light.png" alt="Open file protection" steps={[{"text": "In Documents, open the three-dot menu and choose Protect files.", "x": 91.0, "y": 15}]} />

<GuideScreenshot src="/img/guide/android-tablet/en/protect-password-light.png" alt="Encrypt a file with a password" steps={[{"text": "Choose Encrypt, then select the source file.", "x": 45.7, "y": 28}, {"text": "Choose Password and select the AES key size. AES-256 is selected initially.", "x": 60.0, "y": 46}, {"text": "Enter and confirm a file password, then choose Encrypt.", "x": 30.6, "y": 55}]} />

<GuideScreenshot src="/img/guide/android-tablet/en/protect-certificate-light.png" alt="Encrypt for an RSA recipient" steps={[{"text": "For a recipient with an RSA encryption key, choose RSA certificate.", "x": 59.3, "y": 37}, {"text": "Select the recipient’s public .cer or .der certificate. To encrypt for your own card, connect its reader and choose Read my card.", "x": 38.4, "y": 52}, {"text": "Use Card public key compatibility only when the workflow requires the card’s public RSA key.", "x": 48.4, "y": 43}]} />

<GuideScreenshot src="/img/guide/android-tablet/en/protect-complete-light.png" alt="Encrypted file saved" steps={[{"text": "Check the saved filename. This output is already in Documents.", "x": 29.6, "y": 29}, {"text": "Choose Save as… only if you also want a copy in another location.", "x": 46.4, "y": 84}, {"text": "Choose Close to return to the app. The saved file remains in Documents.", "x": 47.1, "y": 89}]} />

Choose **Encrypt** or **Decrypt**. The result is saved automatically in the app’s private storage and appears in **Documents → Signed documents**. Choose **Close** when finished, or **Save as…** to export it with the Android file picker. The original is kept.

The **Signed documents** list also includes encrypted and decrypted files. Use the filename and operation label to identify the result. Encryption does not create a digital signature; encrypted files must be decrypted before you can open or verify their contents.

## Decrypt a received file

Open **Documents**, then choose **More actions → Protect files** in the top toolbar. Choose **Encrypt** or **Decrypt**, then select a file you can read.

For a password-encrypted file, obtain the password from the sender through a separate trusted channel. The file specifies the AES key size. For an RSA-encrypted file, connect the card that holds the recipient’s matching encryption key, read the card and authorize decryption with its PIN.

<GuideScreenshot src="/img/guide/android-tablet/en/protect-menu-light.png" alt="Open file protection" steps={[{"text": "In Documents, open the three-dot menu and choose Protect files.", "x": 91.0, "y": 15}]} />

<GuideScreenshot src="/img/guide/android-tablet/en/protect-decrypt-light.png" alt="Decrypt a received file" steps={[{"text": "Choose Decrypt and select the received encrypted file.", "x": 42.5, "y": 28}, {"text": "Enter the password supplied by the sender in the Password field.", "x": 30.6, "y": 44}, {"text": "Choose Decrypt. The new output is saved in Documents.", "x": 46.7, "y": 94}]} />

<GuideScreenshot src="/img/guide/android-tablet/en/protect-rsa-decrypt-light.png" alt="Decrypt with the recipient’s card" steps={[{"text": "Select the encrypted file. The app identifies the RSA certificate format.", "x": 29.6, "y": 28}, {"text": "Connect the card containing the recipient’s matching private key. Choose Read my card, then authorize decryption with its PIN.", "x": 35.5, "y": 52}]} />

<GuideScreenshot src="/img/guide/android-tablet/en/protect-decrypt-complete-light.png" alt="Decrypted file saved" steps={[{"text": "Check the saved filename. This output is already in Documents.", "x": 29.6, "y": 29}, {"text": "Choose Save as… only if you also want a copy in another location.", "x": 46.4, "y": 84}, {"text": "Choose Close to return to the app. The saved file remains in Documents.", "x": 47.1, "y": 89}]} />

Open and check the saved output before relying on it. MoldSign-compatible encryption does not authenticate file contents: successful decryption alone does not prove integrity or the correct password.

Choose **Encrypt** or **Decrypt**. The result is saved automatically in the app’s private storage and appears in **Documents → Signed documents**. Choose **Close** when finished, or **Save as…** to export it with the Android file picker. The original is kept.

The **Signed documents** list also includes encrypted and decrypted files. Use the filename and operation label to identify the result. Encryption does not create a digital signature; encrypted files must be decrypted before you can open or verify their contents.

## Sign on a computer

Your tablet can be the card reader of a computer that runs eSemnBun on macOS, Windows or Linux. The computer sends only what a signature needs: the names of the documents, the website if one asked, and a cryptographic hash. Documents stay on the computer and the PIN stays on this tablet.

1. On the computer, open eSemnBun, then **Sign**, choose **Phone** and **Connect a phone…**. It shows a connection code.
2. On this tablet, open **Settings → Sign on a computer → Connect a computer**. The app says that the camera is used only to read the code, then Android asks for camera access. Point the camera at the code. No image is saved or sent. A code opened from the device's own Camera app arrives the same way.
3. In **Connect this phone to ‹computer›?** choose **Connect**. The first time, Android asks for **Nearby devices**, its name for Bluetooth access: eSemnBun uses it only to receive signing requests from the computers you connected. Connect only a computer you are using right now.
4. Type the six digits that the computer now shows.
5. **Card used** shows the card the computer will sign with: the card chosen for signing on this tablet. With NFC, choose **Read the card** and hold the card to the tablet if none is shown. With a USB reader, insert the card.
6. Keep eSemnBun open while you sign on the computer. Each batch opens the PIN sheet with the computer, the documents and the card holder. Cancel to refuse, or enter the PIN (a saved PIN is offered as usual), then hold the card to the tablet for each document, or leave it in the USB reader. The PIN is asked once per batch.

A computer can reach this tablet only while eSemnBun is open on its screen. Leaving the app ends the connection and forgets the PIN of the batch. A wrong PIN is never tried again automatically; the computer is told how many attempts remain. Connecting a computer is unavailable in Demo mode.

What was signed appears in the app's history as **Signed for ‹computer›**. To stop trusting a computer, open **Settings → Sign on a computer** and choose **Forget** next to it. Forgetting the last computer also deletes this tablet's connection key.

### Share a saved card with your computer

To show a saved portrait on your computer, select the matching card on this device. In the desktop app, choose **Phone** and request the card details. Check the computer name on this device. Choose **Share once** and unlock the saved copy only if you want that computer to receive the portrait and all saved details, including your IDNP and any saved address. The computer can save a copy. This request uses no signing PIN and signs nothing.

## Your card, photo and PIN

Signing and reading your photo are separate actions. You can sign without scanning the back. Reading the photo and personal details never needs the signing PIN.

Open **Settings → Cards and devices**. Successful signing registers the card even if you skip saving the PIN. To add a card without signing, tap **Add card** when the list is empty or **+** to add another. To complete an existing entry, choose it and open **Photo and details**.

<GuideScreenshot src="/img/guide/android-tablet/en/saved-cards.png" alt="Saved cards" caption="Saved cards" steps={[{"text": "Choose a card to see what is saved on this device.", "x": 18, "y": 16}]} />

### Read and save

Scan all three lines at the bottom of the back of the card. You can also select a photo or enter the three values shown on the front. Check the document number, birth date and **document expiry**. The signing certificate can expire on a different date.

**NFC.** Choose **Read via NFC** and hold the card still against the device. If asked to read the signing certificate, present the same card again. The certificate links this copy to the card you use for signing.

**Card reader.** Connect the reader, insert the same card and choose **Read from reader**. Leave it in place until you see the result.

Check the preview. Tap **Save card** to keep a protected copy on this device. **Close** leaves without saving. After saving, unlock the copy to view it without the physical card, copy a field or export the portrait to Files or Photos. An exported picture remains outside the app.

<GuideScreenshot src="/img/guide/android-tablet/en/identity.png" alt="Photo and document details" caption="Photo and document details" steps={[{"text": "Check the document expiry against the date printed on the card.", "x": 79, "y": 34}]} />

### Choose a card and manage the PIN

The first card with a signing certificate becomes the default. Select another registered card and choose **Set as default** to change it. **Sign** and **Browser** share the method and card selection. You still need the physical card when signing.

With a signing certificate registered, open **PIN** to save your existing signing PIN. This does not change the PIN on the card. The card checks it when you sign.

After an update, check the existing entries before adding a card again. If an older copy has no signing certificate, read the same card to link the two. A matching name alone cannot identify a card.

Deleting the saved PIN leaves the card and photo in place. Deleting the saved copy removes the photo and personal details. Removing the entire card also clears its saved PIN and associated data on this device. Signed documents and exported photos stay where you saved them.

### Saved USB token PINs

When protected storage is available, saving a native token PIN is optional and off until you choose it. The saved credential belongs to the exact token, certificate and PIN role: **User PIN** and **Signature PIN** stay separate even if their values happen to match. Choose the correct role and certificate before approving. A dedicated signature PIN signs one document per operation. Manage or remove saved token PINs on the **USB tokens** settings page, including when the token is disconnected. Removing a saved PIN leaves the token PIN unchanged.

The PIN is stored only after a successful signature. Reuse requires device authentication when available.

### Change the eID PIN

For an eligible eID in a reader connected to this device, open the selected card’s **Card options → Change PIN**. This action is also available from its settings or details. Token PIN changes are not available in eSemnBun.

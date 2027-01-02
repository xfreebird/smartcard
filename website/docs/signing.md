---
title: Sign and verify
sidebar_position: 2
---

# Sign and verify documents

You can sign without saving a PIN, taking a photo or reading personal details. To verify a signed PDF or XML, open **Verify** without connecting a card.

## Choose how to sign

On a compatible iPhone or Android device, choose **NFC** and hold the card near the antenna when prompted: [Sign with NFC](./nfc.md) has the steps, where to hold the card and what to do when a scan stops. On iPad, use a compatible USB reader. A [USB reader and adapter](/devices/) also work on phones.

On Mac, Windows or Linux, choose **Card reader or USB token** for a connected card or token or **Phone** to use a paired device. With Phone, check the computer name and approve on the phone. The signing PIN stays on the phone.

### USB tokens

An ePass2003 or a compatible SafeNet eToken (IDPrime) works like a card: choose **Card reader or USB token**, connect the token and check the name shown. See [supported devices](/devices/). Two tokens with the same name can work differently.

## Prepare the signing workspace

In **Sign**, add files from the device or share them from another app. Remove anything you did not intend to sign and check the format next to each filename. Check the selected holder and the signing certificate’s expiry. A card can still be in date when its signing certificate has expired.

## Choose a signature format

| Format | Result | What the recipient needs |
| --- | --- | --- |
| PAdES-T | Signed PDF with an embedded signature and timestamp | The output PDF |
| XAdES-BES | XML signature without a timestamp | XML plus original for detached signatures |
| XAdES-T | XML signature with a timestamp | XML plus original for detached signatures |
| XAdES-C | XML signature with certificate/revocation references | XML plus original for detached signatures |

PDFs default to PAdES-T. Other documents use XAdES. If the recipient requests XML for a PDF, choose XAdES and keep the original PDF alongside the detached signature.

A **detached** XML signature references a separate original document. Keep the original bytes unchanged and supply both files to the recipient. An **enveloping** XML signature carries the document content inside the XML where that option is offered. Confirm the recipient's requirements before choosing a format.

For a visible PDF stamp, choose an image and reason under **Stamp** in settings. Open the stamp editor for the document, choose the pages and move the stamp into free space. Turn off **Same place on every page** to position each stamp separately. Check portrait and landscape pages separately. The image keeps its proportions. The signature remains verifiable even when the visible stamp is off.

## Authorize one document or a batch

Tap **Continue** on mobile or **Sign** on your computer. Review the request, then enter the card PIN or unlock the saved entry on the device handling your card. The private signing key stays on the card.

Batch approval is scoped to the selected certificate and listed documents. The app can reuse the approved session PIN during that batch. It is not permission for later documents or a new batch. Keep the card and reader connected and avoid switching identities while signing.

Timestamped signatures contact public trust services. XAdES-C also obtains certificate-status references. A valid PIN cannot overcome an unavailable timestamp service or a malformed document.

You can save the PIN of a token on your device, as you do for a card. The app keeps it only after a successful signature. Saving or deleting it here does not change the PIN on the token. To change that one, connect the token and choose the PIN change from its **⋯** menu. Some SafeNet tokens have a separate signature PIN: it signs one document at a time and cannot be changed in eSemnBun.

ePass2003 and compatible SafeNet tokens also work for the MPass login and for signing on websites. You approve every request, even if the PIN is saved. For SafeNet, check that **MPass login with SafeNet** is on under **USB tokens** in the settings of the desktop apps.

## Find and share the signed files

Use the completed result's open, reveal, export, or share action. Output names typically include `-semnat`; the original file remains separate. Store and mobile installations may require an explicit export or system share step.

For a PDF signature, send the output PDF. For detached XAdES, send both XML and the unchanged original. Do not send only a screenshot of the completion message: the recipient needs the signed file itself.

## Handle a failed document

Review the error beside the failed file. Check which documents already have signed copies, correct the cause and start a new request only for the remaining files.

| Error | Practical recovery |
| --- | --- |
| Malformed PDF, such as missing Root/trailer | Open the source in a PDF application and export a valid copy, then add that new file. Retrying unchanged bytes does not fix PDF structure. |
| File inaccessible or cloud download incomplete | Download/open it locally and select it again with the system picker. |
| Timestamp/network failure | Check connectivity and service availability, then deliberately retry. |
| Card changed or removed | Reinsert the intended card, verify the holder, and start a new approval. |
| Incorrect PIN | Stop and check the card and PIN before another attempt. |
| PIN blocked | Contact the card provider for help unblocking your card. |

## Understand verification results

Open **Verify** and choose or drop in a signed PDF/XML file. Supply the original document when verifying detached XAdES. A file with no signatures is not a successfully verified signed document.

For each signature, review these checks.

- **Document integrity** shows whether the signed content still matches. An altered file may fail even if the signer certificate is genuine.
- **Signature** indicates whether the signature matches the signing certificate.
- **Certificate chain** indicates whether the app can trace the certificate to an authority it trusts. An untrusted chain and modified document are different problems.
- **Signing time and timestamp** show when the signer reported signing and whether a timestamp service provided independent time evidence.

Offline verification does not establish current online revocation status. The presence of an XAdES-C reference does not by itself establish that every later policy check passes. Review the result and the recipient's requirements before relying on it; an app validation result does not guarantee acceptance by every service.

## Saved cards and demo mode

Open **Cards and devices** in Settings and choose a saved card to view its signing certificate, save an existing PIN or add a photo. To read a photo, scan the three lines on the back, check the values against the front, then read the chip and save the result. This step uses the printed document expiry and needs no signing PIN.

In the app settings, turn on **Demo mode** and confirm to try fictional cards and sample documents. Simulated results are not valid signatures. Exit demo mode before signing with your own card. [Choose your device for step-by-step instructions](./platforms.md).

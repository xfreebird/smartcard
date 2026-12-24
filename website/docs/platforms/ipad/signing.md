---
title: "Sign documents — iPad"
sidebar_label: "Sign documents"
description: "Add files, choose the format and stamp, approve and save the output."
pagination_prev: "platforms/ipad/saved-cards"
pagination_next: "platforms/ipad/verification"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Sign documents — iPad

[Platform overview](../ipad.md) · [Installation and reader setup](./setup.md)

Add files, choose the format and stamp, approve and save the output.

## Add documents and choose a signature format

### Choose how to sign

With USB, keep the reader connected and the card inserted until the signature and timestamp are complete.

Open Sign and choose files from Files or a cloud provider. Download cloud-only documents first if access fails. You can also send files from another app through its share sheet to the eSemnBun extension. Expand the file list, inspect each name, remove unintended files from its options, and choose the requested format. PDFs use PAdES-T; other files use XAdES. Detached XML must travel with its unchanged original. XAdES-BES has no timestamp, T adds one, and C adds certificate/status references. Enveloping XML includes its source content. Timestamped signing requires the public trust services.

<GuideScreenshot src="/img/guide/ipad/en/sign.png" alt="Confirm the selected holder before signing." steps={[{"text": "Confirm the selected holder before signing.", "x": 20, "y": 16}, {"text": "Open the menu to add more documents.", "x": 85, "y": 30}, {"text": "Expand the file list and open a document’s options to choose its format or add a stamp.", "x": 93, "y": 16}, {"text": "Review the list, then tap Continue.", "x": 85, "y": 95}]} />

## Place a visible stamp in a PDF

Open a queued PDF’s options and choose Add/Edit stamp. A visible stamp is optional artwork; the cryptographic signature remains the actual signing proof. Position the stamp away from existing text.

Stamp text follows the selected app language (Romanian, English or Russian).

In **Settings → Stamp**, choose the reason for PDFs you sign in the app and whether to show the “Signed with eSemnBun” line. Use the coat of arms of Moldova, choose **No picture** or select a custom SVG, PNG or JPEG from Files. You can also pick an image from Photos.

<GuideScreenshot src="/img/guide/ipad/en/stamp.png" alt="Drag the stamp to move it; drag its corner handles to resize it." steps={[{"text": "Drag the stamp to move it. Drag a corner to resize it.", "x": 42, "y": 55}, {"text": "Choose one page, all pages or Chosen to specify a range.", "x": 25, "y": 70}, {"text": "Optionally apply the placement to all queued PDFs, then choose Apply.", "x": 79, "y": 26}]} />

### Different page sizes

Choose one page, all pages or a page range. On a PDF with both portrait and landscape pages, check each selected page in the preview. Drag the stamp away from text and resize it from a corner. The artwork keeps its proportions. [Choose a custom image](../ipad/preferences.md) in settings. A visible stamp alone cannot prove who signed.

To move the stamp on just one of several pages, turn off **Same place on every page**. Open that page and adjust its stamp. Leave the switch on to move all the stamps together.

## Review the request and authorize signing

For website requests, inspect the requesting origin and the whole document list before allowing the operation. Cancel unexpected requests. For a local batch, review the queued documents and PIN sheet. Each new batch needs approval; a batch session covers only the listed documents and selected card.

<GuideScreenshot src="/img/guide/ipad/en/consent.png" alt="Check the requesting website and intended operation." steps={[{"text": "Check the requesting website and intended operation.", "x": 20, "y": 50}, {"text": "Review all documents; allow only a request you initiated.", "x": 79, "y": 74}]} />
<GuideScreenshot src="/img/guide/ipad/en/pin.png" alt="Check the holder and selected filenames." steps={[{"text": "Check the holder and selected filenames.", "x": 50, "y": 21}, {"text": "Enter the correct QSCD signing PIN in the protected field.", "x": 30, "y": 28}, {"text": "Use Remember PIN only on a trusted personal device; later access requires the offered device authentication.", "x": 73, "y": 32.5}, {"text": "Choose Sign to authorize, or Cancel to stop.", "x": 94, "y": 70}]} />

## Wait for completion and save the signed output

Keep the reader and card connected while signing and obtaining the timestamp.

In **Sign**, find the completed files under **Signed documents**. Tap **Share** beside a file to save it in Files or send it to another app. You can also share it later from **Documents**. Include the original file with a detached XML signature.

<GuideScreenshot src="/img/guide/ipad/en/progress.png" alt="Wait for the current signing stage to finish without removing the card." steps={[{"text": "Wait for the current signing stage to finish without removing the card.", "x": 9, "y": 26.5}]} />
<GuideScreenshot src="/img/guide/ipad/en/success.png" alt="Select the completed file to open it. Use Share beside its name to send a copy." steps={[{"text": "Select the completed file to open it. Use Share beside its name to send a copy.", "x": 31, "y": 20}]} />

## Recover from a failed document

Read the error on the affected item. Keep outputs that already completed and correct the input or connection before starting another deliberate batch. There is no automatic PIN retry. If the PIN is incorrect, stop and confirm the PIN and selected card; after three incorrect attempts the card can be blocked. The app cannot unblock it. Reconnecting cannot repair an invalid PDF.

<GuideScreenshot src="/img/guide/ipad/en/file-error.png" alt="Read the error on the failed item before making another attempt." steps={[{"text": "Read the error on the failed item before making another attempt.", "x": 47, "y": 19}]} />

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

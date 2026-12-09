---
title: "Sign documents — Android tablet"
sidebar_label: "Sign documents"
description: "Add files, choose the format and stamp, approve and save the output."
pagination_prev: "platforms/android-tablet/setup"
pagination_next: "platforms/android-tablet/verification"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Sign documents — Android tablet

[Platform overview](../android-tablet.md) · [Get started](./setup.md)

Add files, choose the format and stamp, approve and save the output.

## Add files and prepare a batch

### Choose how to sign

Choose **With your phone · NFC** in **Sign** and add your document. Tap **Continue**, review the request and confirm your signing PIN. Hold the card near the device’s NFC antenna until the app reports completion. Android devices need NFC enabled.

For USB, connect the reader with the appropriate [adapter](/devices), select **With a card reader** in **Sign**, and insert the card. When several cards are connected, select the intended holder before continuing. With USB, keep the reader connected and the card inserted until the signature and timestamp are complete.

For USB, keep the reader connected until every result appears. The original input remains separate from the signed output. You can also share documents from Files or another app to eSemnBun.

<GuideScreenshot src="/img/guide/android-tablet/en/sign.png" alt="Add files and prepare a batch" steps={[{"text": "Swipe to the intended card and check the Used for signing indicator.", "x": 17.3, "y": 18.4}, {"text": "Tap Add documents and select one or several files in the system picker. Download cloud files first if they are unavailable.", "x": 47.4, "y": 46.5}, {"text": "Review the expanded document rows. Open each file menu to change its format, stamp, or remove it."}, {"text": "Tap Sign when the card and the full document list are correct.", "x": 66, "y": 53.5}]} />

## Choose PDF or XML signatures

PDF signature (PAdES-T) embeds the signature in a PDF. XAdES creates XML: keep the original beside a detached signature. Timestamped and validation-data formats need the relevant trust services. A visible stamp is optional and does not replace the digital signature.

<GuideScreenshot src="/img/guide/android-tablet/en/format.png" alt="Choose PDF or XML signatures" steps={[{"text": "Open the file’s three-dot menu. Choose the signature format for that file; remove a mistaken input from the same menu.", "x": 84.9, "y": 30.4}, {"text": "For PDFs, enable the visible-stamp option if you want to place a stamp before approval. XML signing here produces a detached signature; retain the original."}]} />

## Place an optional visible stamp

The placement editor opens before the PIN request when a stamp is enabled. Review page content to avoid covering important text.

The stamp labels follow the app language chosen in General settings.

<GuideScreenshot src="/img/guide/android-tablet/en/stamp.png" alt="Place an optional visible stamp" steps={[{"text": "Drag the stamp on the page; use its resize handles to fit the available space.", "x": 38, "y": 58}, {"text": "Use the page arrows, then choose One page, All pages, or Off.", "x": 46.1, "y": 83.2}, {"text": "Choose whether the placement applies to all queued PDFs, then tap Apply. Cancel returns without approving a signature.", "x": 93.9, "y": 93.5}]} />

## Review and authorize

Check the holder, document names, format, and requesting website when one is shown. You can reuse a saved PIN for the selected card when device authentication is available. Never send your PIN in a support request.

<GuideScreenshot src="/img/guide/android-tablet/en/pin.png" alt="Review and authorize" steps={[{"text": "Enter the selected card’s signing PIN in the protected field. The approval covers only the listed request.", "x": 31.8, "y": 54.8}, {"text": "Tap Sign. Keep the app and reader available while the batch completes. Cancel if the request is unexpected.", "x": 60.9, "y": 62.5}]} />

## Follow signing progress

The progress card names the active stage: connecting, authentication, certificate read, PIN verification, signing, timestamping, revocation information, or writing the output. A stage can take time while an external service responds.

<GuideScreenshot src="/img/guide/android-tablet/en/sign-progress.png" alt="Follow signing progress" steps={[{"text": "After approval, watch the active stage and keep the reader connected. Wait for a completed result before opening or sharing the output.", "x": 8.0, "y": 45.5}, {"text": "If the operation reports an error, follow that message. Do not enter the PIN repeatedly or start another batch while the current request is active."}]} />

## Recover from a failed item

An error belongs to the affected file. Review the remaining rows and completed outputs; a failure is not evidence that every document failed. This illustration shows a timestamp-service error on one item in a mixed batch.

<GuideScreenshot src="/img/guide/android-tablet/en/sign-failure.png" alt="Recover from a failed item" steps={[{"text": "Read the message under the failed file. For a timestamp/network error, restore connectivity or wait for the service to recover. For an unreadable input, replace it with a valid source file.", "x": 45.2, "y": 27.6}, {"text": "Keep successful outputs, correct the cause, and deliberately start a new signing attempt only for the files that still need it. There is no automatic PIN retry; after a wrong-PIN warning, stop and confirm the card and PIN before any further attempt."}]} />

## Open, save, or share the result

On Android 10 and later, ordinary signed output is saved under Downloads/eSemnBun. Keep both the XML and original document for detached XAdES. If one file fails, read its error and check completed files before starting another batch.

<GuideScreenshot src="/img/guide/android-tablet/en/results.png" alt="Open, save, or share the result" steps={[{"text": "Tap a finished filename to open the document.", "x": 37.0, "y": 23.3}, {"text": "Use the Share icon beside the filename to send a copy.", "x": 65.5, "y": 23.3}, {"text": "View in Documents opens the saved library.", "x": 48.4, "y": 42.9}]} />

## Sign on a computer

Your tablet can be the card reader of a computer that runs eSemnBun on macOS, Windows or Linux. The computer sends only what a signature needs: the names of the documents, the website if one asked, and a cryptographic hash. Documents stay on the computer and the PIN stays on this tablet. This journey is not illustrated yet. It applies to versions that show **Sign on a computer** in Settings.

1. On the computer, open eSemnBun, then **Sign**, choose **Phone** and **Connect a phone…**. It shows a connection code.
2. On this tablet, open **Settings → Sign on a computer → Connect a computer**. The app says that the camera is used only to read the code, then Android asks for camera access. Point the camera at the code. No image is saved or sent. A code opened from the device's own Camera app arrives the same way.
3. In **Connect this phone to ‹computer›?** choose **Connect**. The first time, Android asks for **Nearby devices**, its name for Bluetooth access: eSemnBun uses it only to receive signing requests from the computers you connected. Connect only a computer you are using right now.
4. Type the six digits that the computer now shows.
5. **Card used** shows the card the computer will sign with: the card chosen for signing on this tablet. With NFC, choose **Read the card** and hold the card to the tablet if none is shown. With a USB reader, insert the card.
6. Keep eSemnBun open while you sign on the computer. Each batch opens the PIN sheet with the computer, the documents and the card holder. Cancel to refuse, or enter the PIN (a saved PIN is offered as usual), then hold the card to the tablet for each document, or leave it in the USB reader. The PIN is asked once per batch.

A computer can reach this tablet only while eSemnBun is open on its screen. Leaving the app ends the connection and forgets the PIN of the batch. A wrong PIN is never tried again automatically; the computer is told how many attempts remain. Connecting a computer is unavailable in Demo mode.

What was signed appears in the app's history as **Signed for ‹computer›**. To stop trusting a computer, open **Settings → Sign on a computer** and choose **Forget** next to it. Forgetting the last computer also deletes this tablet's connection key.

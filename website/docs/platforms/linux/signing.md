---
title: "Sign documents — Linux"
sidebar_label: "Sign documents"
description: "Add files, choose the format and stamp, approve and save the output."
pagination_prev: "platforms/linux/saved-cards"
pagination_next: "platforms/linux/verification"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Sign documents — Linux

[Platform overview](../linux.md) · [Installation and reader setup](./setup.md)

Add files, choose the format and stamp, approve and save the output.

## Add documents and prepare a batch

Choose or drop all the intended files into Sign. You can select multiple documents. Review every filename and remove unintended inputs before authorization. Drag/drop behavior depends on your file manager; choosing files remains available.

<GuideScreenshot src="/img/guide/linux/en/sign.png" alt="Add documents and prepare a batch" steps={[{"text": "Open Sign.", "x": 41, "y": 4}, {"text": "Choose files or drop them into the dashed area.", "x": 50, "y": 68}, {"text": "Use the row menu to remove an unintended file.", "x": 73, "y": 44}, {"text": "Choose Sign only when the complete queue is correct.", "x": 91, "y": 96}]} />

## Choose the signature format

PDF signature is PAdES-T and stays inside the PDF. XML signature is XAdES-BES; XML with timestamp is XAdES-T; XML with validation data is XAdES-C. Timestamped/status-data formats need the corresponding network services. Detached XML must remain with its unchanged original.

<GuideScreenshot src="/img/guide/linux/en/format.png" alt="Choose the signature format" steps={[{"text": "Open the three-dot file menu.", "x": 70, "y": 44}, {"text": "Select the format requested by your recipient.", "x": 70, "y": 60}, {"text": "Remove an unintended file from the same menu.", "x": 73, "y": 76}]} />

## Place an optional visible PDF stamp

Open the file menu and choose Add stamp. A visible stamp is optional and is not the cryptographic signature. Position it without covering important content. This sample PDF contains an explicit unsigned-example label.

<GuideScreenshot src="/img/guide/linux/en/stamp.png" alt="Place an optional visible PDF stamp" steps={[{"text": "Enable the stamp and choose its page mode.", "x": 79, "y": 19}, {"text": "Drag/resize the placement in the PDF preview.", "x": 22, "y": 44}, {"text": "Apply the placement, or cancel to leave the queue unchanged.", "x": 80, "y": 85}]} />

### Different page sizes

Choose one page, all pages or a page range. On a PDF with both portrait and landscape pages, check each selected page in the preview. Drag the stamp away from text and resize it from a corner. The artwork keeps its proportions. [Choose a custom image](../linux/preferences.md) in settings. A visible stamp alone cannot prove who signed.

To move the stamp on just one of several pages, turn off **Same place on every page**. Open that page and adjust its stamp. Leave the switch on to move all the stamps together.

## Review and authorize the batch

Use the signing PIN for the selected card, not your Linux login password. Confirm the holder and whole file list before signing. A new batch requires another approval. Stop after an incorrect-PIN result and confirm the PIN; repeated guesses may block the card. The sample dialog disables saved-PIN access because it never uses a real keyring.

<GuideScreenshot src="/img/guide/linux/en/pin.png" alt="Review and authorize the batch" steps={[{"text": "Check the holder and listed filenames.", "x": 50, "y": 38}, {"text": "Enter the card PIN in the protected input.", "x": 50, "y": 53}, {"text": "Choose Sign; cancel if the request is unexpected.", "x": 59, "y": 64}]} />

## Wait for signing and timestamping

Leave the reader connected until the result appears. Timestamp retrieval needs network access. A timestamp/network error differs from an incorrect PIN; read the specific error before another deliberate request.

<GuideScreenshot src="/img/guide/linux/en/progress.png" alt="Wait for signing and timestamping" steps={[{"text": "Wait for all current signing steps and the final result.", "x": 50, "y": 75}]} />

## Locate the completed output

The app creates a separate output rather than replacing the input. Use the completed row to open/reveal the result. Retain the unchanged original with detached XML.

<GuideScreenshot src="/img/guide/linux/en/success.png" alt="Locate the completed output" steps={[{"text": "Open the file directly from its row.", "x": 72, "y": 40}, {"text": "Use the folder button to show the saved file in its folder.", "x": 80, "y": 40}]} />

## Recover from a failed item

A batch may contain completed and failed items. Keep completed outputs, read the failed item’s message and correct the cause before starting a new deliberate request. There is no automatic PIN retry or repair of malformed input.

<GuideScreenshot src="/img/guide/linux/en/failure.png" alt="Recover from a failed item" steps={[{"text": "Read the affected file’s error before deciding on another request.", "x": 36, "y": 48}]} />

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

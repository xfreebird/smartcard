---
title: "Sign documents — Mac"
sidebar_label: "Sign documents"
description: "Add files, choose the format and stamp, approve and save the output."
pagination_prev: "platforms/macos/saved-cards"
pagination_next: "platforms/macos/verification"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Sign documents — Mac

[Platform overview](../macos.md) · [Installation and reader setup](./setup.md)

Add files, choose the format and stamp, approve and save the output.

## Add documents and choose their format

A PDF normally uses PAdES-T: the signature stays inside the PDF. Other files normally use detached XAdES-T: the XML and unchanged original belong together. Use the format control on a queued file when a recipient requires a different supported format. The row menu removes an unintended file.

<GuideScreenshot src="/img/guide/macos/en/sign.png" alt="Add documents and choose their format" steps={[{"x": 5, "y": 12, "text": "Open Sign."}, {"x": 67, "y": 61, "text": "Choose files, or drop files into the dashed area. Add the whole batch before signing."}, {"x": 40, "y": 51, "text": "Check each filename and its format. The PDF stamp control sits beside its format."}, {"x": 92, "y": 96, "text": "Check the selected card, then choose the floating Sign button at the bottom-right, or press ⌘Return. The button shows the batch size and stays visible while you scroll."}]} />

## Place a visible stamp on a PDF

Open Stamp off/Edit stamp on a queued PDF. A visible stamp is optional and does not replace the cryptographic signature. On a multipage PDF choose the page in the preview before applying.

Stamp text follows the selected app language (Romanian, English or Russian).

Open the **Stamp** tab in **Settings** to choose the reason for PDFs you sign in the app and whether to show the “Signed with eSemnBun” line. Use the coat of arms of Moldova, choose **No picture** or select a custom SVG, PNG or JPEG with the file picker.

<GuideScreenshot src="/img/guide/macos/en/stamp.png" alt="Place a visible stamp on a PDF" steps={[{"x": 95, "y": 11, "text": "Enable Visible stamp."}, {"x": 12, "y": 52, "text": "Drag the stamp to position it; drag a corner to resize it."}, {"x": 94, "y": 31, "text": "Choose the selected page or all pages; optionally apply the setting to all queued PDFs."}, {"x": 92, "y": 95, "text": "Choose Apply to return to the signing queue."}]} />

### Different page sizes

Choose one page, all pages or a page range. On a PDF with both portrait and landscape pages, check each selected page in the preview. Drag the stamp away from text and resize it from a corner. The artwork keeps its proportions. [Choose a custom image](../macos/preferences.md) in settings. A visible stamp alone cannot prove who signed.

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

## Sign with the card on your phone

A paired phone uses your card and returns the signature over Bluetooth. Your documents stay on the Mac. You enter the signing PIN only on the phone.

Turn on Bluetooth on both devices. Your iPhone or Android phone needs eSemnBun and either NFC or a compatible reader.

1. Choose **Phone** in the **Sign** toolbar or under **Settings → General → Signing**. You can also choose it inside **Cards and readers**. If you have no paired phone, **Cards and readers** opens automatically from General. Click **Connect a phone…** and allow Bluetooth access if asked.
2. The computer shows a connection code. On an iPhone, open the Camera, point it at the code and open the eSemnBun link. On Android, open eSemnBun, then **Settings → Sign on a computer → Connect a computer**, and scan the code there. The code is valid for five minutes and works once.
3. Confirm on the phone, then type on the phone the six digits that the computer now shows. Connect only a phone you are holding.
4. Keep eSemnBun open on the phone while you sign. The status line under the card changes from **Open eSemnBun on ‹phone›** to **‹phone› is connected**. The card shown is the one chosen on the phone.
5. Add documents and sign as usual. Follow the status line: **Confirm on your phone**, **Hold the card to the phone**, then **Signing…**. For several documents the phone asks for the PIN once and for the card once per document.

The phone answers only while eSemnBun is open on its screen. If it is locked or another app is in front, the connection ends and the computer says so; open the app on the phone and try again. A wrong PIN is never tried again automatically.

While **Phone** is chosen, websites that sign through eSemnBun are offered the card on the phone, and only that card: in **Browser** and in another browser on this computer. The request appears on the phone with the website next to the computer's name. Approve it and type the PIN there; nothing is asked on the computer. For several documents from one site the phone asks once, then for the card once per document. A local automation request (MCP) follows the same choice: review and approve the PDF on the computer, then confirm on the phone and type the PIN there. File decryption still needs a card reader on this computer.

To remove a phone, open **Phone options** and choose **Forget ‹phone›**. On the phone, open **Settings → Sign on a computer** and choose **Forget** next to this computer. Forgetting the last phone also deletes this computer’s connection key.

<GuideScreenshot src="/img/guide/macos/en/phone.png" alt="Phone connection" caption="Phone connection" steps={[{"text": "Select Connect a phone to pair a phone.", "x": 59, "y": 71}]} />

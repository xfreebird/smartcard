---
title: Sign with NFC
sidebar_position: 3
description: "Sign with your phone and your identity card, without a card reader: what you need, the steps, where to hold the card and what to do when a scan stops."
---

# Sign with NFC

With NFC you sign with your phone and your identity card. There is no card reader and no cable: you enter the PIN, then hold the card to the phone.

## What you need

- A Moldovan electronic identity card. It has a chip that answers over NFC.
- An iPhone with iOS 17 or later, or an Android phone with NFC and Android 8 or later.
- The signing PIN of the card.
- An internet connection, for the time stamp.

An iPad has no NFC reader for cards: use a [USB reader](/devices/). A USB token (ePass2003, SafeNet) has no NFC: connect it to the phone. A phone without NFC starts with **Card reader or USB token**.

## Sign a document

1. Open **Sign** and add the document. You can add several.
2. Check that the method is **NFC**. Tap **Change** to choose another card or the card reader.
3. Tap **Continue** and check the list one last time.
4. Enter the PIN of the card. If you saved it, unlock it with Face ID, your fingerprint or the device passcode.
5. Hold the card to the phone and keep it still until the NFC window closes.
6. The signed copy is in **Documents**. Its name ends in **-semnat**.

The PIN comes first and the card second, so you hold the card only once. The step-by-step pages with pictures are [Sign a document on iPhone](./platforms/ios/signing.md) and [Sign a document on Android](./platforms/android/signing.md).

## Where to hold the card

| Phone | Place |
| --- | --- |
| iPhone | Against the top of the iPhone. |
| Android | Against the back, near the NFC antenna. On many phones it is in the middle or close to the camera. |

Hold the card flat against the phone. If nothing happens, move it slowly until the phone reacts, then keep it still. A thick or metal case can stop the scan: take it off. Hold one card only, with no other contactless card behind it.

## Several documents

One scan signs all the documents you chose. The phone shows the count, for example **Signed 1 of 3. Keep holding the card for the next document.** Do not lift the card between documents. Each document gets its own signature and its own time stamp, so a long list needs the card for longer.

## The card you sign with

The app shows which card it expects. For a card it already knows, it uses that card's name and saved PIN. Choose **Use another card** (iPhone) or **Another card** (Android) to sign with a card the app has not seen, and type its PIN.

Before the PIN goes to the card, the app reads the card's certificate and compares it with the card you chose. If you hold another card, you see **A different card was scanned. Your PIN was not sent.**

A saved PIN belongs to the card, not to the way it is read: the same saved PIN works with NFC and with a card reader, and deleting it removes it for both.

## If the scan stops

The app never repeats a PIN by itself. Three wrong attempts in a row block the card.

| What you see | What to do |
| --- | --- |
| The NFC connection was lost | Look in **Documents** first: a signed copy may already be there. Then tap **Sign** again and keep the card in place until the window closes. |
| No card was found | Tap **Sign** again and move the card slowly near the antenna. Take off the case. |
| Turn on NFC in your phone settings | On Android, turn NFC on in the system settings, then try again. |
| A different card was scanned | Hold the card you chose, or choose the other card first. The PIN was not sent. |
| This card does not support the NFC connection needed for signing | Use the card in a [USB reader](/devices/). |
| An NFC scan is already in progress | Wait for it to finish. |

If a scan stops just as the card checks the PIN, the phone cannot know whether the card counted that attempt. Enter the PIN again only when you are sure of it.

## Websites

In **Browser**, websites such as MSign and MPass can use the card over NFC. Choose **NFC** as the method there. **Read NFC card** lets the site see whose card it is and asks for no PIN. When the site asks you to sign in or to sign, you confirm the request, enter the PIN and hold the card. On Android, with a browser outside eSemnBun, open the eSemnBun notification to do the same. More in [Government services](./browser.md).

## Sign on a computer with the phone

A paired phone can be the card of your computer. On the computer choose **Phone**. On the phone choose **Card over NFC**, approve the request with the PIN and hold the card. The PIN is entered on the phone and never reaches the computer. See Sign on a computer with this device for [iPhone](./platforms/ios/computer.md) or [Android](./platforms/android/computer.md).

## Photo and details

A saved card can show its photo and details. Open the card, scan the three lines on its back, then choose **Read via NFC** and hold the card until the photo appears. This uses no signing PIN and signs nothing. See Keep your cards in the app for [iPhone](./platforms/ios/saved-cards.md) or [Android](./platforms/android/saved-cards.md).

## What NFC does not do

- **Change the card PIN.** That needs the card in a USB reader.
- **Fall back to a reader.** With NFC chosen, the app waits for the card at the phone. Choose **Card reader or USB token** to use a reader.
- **Work at a distance.** The card must touch the phone for the whole scan.

## Privacy

The signing key never leaves the card. The PIN goes to the card through an encrypted connection with the card and is not kept, unless you choose to save it in the phone's protected storage. The document stays on the phone: the request for a time stamp carries a digest, not the document.

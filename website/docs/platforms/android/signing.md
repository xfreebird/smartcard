---
title: "Sign a document — Android phone"
sidebar_label: "Sign a document"
sidebar_position: 2
description: "Sign a PDF or another file with your card or token, step by step."
pagination_prev: "platforms/android/setup"
pagination_next: "platforms/android/usb-tokens"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';
import GuideAnimation from '@site/src/components/GuideAnimation';

# Sign a document

Sign a PDF or another file with your card or token, step by step.

<div className="guide-needs">

**You need**

- Your card or token, [connected](./setup.md)
- Your signing PIN
- An internet connection, for the time stamp

</div>

<GuideAnimation src="/img/guide/android-phone/en/sign.gif" alt="Sign a PDF or another file with your card or token, step by step." />

You get a new, signed copy. The original stays as it was.

## Add the document

<GuideScreenshot src="/img/guide/android-phone/en/sign-empty.png" alt="Add the document" steps={[{"x": 5, "y": 83.5, "w": 89, "h": 7.0, "text": "Choose the document. You can pick several and sign them together."}]} />

<GuideScreenshot src="/img/guide/android-phone/en/sign.png" alt="Add the document" steps={[{"x": 16.12, "y": 30.93, "w": 19.7, "h": 1.8, "text": "Check the name of each document."}, {"x": 12.5, "y": 51, "w": 74.0, "h": 21.3, "text": "Check that this is the card you want to sign with."}, {"x": 5, "y": 83.5, "w": 89, "h": 7.0, "text": "Choose **Continue**."}]} />

You can also open a file in another app and share it to eSemnBun.

## Enter the PIN

<GuideScreenshot src="/img/guide/android-phone/en/pin.png" alt="Enter the PIN" steps={[{"x": 10.3, "y": 30.85, "w": 25.53, "h": 1.84, "text": "Check the document one last time."}, {"x": 8, "y": 51.5, "w": 83, "h": 7.5, "text": "Enter your signing PIN. It is not the password of your device."}, {"x": 4.13, "y": 95.8, "w": 10.77, "h": 3.45, "text": "Choose **Sign**."}]} />

With **NFC**, hold the card flat against the phone when asked and keep it still until the scan ends. One scan signs all the documents.
> **Stop after a wrong PIN.** Three wrong attempts in a row block the card. The app never tries again on its own.

## Get your signed document

<GuideScreenshot src="/img/guide/android-phone/en/success.png" alt="Get your signed document" steps={[{"x": 16.45, "y": 24.27, "w": 38.06, "h": 1.74, "text": "This is the signed copy. Its name ends in **-semnat**."}, {"x": 83, "y": 22, "w": 9, "h": 5.5, "text": "Open, save or send it from here. You also find it later in Documents."}]} />

## Which files can I sign?
| You add | You get | What to send |
| --- | --- | --- |
| A PDF | A PDF with the signature inside | Only the signed PDF |
| Any other file | A separate signature file (.xml) | The .xml **and** the original file |

Keep the suggested format unless the recipient asks for another one. To add a visible mark on the page, see [Add a stamp](./stamp.md).

## Someone else signed it first?
eSemnBun shows who already signed a PDF before you add your signature. Your signature is added next to theirs, and theirs stay valid.

<GuideScreenshot src="/img/guide/android-phone/en/sign-signers.png" alt="Someone else signed it first?" steps={[{"x": 8, "y": 37.3, "w": 84, "h": 14.0, "text": "The people who signed before you. Open a name to see the details."}]} />

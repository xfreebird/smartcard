---
title: "Sign a document — iPhone"
sidebar_label: "Sign a document"
sidebar_position: 2
description: "Sign a PDF or another file with your card or token, step by step."
pagination_prev: "platforms/ios/setup"
pagination_next: "platforms/ios/usb-tokens"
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

<GuideAnimation src="/img/guide/iphone/en/sign.gif" alt="Sign a PDF or another file with your card or token, step by step." />

You get a new, signed copy. The original stays as it was.

## Add the document

<GuideScreenshot src="/img/guide/iphone/en/sign-empty.png" alt="Add the document" steps={[{"x": 6, "y": 82, "w": 88, "h": 7, "text": "Choose the document. You can pick several and sign them together."}]} />

<GuideScreenshot src="/img/guide/iphone/en/sign.png" alt="Add the document" steps={[{"x": 15.38, "y": 32.65, "w": 22.6, "h": 2.22, "text": "Check the name of each document."}, {"x": 6, "y": 52.5, "w": 88, "h": 6.5, "text": "Check that this is the card you want to sign with."}, {"x": 6, "y": 82, "w": 88, "h": 7, "text": "Choose **Continue**."}]} />

You can also open a file in another app and share it to eSemnBun.

## Enter the PIN

<GuideScreenshot src="/img/guide/iphone/en/pin.png" alt="Enter the PIN" steps={[{"x": 14.18, "y": 17.52, "w": 24.03, "h": 1.9, "text": "Check the document one last time."}, {"x": 4.5, "y": 30, "w": 91.0, "h": 6.5, "text": "Enter your signing PIN. It is not the password of your device."}, {"x": 78.28, "y": 59.46, "w": 14.04, "h": 3.93, "text": "Choose **Sign**."}]} />

With **NFC**, hold the card flat against the phone when asked and keep it still until the scan ends. One scan signs all the documents.
> **Stop after a wrong PIN.** Three wrong attempts in a row block the card. The app never tries again on its own.

## Get your signed document

<GuideScreenshot src="/img/guide/iphone/en/success.png" alt="Get your signed document" steps={[{"x": 20.5, "y": 21.66, "w": 37.85, "h": 2.18, "text": "This is the signed copy. Its name ends in **-semnat**."}, {"x": 75, "y": 20.5, "w": 11.5, "h": 6.0, "text": "Open, save or send it from here. You also find it later in Documents."}]} />

## Which files can I sign?
| You add | You get | What to send |
| --- | --- | --- |
| A PDF | A PDF with the signature inside | Only the signed PDF |
| Any other file | A separate signature file (.xml) | The .xml **and** the original file |

Keep the suggested format unless the recipient asks for another one. To add a visible mark on the page, see [Add a stamp](./stamp.md).

## Someone else signed it first?
eSemnBun shows who already signed a PDF before you add your signature. Your signature is added next to theirs, and theirs stay valid.

<GuideScreenshot src="/img/guide/iphone/en/sign-signers.png" alt="Someone else signed it first?" steps={[{"x": 7, "y": 41, "w": 86, "h": 12.8, "text": "The people who signed before you. Open a name to see the details."}]} />

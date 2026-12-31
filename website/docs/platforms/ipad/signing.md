---
title: "Sign a document — iPad"
sidebar_label: "Sign a document"
sidebar_position: 2
description: "Sign a PDF or another file with your card or token, step by step."
pagination_prev: "platforms/ipad/setup"
pagination_next: "platforms/ipad/usb-tokens"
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

<GuideAnimation src="/img/guide/ipad/en/sign.gif" alt="Sign a PDF or another file with your card or token, step by step." />

You get a new, signed copy. The original stays as it was.

## Add the document

<GuideScreenshot src="/img/guide/ipad/en/sign-empty.png" alt="Add the document" steps={[{"x": 16.5, "y": 87, "w": 67.0, "h": 5.5, "text": "Choose the document. You can pick several and sign them together."}]} />

<GuideScreenshot src="/img/guide/ipad/en/sign.png" alt="Add the document" steps={[{"x": 22.15, "y": 18.14, "w": 11.62, "h": 1.51, "text": "Check the name of each document."}, {"x": 17, "y": 31.5, "w": 66, "h": 5.5, "text": "Check that this is the card you want to sign with."}, {"x": 16.5, "y": 87, "w": 67.0, "h": 5.5, "text": "Choose **Continue**."}]} />

You can also open a file in another app and share it to eSemnBun.

## Enter the PIN

<GuideScreenshot src="/img/guide/ipad/en/pin.png" alt="Enter the PIN" steps={[{"x": 28.06, "y": 16.12, "w": 11.61, "h": 1.48, "text": "Check the document one last time."}, {"x": 27.5, "y": 25, "w": 45.0, "h": 5, "text": "Enter your signing PIN. It is not the password of your device."}, {"x": 69.94, "y": 58.59, "w": 8.64, "h": 3.6, "text": "Choose **Sign**."}]} />

> **Stop after a wrong PIN.** Three wrong attempts in a row block the card. The app never tries again on its own.

## Get your signed document

<GuideScreenshot src="/img/guide/ipad/en/success.png" alt="Get your signed document" steps={[{"x": 23.39, "y": 13.21, "w": 18.41, "h": 1.64, "text": "This is the signed copy. Its name ends in **-semnat**."}, {"x": 74.5, "y": 12.5, "w": 6.0, "h": 4.0, "text": "Open, save or send it from here. You also find it later in Documents."}]} />

## Which files can I sign?
| You add | You get | What to send |
| --- | --- | --- |
| A PDF | A PDF with the signature inside | Only the signed PDF |
| Any other file | A separate signature file (.xml) | The .xml **and** the original file |

Keep the suggested format unless the recipient asks for another one. To add a visible mark on the page, see [Add a stamp](./stamp.md).

## Someone else signed it first?
eSemnBun shows who already signed a PDF before you add your signature. Your signature is added next to theirs, and theirs stay valid.

<GuideScreenshot src="/img/guide/ipad/en/sign-signers.png" alt="Someone else signed it first?" steps={[{"x": 21.5, "y": 25.5, "w": 52.0, "h": 7.5, "text": "The people who signed before you. Open a name to see the details."}]} />

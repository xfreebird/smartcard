---
title: "Sign a document — Linux"
sidebar_label: "Sign a document"
sidebar_position: 2
description: "Sign a PDF or another file with your card or token, step by step."
pagination_prev: "platforms/linux/setup"
pagination_next: "platforms/linux/usb-tokens"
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

<GuideAnimation src="/img/guide/linux/en/sign.gif" alt="Sign a PDF or another file with your card or token, step by step." />

You get a new, signed copy. The original stays as it was.

## Add the document

<GuideScreenshot src="/img/guide/linux/en/sign.png" alt="Add the document" steps={[{"x": 36.3, "y": 6.8, "w": 27.3, "h": 25.5, "text": "Check that this is the card you want to sign with."}, {"x": 45.77, "y": 67.65, "w": 8.46, "h": 2.06, "text": "Choose files. You can add several and sign them together."}, {"x": 24.99, "y": 48.73, "w": 7.14, "h": 2.33, "text": "Check the name of each document."}, {"x": 87.5, "y": 92.8, "w": 12.0, "h": 5.9, "text": "Choose **Sign**."}]} />

You can also drag files into the window.

## Enter the PIN

<GuideScreenshot src="/img/guide/linux/en/pin.png" alt="Enter the PIN" steps={[{"x": 36.8, "y": 39.6, "w": 10.2, "h": 3.4, "text": "Check the document one last time."}, {"x": 36.9, "y": 46.1, "w": 26.2, "h": 10.0, "text": "Enter your signing PIN. It is not the password of your device."}, {"x": 50, "y": 70.4, "w": 13.2, "h": 6.5, "text": "Choose **Sign**."}]} />

> **Stop after a wrong PIN.** Three wrong attempts in a row block the card. The app never tries again on its own.

## Get your signed document

<GuideScreenshot src="/img/guide/linux/en/success.png" alt="Get your signed document" steps={[{"x": 24.77, "y": 11.69, "w": 13.67, "h": 3.52, "text": "This is the signed copy. Its name ends in **-semnat**."}, {"x": 58.2, "y": 10.7, "w": 17.2, "h": 6.6, "text": "Open, save or send it from here. You also find it later in Documents."}]} />

## Which files can I sign?
| You add | You get | What to send |
| --- | --- | --- |
| A PDF | A PDF with the signature inside | Only the signed PDF |
| Any other file | A separate signature file (.xml) | The .xml **and** the original file |

Keep the suggested format unless the recipient asks for another one. To add a visible mark on the page, see [Add a stamp](./stamp.md).

## Someone else signed it first?
eSemnBun shows who already signed a PDF before you add your signature. Your signature is added next to theirs, and theirs stay valid.

<GuideScreenshot src="/img/guide/linux/en/sign-signers.png" alt="Someone else signed it first?" steps={[{"x": 23.9, "y": 57.3, "w": 52.4, "h": 15.0, "text": "The people who signed before you. Open a name to see the details."}]} />

---
title: "Sign a document — Windows"
sidebar_label: "Sign a document"
sidebar_position: 2
description: "Sign a PDF or another file with your card or token, step by step."
pagination_prev: "platforms/windows/setup"
pagination_next: "platforms/windows/usb-tokens"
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

<GuideAnimation src="/img/guide/windows/en/sign.gif" alt="Sign a PDF or another file with your card or token, step by step." />

You get a new, signed copy. The original stays as it was.

## Add the document

<GuideScreenshot src="/img/guide/windows/en/sign.png" alt="Add the document" steps={[{"x": 43.3, "y": 18.8, "w": 30.6, "h": 28.4, "text": "Check that this is the card you want to sign with."}, {"x": 88.66, "y": 75.16, "w": 6.54, "h": 1.52, "text": "Choose files. You can add several and sign them together."}, {"x": 23.1, "y": 62.66, "w": 6.28, "h": 1.84, "text": "Check the name of each document."}, {"x": 82.8, "y": 93.8, "w": 14.8, "h": 4.8, "text": "Choose **Sign**."}]} />

You can also drag files into the window.

## Enter the PIN

<GuideScreenshot src="/img/guide/windows/en/pin.png" alt="Enter the PIN" steps={[{"x": 5.97, "y": 32.03, "w": 15.88, "h": 3.89, "text": "Check the document one last time."}, {"x": 5.8, "y": 54, "w": 68.5, "h": 16, "text": "Enter your signing PIN. It is not the password of your device."}, {"x": 68.6, "y": 84.6, "w": 26.0, "h": 9.3, "text": "Choose **Sign**."}]} />

> **Stop after a wrong PIN.** Three wrong attempts in a row block the card. The app never tries again on its own.

## Get your signed document

<GuideScreenshot src="/img/guide/windows/en/success.png" alt="Get your signed document" steps={[{"x": 22.24, "y": 23.54, "w": 11.77, "h": 1.75, "text": "This is the signed copy. Its name ends in **-semnat**."}, {"x": 68.7, "y": 21.8, "w": 27.8, "h": 5.0, "text": "Open, save or send it from here. You also find it later in Documents."}]} />

## Which files can I sign?
| You add | You get | What to send |
| --- | --- | --- |
| A PDF | A PDF with the signature inside | Only the signed PDF |
| Any other file | A separate signature file (.xml) | The .xml **and** the original file |

Keep the suggested format unless the recipient asks for another one. To add a visible mark on the page, see [Add a stamp](./stamp.md).

## Someone else signed it first?
eSemnBun shows who already signed a PDF before you add your signature. Your signature is added next to theirs, and theirs stay valid.

<GuideScreenshot src="/img/guide/windows/en/sign-signers.png" alt="Someone else signed it first?" steps={[{"x": 19.8, "y": 70, "w": 77.6, "h": 15, "text": "The people who signed before you. Open a name to see the details."}]} />

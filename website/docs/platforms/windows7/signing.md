---
title: "Sign a document — Windows 7, 8 and 8.1"
sidebar_label: "Sign a document"
sidebar_position: 2
description: "Sign a PDF or another file with your card or token, step by step."
pagination_prev: "platforms/windows7/setup"
pagination_next: "platforms/windows7/usb-tokens"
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

<GuideAnimation src="/img/guide/windows7/en/sign.gif" alt="Sign a PDF or another file with your card or token, step by step." />

You get a new, signed copy. The original stays as it was.

## Add the document

<GuideScreenshot src="/img/guide/windows7/en/sign.png" alt="Add the document" steps={[{"x": 43.9, "y": 17.3, "w": 30.7, "h": 26.2, "text": "Check that this is the card you want to sign with."}, {"x": 87.14, "y": 64.77, "w": 7.06, "h": 1.84, "text": "Choose files. You can add several and sign them together."}, {"x": 25, "y": 54.98, "w": 6.5, "h": 1.63, "text": "Check the name of each document."}, {"x": 81, "y": 92.2, "w": 16.3, "h": 5.4, "text": "Choose **Sign**."}]} />

You can also drag files into the window.

## Enter the PIN

<GuideScreenshot src="/img/guide/windows7/en/pin.png" alt="Enter the PIN" steps={[{"x": 7.71, "y": 24.86, "w": 12.99, "h": 2.1, "text": "Check the document one last time."}, {"x": 4.4, "y": 60.7, "w": 76.3, "h": 7.8, "text": "Enter your signing PIN. It is not the password of your device."}, {"x": 76.3, "y": 90.6, "w": 19.6, "h": 6.4, "text": "Choose **Sign**."}]} />

> **Stop after a wrong PIN.** Three wrong attempts in a row block the card. The app never tries again on its own.

## Get your signed document

<GuideScreenshot src="/img/guide/windows7/en/success.png" alt="Get your signed document" steps={[{"x": 23, "y": 23.86, "w": 10.83, "h": 1.59, "text": "This is the signed copy. Its name ends in **-semnat**."}, {"x": 83.3, "y": 22.7, "w": 13.4, "h": 9.8, "text": "Open, save or send it from here. You also find it later in Documents."}]} />

## Which files can I sign?
| You add | You get | What to send |
| --- | --- | --- |
| A PDF | A PDF with the signature inside | Only the signed PDF |
| Any other file | A separate signature file (.xml) | The .xml **and** the original file |

Keep the suggested format unless the recipient asks for another one. To add a visible mark on the page, see [Add a stamp](./stamp.md).

## Someone else signed it first?
eSemnBun shows who already signed a PDF before you add your signature. Your signature is added next to theirs, and theirs stay valid.

<GuideScreenshot src="/img/guide/windows7/en/sign-signers.png" alt="Someone else signed it first?" steps={[{"x": 21.5, "y": 60.6, "w": 75.5, "h": 16.7, "text": "The people who signed before you. Open a name to see the details."}]} />

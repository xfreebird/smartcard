---
title: "Sign a document — Mac"
sidebar_label: "Sign a document"
sidebar_position: 2
description: "Sign a PDF or another file with your card or token, step by step."
pagination_prev: "platforms/macos/setup"
pagination_next: "platforms/macos/usb-tokens"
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

<GuideAnimation src="/img/guide/macos/en/sign.gif" alt="Sign a PDF or another file with your card or token, step by step." />

You get a new, signed copy. The original stays as it was.

## Add the document

<GuideScreenshot src="/img/guide/macos/en/sign.png" alt="Add the document" steps={[{"x": 41.6, "y": 9.7, "w": 36.0, "h": 30.4, "text": "Check that this is the card you want to sign with."}, {"x": 64.51, "y": 68.94, "w": 7.75, "h": 1.79, "text": "Choose files. You can add several and sign them together."}, {"x": 33.27, "y": 57.1, "w": 7.0, "h": 1.6, "text": "Check the name of each document."}, {"x": 84.9, "y": 92.7, "w": 13.4, "h": 5.5, "text": "Choose **Sign**."}]} />

You can also drag files into the window.

## Enter the PIN

<GuideScreenshot src="/img/guide/macos/en/pin.png" alt="Enter the PIN" steps={[{"x": 12.91, "y": 24.23, "w": 17.6, "h": 3.8, "text": "Check the document one last time."}, {"x": 8.6, "y": 46.8, "w": 82.8, "h": 13.4, "text": "Enter your signing PIN. It is not the password of your device."}, {"x": 83.21, "y": 88.83, "w": 11.07, "h": 6.79, "text": "Choose **Sign**."}]} />

> **Stop after a wrong PIN.** Three wrong attempts in a row block the card. The app never tries again on its own.

## Get your signed document

<GuideScreenshot src="/img/guide/macos/en/success.png" alt="Get your signed document" steps={[{"x": 34.14, "y": 16.82, "w": 12.24, "h": 2.42, "text": "This is the signed copy. Its name ends in **-semnat**."}, {"x": 59.5, "y": 16.3, "w": 29.3, "h": 4.8, "text": "Open, save or send it from here. You also find it later in Documents."}]} />

## Which files can I sign?
| You add | You get | What to send |
| --- | --- | --- |
| A PDF | A PDF with the signature inside | Only the signed PDF |
| Any other file | A separate signature file (.xml) | The .xml **and** the original file |

Keep the suggested format unless the recipient asks for another one. To add a visible mark on the page, see [Add a stamp](./stamp.md).

## Someone else signed it first?
eSemnBun shows who already signed a PDF before you add your signature. Your signature is added next to theirs, and theirs stay valid.

<GuideScreenshot src="/img/guide/macos/en/sign-signers.png" alt="Someone else signed it first?" steps={[{"x": 33.2, "y": 68, "w": 51.2, "h": 10, "text": "The people who signed before you. Open a name to see the details."}]} />

---
title: "Sign a document — Android tablet"
sidebar_label: "Sign a document"
sidebar_position: 2
description: "Sign a PDF or another file with your card or token, step by step."
pagination_prev: "platforms/android-tablet/setup"
pagination_next: "platforms/android-tablet/usb-tokens"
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

<GuideAnimation src="/img/guide/android-tablet/en/sign.gif" alt="Sign a PDF or another file with your card or token, step by step." />

You get a new, signed copy. The original stays as it was.

## Add the document

<GuideScreenshot src="/img/guide/android-tablet/en/sign-empty.png" alt="Add the document" steps={[{"x": 31, "y": 90.5, "w": 45.5, "h": 9.0, "text": "Choose the document. You can pick several and sign them together."}]} />

<GuideScreenshot src="/img/guide/android-tablet/en/sign.png" alt="Add the document" steps={[{"x": 36.33, "y": 31.02, "w": 7.74, "h": 2.38, "text": "Check the name of each document."}, {"x": 38.5, "y": 56.5, "w": 31.0, "h": 30.0, "text": "Check that this is the card you want to sign with."}, {"x": 31, "y": 90.5, "w": 45.5, "h": 9.0, "text": "Choose **Continue**."}]} />

You can also open a file in another app and share it to eSemnBun.

## Enter the PIN

<GuideScreenshot src="/img/guide/android-tablet/en/pin.png" alt="Enter the PIN" steps={[{"x": 36.48, "y": 30.89, "w": 7.57, "h": 2.4, "text": "Check the document one last time."}, {"x": 29, "y": 51.5, "w": 42, "h": 9.0, "text": "Enter your signing PIN. It is not the password of your device."}, {"x": 63.99, "y": 64.12, "w": 6.62, "h": 4.09, "text": "Choose **Sign**."}]} />

> **Stop after a wrong PIN.** Three wrong attempts in a row block the card. The app never tries again on its own.

## Get your signed document

<GuideScreenshot src="/img/guide/android-tablet/en/success.png" alt="Get your signed document" steps={[{"x": 35.76, "y": 28.6, "w": 12.5, "h": 2.33, "text": "This is the signed copy. Its name ends in **-semnat**."}, {"x": 70.5, "y": 26, "w": 5.0, "h": 7, "text": "Open, save or send it from here. You also find it later in Documents."}]} />

## Which files can I sign?
| You add | You get | What to send |
| --- | --- | --- |
| A PDF | A PDF with the signature inside | Only the signed PDF |
| Any other file | A separate signature file (.xml) | The .xml **and** the original file |

Keep the suggested format unless the recipient asks for another one. To add a visible mark on the page, see [Add a stamp](./stamp.md).

## Someone else signed it first?
eSemnBun shows who already signed a PDF before you add your signature. Your signature is added next to theirs, and theirs stay valid.

<GuideScreenshot src="/img/guide/android-tablet/en/sign-signers.png" alt="Someone else signed it first?" steps={[{"x": 32, "y": 40.5, "w": 43.5, "h": 17.5, "text": "The people who signed before you. Open a name to see the details."}]} />

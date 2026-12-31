---
title: "Sign a document — Android phone"
sidebar_label: "Sign a document"
sidebar_position: 2
description: "Sign a PDF or another file with your card or token, step by step."
pagination_prev: "platforms/android/setup"
pagination_next: "platforms/android/usb-tokens"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Sign a document

Sign a PDF or another file with your card or token, step by step.

<div className="guide-needs">

**You need**

- Your card or token, [connected](./setup.md)
- Your signing PIN
- An internet connection, for the time stamp

</div>

You get a new, signed copy. The original stays as it was.

## Add the document

1. Choose the document. You can pick several and sign them together.

<GuideScreenshot src="/img/guide/android-phone/en/sign.png" alt="Add the document" steps={[{"text": "Check the name of each document."}, {"text": "Check that this is the card you want to sign with."}, {"text": "Choose **Continue**."}]} />

You can also open a file in another app and share it to eSemnBun.

## Enter the PIN

<GuideScreenshot src="/img/guide/android-phone/en/pin.png" alt="Enter the PIN" steps={[{"text": "Check the document one last time."}, {"text": "Enter your signing PIN. It is not the password of your device."}, {"text": "Choose **Sign**."}]} />

With **NFC**, hold the card flat against the phone when asked and keep it still until the scan ends. One scan signs all the documents.
> **Stop after a wrong PIN.** Three wrong attempts in a row block the card. The app never tries again on its own.

## Get your signed document

1. This is the signed copy. Its name ends in **-semnat**.
2. Open, save or send it from here. You also find it later in [Documents](./documents.md).

## Which files can I sign?
| You add | You get | What to send |
| --- | --- | --- |
| A PDF | A PDF with the signature inside | Only the signed PDF |
| Any other file | A separate signature file (.xml) | The .xml **and** the original file |

Keep the suggested format unless the recipient asks for another one. To add a visible mark on the page, see [Add a stamp](./stamp.md).

## Someone else signed it first?
eSemnBun shows who already signed a PDF before you add your signature. Your signature is added next to theirs, and theirs stay valid.

1. The people who signed before you. Open a name to see the details.

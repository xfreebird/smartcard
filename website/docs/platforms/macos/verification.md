---
title: "Check a signed document — Mac"
sidebar_label: "Check a signed document"
sidebar_position: 6
description: "See who signed a document, when, and whether it was changed afterwards."
pagination_prev: "platforms/macos/stamp"
pagination_next: "platforms/macos/browser"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';
import GuideAnimation from '@site/src/components/GuideAnimation';

# Check a signed document

See who signed a document, when, and whether it was changed afterwards.

<div className="guide-needs">

**You need**

- The signed file. No card, PIN or internet connection

</div>

<GuideAnimation src="/img/guide/macos/en/verify.gif" alt="See who signed a document, when, and whether it was changed afterwards." />

<GuideScreenshot src="/img/guide/macos/en/verify-empty.png" alt="Check a signed document" steps={[{"x": 1.2, "y": 13.8, "w": 16.4, "h": 3.7, "text": "Open **Verify**."}, {"x": 55.65, "y": 26.18, "w": 7.75, "h": 1.77, "text": "Choose the signed document."}]} />

<GuideScreenshot src="/img/guide/macos/en/verify.png" alt="Check a signed document" steps={[{"x": 30.6, "y": 26.8, "w": 30.0, "h": 7.6, "text": "Read the result."}, {"x": 30.8, "y": 35.1, "w": 57.2, "h": 8.6, "text": "Open a signer to see the details."}]} />

## What the result means
| Result | What it means | What to do |
| --- | --- | --- |
| Valid | The signature is genuine and the document was not changed. | Check that the signer is the person you expected. |
| Invalid | The document was changed after signing, or the signature is damaged. | Do not rely on it. Ask for the document again. |
| Not confirmed | The signature may be fine, but the app cannot confirm the issuer or needs the original file. | Read the explanation shown and follow the next section for .xml files. |
| No signature | The file has no electronic signature. A scanned signature or a picture of a stamp does not count. | Ask for the signed file. |

<GuideScreenshot src="/img/guide/macos/en/verify-invalid.png" alt="What the result means" steps={[{"x": 30.6, "y": 26.8, "w": 30.0, "h": 7.6, "text": "An example of a document changed after it was signed."}]} />

## Check an .xml signature
An .xml file holds only the signature. When the app asks for the original document, choose the exact file that was signed, unchanged.

> The check works offline. It does not tell you whether the certificate was cancelled later.

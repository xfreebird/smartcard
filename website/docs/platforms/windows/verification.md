---
title: "Check a signed document — Windows"
sidebar_label: "Check a signed document"
sidebar_position: 6
description: "See who signed a document, when, and whether it was changed afterwards."
pagination_prev: "platforms/windows/stamp"
pagination_next: "platforms/windows/browser"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';
import GuideAnimation from '@site/src/components/GuideAnimation';

# Check a signed document

See who signed a document, when, and whether it was changed afterwards.

<div className="guide-needs">

**You need**

- The signed file. No card, PIN or internet connection

</div>

<GuideAnimation src="/img/guide/windows/en/verify.gif" alt="See who signed a document, when, and whether it was changed afterwards." />

<GuideScreenshot src="/img/guide/windows/en/verify-empty.png" alt="Check a signed document" steps={[{"x": 0.5, "y": 15.6, "w": 16.6, "h": 4.6, "text": "Open **Verify**."}, {"x": 55.38, "y": 27.21, "w": 6.83, "h": 1.52, "text": "Choose the signed document."}]} />

<GuideScreenshot src="/img/guide/windows/en/verify.png" alt="Check a signed document" steps={[{"x": 19.6, "y": 37.6, "w": 40.0, "h": 5.6, "text": "Read the result."}, {"x": 19.8, "y": 52.4, "w": 77.4, "h": 28.2, "text": "Open a signer to see the details."}]} />

## What the result means
| Result | What it means | What to do |
| --- | --- | --- |
| Valid | The signature is genuine and the document was not changed. | Check that the signer is the person you expected. |
| Invalid | The document was changed after signing, or the signature is damaged. | Do not rely on it. Ask for the document again. |
| Not confirmed | The signature may be fine, but the app cannot confirm the issuer or needs the original file. | Read the explanation shown and follow the next section for .xml files. |
| No signature | The file has no electronic signature. A scanned signature or a picture of a stamp does not count. | Ask for the signed file. |

<GuideScreenshot src="/img/guide/windows/en/verify-invalid.png" alt="What the result means" steps={[{"x": 19.6, "y": 37.6, "w": 40.0, "h": 5.6, "text": "An example of a document changed after it was signed."}]} />

## Check an .xml signature
An .xml file holds only the signature. When the app asks for the original document, choose the exact file that was signed, unchanged.

> The check works offline. It does not tell you whether the certificate was cancelled later.

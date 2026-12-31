---
title: "Check a signed document — iPad"
sidebar_label: "Check a signed document"
sidebar_position: 6
description: "See who signed a document, when, and whether it was changed afterwards."
pagination_prev: "platforms/ipad/stamp"
pagination_next: "platforms/ipad/browser"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';
import GuideAnimation from '@site/src/components/GuideAnimation';

# Check a signed document

See who signed a document, when, and whether it was changed afterwards.

<div className="guide-needs">

**You need**

- The signed file. No card, PIN or internet connection

</div>

<GuideAnimation src="/img/guide/ipad/en/verify.gif" alt="See who signed a document, when, and whether it was changed afterwards." />

<GuideScreenshot src="/img/guide/ipad/en/verify-empty.png" alt="Check a signed document" steps={[{"x": 34.5, "y": 93.5, "w": 12.0, "h": 5.0, "text": "Open **Verify**."}, {"x": 9.5, "y": 87, "w": 81.5, "h": 5.5, "text": "Choose the signed document."}]} />

<GuideScreenshot src="/img/guide/ipad/en/verify.png" alt="Check a signed document" steps={[{"x": 11.5, "y": 13.5, "w": 77.0, "h": 5.5, "text": "Read the result."}, {"x": 11.5, "y": 21.5, "w": 77.0, "h": 6.5, "text": "Open a signer to see the details."}]} />

## What the result means
| Result | What it means | What to do |
| --- | --- | --- |
| Valid | The signature is genuine and the document was not changed. | Check that the signer is the person you expected. |
| Invalid | The document was changed after signing, or the signature is damaged. | Do not rely on it. Ask for the document again. |
| Not confirmed | The signature may be fine, but the app cannot confirm the issuer or needs the original file. | Read the explanation shown and follow the next section for .xml files. |
| No signature | The file has no electronic signature. A scanned signature or a picture of a stamp does not count. | Ask for the signed file. |

<GuideScreenshot src="/img/guide/ipad/en/verify-invalid.png" alt="What the result means" steps={[{"x": 11.5, "y": 13.5, "w": 77.0, "h": 5.5, "text": "An example of a document changed after it was signed."}]} />

## Check an .xml signature
An .xml file holds only the signature. When the app asks for the original document, choose the exact file that was signed, unchanged.

> The check works offline. It does not tell you whether the certificate was cancelled later.

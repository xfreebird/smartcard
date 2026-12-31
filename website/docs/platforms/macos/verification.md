---
title: "Check a signed document — Mac"
sidebar_label: "Check a signed document"
sidebar_position: 6
description: "See who signed a document, when, and whether it was changed afterwards."
pagination_prev: "platforms/macos/stamp"
pagination_next: "platforms/macos/browser"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Check a signed document

See who signed a document, when, and whether it was changed afterwards.

<div className="guide-needs">

**You need**

- The signed file. No card, PIN or internet connection

</div>

<GuideScreenshot src="/img/guide/macos/en/verify.png" alt="Check a signed document" steps={[{"x": 9.52, "y": 2.31, "w": 4.07, "h": 2.17, "text": "Open Verify."}, {"x": 45.06, "y": 11.27, "w": 10.18, "h": 2.8, "text": "Choose the signed document."}, {"text": "Read the result."}, {"text": "Open a signer to see the details."}]} />

## What the result means
| Result | What it means | What to do |
| --- | --- | --- |
| Valid | The signature is genuine and the document was not changed. | Check that the signer is the person you expected. |
| Invalid | The document was changed after signing, or the signature is damaged. | Do not rely on it. Ask for the document again. |
| Not confirmed | The signature may be fine, but the app cannot confirm the issuer or needs the original file. | Read the explanation shown and follow the next section for .xml files. |
| No signature | The file has no electronic signature. A scanned signature or a picture of a stamp does not count. | Ask for the signed file. |

<GuideScreenshot src="/img/guide/macos/en/verify-invalid.png" alt="What the result means" steps={[{"text": "An example of a document changed after it was signed."}]} />

## Check an .xml signature
An .xml file holds only the signature. When the app asks for the original document, choose the exact file that was signed, unchanged.

> The check works offline. It does not tell you whether the certificate was cancelled later.

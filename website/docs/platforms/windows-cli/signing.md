---
title: "Sign documents — Windows · Command line (CLI)"
sidebar_label: "Sign documents"
description: "Sign a PDF with an optional visible stamp or create an XML signature."
pagination_prev: "platforms/windows-cli/setup"
pagination_next: "platforms/windows-cli/verification"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Sign documents — Windows · Command line (CLI)

[Platform overview](../windows-cli.md) · [Installation and reader setup](./setup.md)

Sign a PDF with an optional visible stamp or create an XML signature.

## Sign a PDF or create an XML signature

Check the input and choose a new output filename. Enter your signing PIN at the hidden prompt. The default PDF signature is PAdES-T. Without an output path, the CLI adds `-semnat.pdf` to the base name.

<GuideScreenshot src="/img/guide/windows-cli/en/sign.svg" alt="Two ways to sign" caption="Two ways to sign" steps={[{"text": "Keep the original with a detached XML signature.", "x": 5, "y": 65.1}]} />

```powershell
esemnbun sign Contract.pdf Signed.pdf --stamp all --stamp-at 0.1,0.8,0.3
esemnbun xades XAdES-T Declaration.txt Declaration.xml
```

For XML, choose `XAdES-BES`, `XAdES-T` with a timestamp, or `XAdES-C` with certificate and revocation references. T and C require a network connection. Use `--enveloping` to embed the original. SHA-256 is the default.

### Position a stamp

```powershell
esemnbun sign Contract.pdf Marked.pdf --stamp 1,3-5 --stamp-at-page 3,0.15,0.7,0.32 --stamp-emblem logo.png --stamp-language en
```

`--stamp` accepts `all`, `last` or page numbers starting at 1. `--stamp-at` sets x, y and optional width as fractions of the page from the top left. Repeat `--stamp-at-page` with the page number first to override individual positions. The artwork keeps its proportions on landscape pages. Choose `coat-of-arms`, `none` or a PNG, JPEG or simple SVG. `--stamp-no-app-name` hides the app name. `--reason` accepts `standard`, `approved`, `endorsed` or your text.

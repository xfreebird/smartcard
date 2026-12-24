---
title: "Check a signature — Mac · Command line (CLI)"
sidebar_label: "Check a signature"
description: "Check a PDF or XML signature offline and read the exit code."
pagination_prev: "platforms/macos-cli/signing"
pagination_next: "platforms/macos-cli/mcp"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Check a signature — Mac · Command line (CLI)

[Platform overview](../macos-cli.md) · [Installation and reader setup](./setup.md)

Check a PDF or XML signature offline and read the exit code.

## Verify and interpret the result

For a detached XML signature, point to the directory containing the unchanged original. Offline checks use the available certificates and cannot establish current revocation status.

<GuideScreenshot src="/img/guide/macos-cli/en/verify.svg" alt="Offline verification" caption="Offline verification" steps={[{"text": "Read the verification status in the JSON result.", "x": 5, "y": 71.3}]} />

```sh
esemnbun verify Signed.pdf
esemnbun verify Declaration.xml Originals
esemnbun verify --json Signed.pdf
```

<GuideScreenshot src="/img/guide/macos-cli/en/unsigned.svg" alt="Example with an unsigned PDF" caption="Example with an unsigned PDF" steps={[{"text": "No signature was recognized.", "x": 5, "y": 65.1}]} />

Check `data.status` even if `ok` is true. `valid` and `unconfirmed` return 0. The latter leaves trust unresolved. `invalid`, `incomplete` and `no_recognized_signature` return 2. For `incomplete`, check the originals first. Exit 1 signals an input or execution error.

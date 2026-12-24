---
title: "Check a signature — Windows · Command line (CLI)"
sidebar_label: "Check a signature"
description: "Check a PDF or XML signature offline and read the exit code."
pagination_prev: "platforms/windows-cli/signing"
pagination_next: "platforms/windows-cli/mcp"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Check a signature — Windows · Command line (CLI)

[Platform overview](../windows-cli.md) · [Installation and reader setup](./setup.md)

Check a PDF or XML signature offline and read the exit code.

## Verify and interpret the result

For a detached XML signature, point to the directory containing the unchanged original. Offline checks use the available certificates and cannot establish current revocation status.

<GuideScreenshot src="/img/guide/windows-cli/en/verification.svg" alt="Offline verification" caption="Offline verification" steps={[{"text": "Read the verification status in the JSON result.", "x": 5, "y": 71.3}]} />

```powershell
esemnbun verify Signed.pdf
esemnbun verify Declaration.xml Originals
esemnbun verify --json Signed.pdf
```

Check `data.status` even if `ok` is true. `valid` and `unconfirmed` return 0. The latter leaves trust unresolved. `invalid`, `incomplete` and `no_recognized_signature` return 2. For `incomplete`, check the originals first. Exit 1 signals an input or execution error.

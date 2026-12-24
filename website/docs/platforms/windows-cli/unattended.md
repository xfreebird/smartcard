---
title: "Use the CLI in scripts — Windows · Command line (CLI)"
sidebar_label: "Use the CLI in scripts"
description: "Check the signer, supply private input and handle errors."
pagination_prev: "platforms/windows-cli/mcp"
pagination_next: "platforms/windows-cli/encrypt-password"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Use the CLI in scripts — Windows · Command line (CLI)

[Platform overview](../windows-cli.md) · [Installation and reader setup](./setup.md)

Check the signer, supply private input and handle errors.

## Use the CLI in scripts

Use `--signing-certificate` with the expected 64 hexadecimal SHA-256 digits from `cert` on `sign` and `xades`. The command checks the card before asking for a PIN. Feed the signing command from a private pipe. A PIN in a command line, shell history or log can expose your card.

<GuideScreenshot src="/img/guide/windows-cli/en/unattended.svg" alt="Signing with redirected input" caption="Signing with redirected input" steps={[{"text": "Verify each new output before using it.", "x": 5, "y": 65.1}]} />

```powershell
esemnbun sign Contract.pdf Signed.pdf --pin-stdin --silent
esemnbun verify --json Signed.pdf
```

`--silent` (`--quiet`, `-q`) skips prompts and progress but keeps results and errors. Pipe private input with `--pin-stdin`, `--password-stdin` or `--mrz-stdin` as appropriate. PIN precedence is `--pin-stdin`, `MSIGN_PIN`, then the hidden prompt in interactive mode. For troubleshooting, use `--verbose` (`--debug`, `-v`) instead. It writes progress to standard error. Choose one mode only.

For integrations that prepare their own input, `sign-hex` takes a DigestInfo in hexadecimal and prints the raw signature. `cms-for-hash` takes a SHA-256 digest and returns `CMS_CERT` and `CMS_HEX`. Use these commands only if you can check which document produced the digest.

Stop on failure. Code 3 means wrong PIN, 4 blocked PIN, 5 reader or card unavailable, 6 network failure. Never retry a PIN automatically. If the outcome is unclear, check for a signed file before signing again.

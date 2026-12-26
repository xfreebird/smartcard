---
title: "Get started — Linux · Command line (CLI)"
sidebar_label: "Get started"
description: "Install, connect a reader and choose your card."
pagination_prev: "platforms/linux-cli"
pagination_next: "platforms/linux-cli/signing"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Get started — Linux · Command line (CLI)

[Platform overview](../linux-cli.md)

Install, connect a reader and choose your card.

## Install and discover what your executable supports

For version 0.2.21, the prebuilt x86-64 CLI DEB requires Ubuntu 24.04+ or Debian 13+; the RPM requires Fedora 39+. The TAR.GZ requires glibc 2.38+, libstdc++ with GLIBCXX 3.4.30+, OpenSSL 3, zlib and pcsc-lite (`libpcsclite.so.1`). It is not an Alpine/musl build. The project’s Arch package feed has its own minimum: glibc 2.39+.

These are dependency floors checked in the published 0.2.21 files, not a test matrix for every distribution version. Source builds can have different requirements.

Choose the CLI package on [Downloads](/downloads/). The following example uses APT.

Set up the signed repository first. On Ubuntu install `pcscd` and `libccid`. On Fedora install `pcsc-lite` and `pcsc-lite-ccid` and use `dnf`. Enable `pcscd.socket`.

<GuideScreenshot src="/img/guide/linux-cli/en/install.svg" alt="Check the installed CLI" caption="Check the installed CLI" steps={[{"text": "Check which commands this installation provides.", "x": 5, "y": 71.3}]} />

```sh
sudo apt install esemnbun-cli
command -v esemnbun
esemnbun version
esemnbun capabilities --json
```

## Find the reader and check the certificate

Insert the card and replace `Reader A` with the exact reader name. Check the holder, validity dates and SHA-256 fingerprint before signing. `cert` reads the public signing certificate without a PIN.

<GuideScreenshot src="/img/guide/linux-cli/en/reader.svg" alt="Choose a reader" caption="Choose a reader" steps={[{"text": "Use a new output filename for the certificate.", "x": 5, "y": 65.1}]} />

```sh
esemnbun readers
esemnbun cert --reader "Reader A" --out leaf.der
```

### Read the photo and identity details

This optional step is separate from signing. `card` asks for the document number, date of birth and document expiry printed on the eID. Type each date as `DD MM YYYY`. No signing PIN is needed. Run this in a private terminal because the result contains personal data.

```sh
esemnbun card --reader "Reader A" --photo-out portrait.bin
```

Omit `--photo-out` to skip export. The file must be new and keeps the original JPEG or JPEG 2000 bytes. With `--mrz-stdin` pipe the three values in that order, one per line.

### If the reader does not respond

Run `esemnbun probe` for a read-only report. `--experimental-tokens` enables detection of supported USB token families. Recognition alone does not enable signing.

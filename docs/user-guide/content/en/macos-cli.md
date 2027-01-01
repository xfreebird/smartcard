---
title: macOS CLI
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# macOS — command-line guide

Use `esemnbun` with a USB card reader. To sign with your phone or connect an MCP client, open the desktop app. You can verify PDF and XML signatures offline without a reader. The terminal illustrations use example filenames.

## 1. Install and discover what your executable supports

Choose the CLI package on [Downloads](/downloads/). The following example uses Homebrew.

<GuideScreenshot src="/img/guide/macos-cli/en/install.svg" alt="Check the installed CLI" caption="Check the installed CLI" steps={[{"text": "Check which commands this installation provides.", "x": 5, "y": 71.3}]} />

```sh
brew install xfreebird/utils/esemnbun-cli
command -v esemnbun
esemnbun version
esemnbun capabilities --json
```

<GuideScreenshot src="/img/guide/macos-cli/en/capability.svg" alt="Signing method in the capability report" caption="Signing method in the capability report" steps={[{"text": "The CLI uses the physical reader.", "x": 5, "y": 65.1}]} />

## 2. Find the reader and check the certificate

Insert the card and replace `Reader A` with the exact reader name. Check the holder, validity dates and SHA-256 fingerprint before signing. `cert` reads the public signing certificate without a PIN.

<GuideScreenshot src="/img/guide/macos-cli/en/reader.svg" alt="Choose a reader" caption="Choose a reader" steps={[{"text": "Use a new output filename for the certificate.", "x": 5, "y": 65.1}]} />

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

Run `esemnbun probe` for a read-only report. Recognition alone does not establish signing support; use the selector for the supported profile.

### USB tokens

Use `--epass2003` or `--safenet` to choose the token. First list its certificates with `cert`, then sign with the exact reader name and SHA-256 fingerprint it prints. `--safenet` is for SafeNet eToken IDPrime models. See the [supported devices](/devices/).

```sh
esemnbun cert --epass2003 --reader "Token Reader"
esemnbun sign Contract.pdf Signed.pdf --epass2003 --reader "Token Reader" \
  --signing-certificate "<64 hexadecimal digits from cert>"
```

To see the attempts left or change the PIN of the token, use the same options:

```sh
esemnbun pin status --safenet --reader "Token Reader" \
  --signing-certificate "<64 hexadecimal digits from cert>"
esemnbun pin change --safenet --reader "Token Reader" \
  --signing-certificate "<64 hexadecimal digits from cert>"
```

For a SafeNet IDPrime token, use `--safenet` when you list certificates and sign. Only one token selector is allowed. The CLI asks for the token PIN at the hidden prompt or accepts explicit `--pin-stdin`; it ignores `MSIGN_PIN` for tokens and does not use the desktop saved-PIN vault. Stop after an error or uncertain outcome; there is no automatic retry.

Optional installed SafeNet Java and ACS CryptoMate64 paths remain experimental: use `--safenet-client` or `--cryptomate-client` together with explicit `--experimental-tokens` on each certificate or signing command. Compatible software must already be installed. Check the [supported profiles and platform limits](/devices/).

## Sign a PDF or create an XML signature

Check the input and choose a new output filename. Enter your signing PIN at the hidden prompt. The default PDF signature is PAdES-T. Without an output path, the CLI adds `-semnat.pdf` to the base name.

<GuideScreenshot src="/img/guide/macos-cli/en/sign.svg" alt="Two ways to sign" caption="Two ways to sign" steps={[{"text": "Keep the original with a detached XML signature.", "x": 5, "y": 65.1}]} />

```sh
esemnbun sign Contract.pdf Signed.pdf --stamp all --stamp-at 0.1,0.8,0.3
esemnbun xades XAdES-T Declaration.txt Declaration.xml
```

For XML, choose `XAdES-BES`, `XAdES-T` with a timestamp, or `XAdES-C` with certificate and revocation references. T and C require a network connection. Use `--enveloping` to embed the original. SHA-256 is the default.

### Position a stamp

```sh
esemnbun sign Contract.pdf Marked.pdf --stamp 1,3-5 --stamp-at-page 3,0.15,0.7,0.32 --stamp-emblem logo.png --stamp-language en
```

`--stamp` accepts `all`, `last` or page numbers starting at 1. `--stamp-at` sets x, y and optional width as fractions of the page from the top left. Repeat `--stamp-at-page` with the page number first to override individual positions. The artwork keeps its proportions on landscape pages. Choose `coat-of-arms`, `none` or a PNG, JPEG or simple SVG. `--stamp-no-app-name` hides the app name. `--reason` accepts `standard`, `approved`, `endorsed` or your text.

## 4. Verify and interpret the result

For a detached XML signature, point to the directory containing the unchanged original. Offline checks use the available certificates and cannot establish current revocation status.

<GuideScreenshot src="/img/guide/macos-cli/en/verify.svg" alt="Offline verification" caption="Offline verification" steps={[{"text": "Read the verification status in the JSON result.", "x": 5, "y": 71.3}]} />

```sh
esemnbun verify Signed.pdf
esemnbun verify Declaration.xml Originals
esemnbun verify --json Signed.pdf
```

<GuideScreenshot src="/img/guide/macos-cli/en/unsigned.svg" alt="Example with an unsigned PDF" caption="Example with an unsigned PDF" steps={[{"text": "No signature was recognized.", "x": 5, "y": 65.1}]} />

Check `data.status` even if `ok` is true. `valid` and `unconfirmed` return 0. The latter leaves trust unresolved. `invalid`, `incomplete` and `no_recognized_signature` return 2. For `incomplete`, check the originals first. Exit 1 signals an input or execution error.

## Where MCP runs

Open eSemnBun on this computer. Under **Settings → General → Local automation → Manage MCP…**, select a dedicated folder, enable MCP and add a client. Copy the generated configuration into that client’s private settings. Keep the desktop app running. Remove any old command-based entry for eSemnBun in the client.

<GuideScreenshot src="/img/guide/macos-cli/en/mcp.svg" alt="CLI capabilities" caption="CLI capabilities" steps={[{"text": "The desktop app hosts MCP.", "x": 5, "y": 65.1}]} />

[Set up a client](../integrations/mcp-agents.md) and try verifying a sample PDF first. For signing, review the PDF, pages and stamp in the desktop app. Keep the token and PIN private.

An agent that can run commands can also use the CLI. [The CLI skill](https://esemnbun.md/downloads/esemnbun-cli-skill.zip) shows it how, and a window on your computer asks you for the PIN.

## Review requests on Mac

Open **Settings → General → Local automation → Manage MCP…** in the Mac app. Allow only clients you recognize. A request to sign opens the PDF for your approval. Check the filename, signer and proposed stamp. Edit the stamp or cancel before authorizing. Only the app can request your approval.

<GuideScreenshot src="/img/guide/macos-cli/en/broker.svg" alt="Terminal and desktop signing" caption="Terminal and desktop signing" steps={[{"text": "Terminal commands sign directly with the reader.", "x": 5, "y": 65.1}]} />

## Use the CLI in scripts

Use `--signing-certificate` with the expected 64 hexadecimal SHA-256 digits from `cert` on `sign` and `xades`. The command checks the card before asking for a PIN. Feed the signing command from a private pipe. A PIN in a command line, shell history or log can expose your card.

<GuideScreenshot src="/img/guide/macos-cli/en/unattended.svg" alt="Signing with redirected input" caption="Signing with redirected input" steps={[{"text": "Verify each new output before using it.", "x": 5, "y": 65.1}]} />

```sh
esemnbun sign Contract.pdf Signed.pdf --pin-stdin --silent
esemnbun verify --json Signed.pdf
```

`--silent` (`--quiet`, `-q`) skips prompts and progress but keeps results and errors. Pipe private input with `--pin-stdin`, `--password-stdin` or `--mrz-stdin` as appropriate. PIN precedence is `--pin-stdin`, `MSIGN_PIN`, then the hidden prompt in interactive mode. For troubleshooting, use `--verbose` (`--debug`, `-v`) instead. It writes progress to standard error. Choose one mode only.

For integrations that prepare their own input, `sign-hex` takes a DigestInfo in hexadecimal and prints the raw signature. `cms-for-hash` takes a SHA-256 digest and returns `CMS_CERT` and `CMS_HEX`. Use these commands only if you can check which document produced the digest.

Stop on failure. Code 3 means wrong PIN, 4 blocked PIN, 5 reader or card unavailable, 6 network failure. Never retry a PIN automatically. If the outcome is unclear, check for a signed file before signing again.

## 8. Run the local browser connection

Run the bridge in the foreground and keep it running while using the supported site on this computer. The defaults are loopback HTTP 18480 and HTTPS 18443. Do not run the GUI bridge or vendor MoldSign on the same ports. Stop with Ctrl+C. The package needs its localhost HTTPS identity. Prefer the desktop app when you need native consent/PIN dialogs; a terminal bridge is not that approval UI.

<GuideScreenshot src="/img/guide/macos-cli/en/service.svg" alt="8. Run the local browser connection" caption="Illustrative command example. Copy the commands below; replace example paths and reader names." steps={[{"x": 3, "y": 33.8, "text": "Start the local browser bridge."}, {"x": 3, "y": 76.1, "text": "Stop with Ctrl+C when finished."}]} />

```sh
esemnbun server
# Ctrl+C
```

## Encrypt a file with a password

No card is needed. Create a password for this file and send it to the recipient through a separate trusted channel. This is not your card PIN. Encryption creates a separate output; keep the original until you have checked the result.

Instructional command example — no operation executed.

<GuideScreenshot src="/img/guide/macos-cli/en/protect-password.svg" alt="Encrypt a file with a password" steps={[{"x": 20, "y": 25, "text": "Run the command with your own filenames. Use a new output path. Enter secrets only in the hidden prompt; replace SHA256 with the full encryption-certificate fingerprint."}]} />

```sh
esemnbun encrypt Contract.pdf Contract.enc
```

## Encrypt for a certificate holder

Certificate/card commands use an encryption certificate by default. Add `--card-public-key` only for the explicit card-public-key compatibility workflow. Successful encryption or certificate export does not prove decryption support: the matching card must provide the required private-key operation.

Ask the recipient for their public encryption certificate (.cer/.der), exported using the next guide. Confirm its fingerprint with its owner through a trusted channel. A signing-only certificate is not sufficient. Encrypting for someone else needs their public certificate, not their card, private key or PIN.

Instructional command example — no operation executed.

<GuideScreenshot src="/img/guide/macos-cli/en/protect-certificate.svg" alt="Encrypt for a certificate holder" steps={[{"x": 20, "y": 25, "text": "Run the command with your own filenames. Use a new output path. Enter secrets only in the hidden prompt; replace SHA256 with the full encryption-certificate fingerprint."}]} />

```sh
esemnbun encrypt Contract.pdf Contract.enc --certificate recipient.cer
```

## Decrypt a received file

Certificate/card commands use an encryption certificate by default. Add `--card-public-key` only for the explicit card-public-key compatibility workflow. Successful encryption or certificate export does not prove decryption support: the matching card must provide the required private-key operation.

Ask the sender which method they used. For password files, obtain the password separately. For certificate files, connect the matching supported card and reader; you need its encryption key and PIN. A different card or signing-only card cannot unlock the file.

Instructional command example — no operation executed.

<GuideScreenshot src="/img/guide/macos-cli/en/protect-decrypt.svg" alt="Decrypt a received file" steps={[{"x": 20, "y": 25, "text": "Run the command with your own filenames. Use a new output path. Enter secrets only in the hidden prompt; replace SHA256 with the full encryption-certificate fingerprint."}]} />

```sh
esemnbun decrypt Contract.enc Contract-opened.pdf
esemnbun encryption-certs
esemnbun decrypt Contract.enc Contract-opened.pdf --card SHA256
```

Open and check the saved output before relying on it. MoldSign-compatible encryption does not authenticate file contents: successful decryption alone does not prove integrity or the correct password.

## Share your encryption certificate

Certificate/card commands use an encryption certificate by default. Add `--card-public-key` only for the explicit card-public-key compatibility workflow. Successful encryption or certificate export does not prove decryption support: the matching card must provide the required private-key operation.

Connect your supported card and USB reader. No document or PIN is required to export a public certificate. The card must expose an encryption identity; the usual signing certificate is not interchangeable.

Instructional command example — no operation executed.

<GuideScreenshot src="/img/guide/macos-cli/en/protect-export.svg" alt="Share your encryption certificate" steps={[{"x": 20, "y": 25, "text": "Run the command with your own filenames. Use a new output path. Enter secrets only in the hidden prompt; replace SHA256 with the full encryption-certificate fingerprint."}]} />

```sh
esemnbun encryption-certs
esemnbun encryption-certs --card SHA256 --out recipient.cer
```

Share only recipient.cer; exporting needs no PIN and never exports the private key.

## Remove a local file

Desktop only. This permanently removes one supported regular local file after confirmation. It cannot guarantee erasure from SSDs, snapshots, backups or other copies. Unsupported locations and links are refused. Mobile document providers do not support this operation.

Instructional command example — no operation executed.

<GuideScreenshot src="/img/guide/macos-cli/en/protect-remove.svg" alt="Remove a local file" steps={[{"x": 20, "y": 25, "text": "Run the command with your own filenames. Use a new output path. Enter secrets only in the hidden prompt; replace SHA256 with the full encryption-certificate fingerprint."}]} />

```sh
esemnbun remove-file disposable-copy.pdf --confirm-removal
```

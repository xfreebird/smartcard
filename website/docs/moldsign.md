---
title: MoldSign alternative for Moldova’s electronic ID
description: Use eSemnBun to sign PDFs with a Moldovan electronic identity card. Compare the MoldSign workflow, connect a USB reader, and sign on desktop or mobile.
sidebar_label: MoldSign alternative
sidebar_position: 2
---

# A MoldSign alternative for your electronic identity card

**eSemnBun** is a free, open-source app for signing documents with a supported Moldovan electronic identity card. Use a USB reader or hold your card near a compatible phone with NFC. You can also pair the phone with your computer to sign documents on the desktop.

In Romanian, this workflow is called **semnătură electronică cu cartea de identitate**. You authorize a signing operation with the card PIN; the private signing key stays on the card.

The signature binds the document to the signing certificate and lets a verifier detect changes to the signed content. A picture of a handwritten signature or a visible PDF stamp alone does not provide that cryptographic check. See [signing and verification](./signing.md) for how to inspect the result.

## Choose your MoldSign alternative

- [MoldSign alternative for Windows](./platforms/windows.md): desktop installation, USB reader setup and browser integration.
- [MoldSign alternative for Mac](./platforms/macos.md): DMG and Mac App Store workflows, with separate CLI tools.
- [MoldSign alternative for Linux](./platforms/linux.md): native GNOME packages, PC/SC setup and command-line tools.
- [MoldSign MCP for AI agents](./mcp-moldsign.md): local verification and explicitly configured PDF signing on Windows, Mac and Linux.

Get the appropriate edition from [Downloads](/downloads/). The platform guide lists its requirements and available features.

## MoldSign, MSign, and eSemnBun

These names describe different things:

| Name | Role |
| --- | --- |
| MoldSign | The vendor signing suite, including its desktop app and local server |
| MSign | The signing service at [msign.gov.md](https://msign.gov.md/#/) |
| eSemnBun | An independent app that signs documents and handles compatible local signing requests |

eSemnBun is developed by Nicolae Ghimbovschi and is not affiliated with STISC. It does not issue certificates, activate identity cards, or replace the identity-card provider. Website acceptance depends on the service and its requirements.

## What you need

To sign, you need a supported Moldovan eID, a valid signing certificate and the correct signing PIN. Download [eSemnBun for your device](/downloads/) and turn off demo mode. For a timestamped signature, connect to the internet.

You can sign without saving a PIN, taking a photo or reading personal details. To verify a signed PDF or XML, open **Verify** without connecting a card.

## How to sign a PDF with your identity card

1. Open **Sign**, choose the signing method and select the document. Check the holder and all filenames.
2. For a PDF, keep **PAdES-T** to embed the signature. Add a visible stamp if requested. For a detached XML signature, keep the original unchanged.
3. Approve only the files you reviewed. Confirm the signing PIN on the device handling the card. Keep the card in place during the read.
4. Open the signed file from **Documents**. Send the PDF, or send both the XML and its original. [See formats, verification and recovery](./signing.md).

## Sign from a computer or a phone

On Mac, Windows or Linux, choose **Card reader or USB token** for a connected card or token or **Phone** to use a paired device. With Phone, check the computer name and approve on the phone. The signing PIN stays on the phone.

Use the desktop app for the browser connection, phone pairing and [MCP requests](./integrations/mcp-agents.md). The separate command-line package uses a local card reader. [Choose a platform](./platforms.md) for installation and screenshots.

On a compatible iPhone or Android device, choose **NFC** and hold the card near the antenna when prompted. On iPad, use a compatible USB reader. A [USB reader and adapter](/devices/) also work on phones.

## Use MSign and other supported services

Open the built-in Browser where available, or enable the browser connection for external sites. Keep eSemnBun running and check the site and request before approving.

Only one local signing server can occupy the expected ports. If MoldSign Server is already running, resolve that conflict before enabling the eSemnBun bridge. See [government services](./browser.md).

## Questions before you start

### Can I use any identity card?

You need a [supported Moldovan eID](/devices/) with an active signing certificate. An identity card alone is insufficient. If you have a card but no signing PIN, check with your issuer.

### Can I sign without a reader?

Yes. On a compatible iPhone or Android phone, use NFC. To sign a PDF on a computer, select **Phone** in the desktop app and use the card with the paired phone. You still need the physical card.

### Is a timestamp or a valid certificate enough to verify a file?

No. Verification also checks the signed content and signature. Review each result and the recipient's requirements. The app's offline checks do not establish current revocation status by themselves.

### What if the PIN is wrong?

Stop and confirm the selected card and PIN before trying again. Repeated wrong attempts can block the card. See [troubleshooting](./troubleshooting.md).

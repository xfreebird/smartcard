---
title: "6. Signed XML, and checking signatures"
description: XAdES signatures, canonical XML, and an offline validator that cannot be fooled by a file extended after signing.
sidebar_label: 6. XML and checking
---

# 6. Signed XML, and checking signatures

**Goal:** sign any kind of file, and say honestly whether a signature is good.

## Why XML at all

A PDF can carry its own signature. A photo or a spreadsheet cannot. For these, a small XML file next to the document says: "the file with this name has this hash, and I signed that". The format is called XAdES. Portals also use it to sign you in.

![A signed XML file: SignedInfo with references to the files and the signed properties, the signature value, the certificate, and unsigned properties for the timestamp and revocation references.](/img/developers/xades-tree.svg)

| Level | Adds |
| --- | --- |
| BES | Signature and certificate |
| T | A timestamp |
| C | References to the certificate chain and to revocation data |

The file can stay outside (detached) or travel inside the XML (enveloping).

## The one hard thing: canonical XML

`<a/>` and `<a></a>` mean the same, but their hashes differ. So both sides first bring the XML into one agreed form, and then hash it.

For the pieces we sign, this means:

1. write empty elements with a start and an end tag;
2. add the namespaces that the piece inherits from its parents;
3. sort namespaces and attributes;
4. use a single line feed as line end.

If a signature does not verify, save the exact bytes that you hashed and compare them with the bytes of a working file. The difference is usually one missing `xmlns`.

The vendor's program has habits that look like mistakes: a file address in an unusual form, or the same revocation answer listed twice. We copy them, because the receivers were built around that program. **Mark such places in the code**, or the next developer will repair them.

## Old hashes

Some portals still ask for SHA-1 in the sign-in request. Do that only for exactly this request, and never offer it for documents. When you check such a signature, call the trust *unconfirmed*, even when the numbers fit.

## Checking: three separate questions

![Layout of a signed PDF. The covered ranges must start at the first byte, leave out exactly the signature's own hole, and end at the end of the file.](/img/developers/pdf-layout.svg)

Never answer with only "valid" or "invalid". Answer three questions, and show the answers.

| Question | How |
| --- | --- |
| Is the content unchanged? | Hash the covered bytes and compare |
| Did this key sign it? | Check the RSA signature with the certificate |
| Do I know who stands behind the certificate? | Follow the chain to a root that is built in |

And say what you did **not** check. This validator works offline. It does not ask whether a certificate was revoked, and it does not verify the timestamp server's own signature.

### Attacks to test for

- **The appended page.** Somebody adds content after signing. The two ranges still have the right hash. So also check that the last range ends at the end of the file.
- **The large gap.** The space between the ranges has more than the signature. So the gap must be exactly this signature's own `/Contents`.
- **The fake signature.** Text in a comment looks like a signature. Only follow fields that the form really names.
- **The other file.** An XML names a file that is not there. Say "missing", not "changed".

## Check yourself

- Change one byte in ten different places of a signed file. Is every change found?
- Sign a file twice, then check it. Do both signatures count, and is the first one marked as covering an earlier version?
- Does a file from the vendor's program verify in yours, and yours in the vendor's?

## In the repository

`Formats/XAdES.swift`, `Formats/XMLSignatureValidator.swift`, `Formats/Validation.swift`, and the same names in Kotlin and C#. The differences between the three validators are in [`docs/05-offline-validation.md`](https://github.com/xfreebird/smartcard/blob/main/docs/05-offline-validation.md).

**Next:** [7. Websites](websites.md)

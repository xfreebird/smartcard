---
title: "5. A signed PDF"
description: Extend a PDF without breaking it, build the CMS signature, add a timestamp, and check the result with OpenSSL.
sidebar_label: 5. A signed PDF
---

import ProtocolPlayer from '@site/src/components/ProtocolPlayer';

# 5. A signed PDF

**Goal:** a file that the government portal, Adobe Reader and OpenSSL all call signed. The format is called PAdES.

## The idea: a hole

A signature inside a file cannot cover itself. So you leave a hole, sign everything around it, and put the signature into the hole.

<ProtocolPlayer name="pdf" />

![The original file stays. The update adds the signature dictionary with the hole, the field, the catalog and a new cross-reference table. ByteRange names the two covered parts.](/img/developers/pdf-layout.svg)

## Step 1: read the PDF

Before you can add something, you must find the catalog, the pages, the form and earlier signatures. Real files are messy: the table of objects can be plain text or a compressed stream, and objects can hide inside other objects.

Refuse a file that is encrypted or unreadable, **before the PIN**. And do not believe numbers in a file. A PDF can claim an object of four gigabytes. Set limits before you calculate or reserve memory.

## Step 2: append the update

Never rewrite a PDF. Append. You need:

| Object | Says |
| --- | --- |
| Signature dictionary | "Here is a signature", with `/ByteRange`, `/Contents` and the time |
| Field with a widget | "It belongs to this page" (and shows the stamp, if there is one) |
| Form and catalog, new versions | "This document has a signature field" |
| Cross-reference and trailer | Where the new objects are, and where the old table was |

Write the `/ByteRange` numbers with a fixed width and fill `/Contents` with zeros. Then nothing moves when you write the real values.

A second signer appends again. The new field gets the next free name (`Signature2`), and the first signature still covers its part of the file.

## Step 3: what the card really signs

The card does not sign the hash of the PDF. It signs the hash of the **signed attributes**, and these contain the hash of the PDF.

![The CMS tree: SignedData with certificates and one SignerInfo. Its signed attributes have type, time, document digest and certificate digest. The timestamp is an unsigned attribute.](/img/developers/cms-tree.svg)

Two mistakes cost us weeks, so read them twice:

1. In the file the attributes start with the byte `A0`. For the hash you must replace it with `31`. The standard says so in one sentence.
2. `signingCertificateV2` needs every level of its nesting. With one level missing, the portal did not say "wrong nesting". It said that the document has no signatures.

## Step 4: the timestamp

The signer's clock is only a claim. A timestamp server gives proof.

- Send the SHA-256 of the **signature**, not of the document.
- Use plain HTTP and the exact path with its last slash. The answer is signed, so HTTP does not weaken it.
- The request is 59 bytes. [Networking](../networking.md#the-timestamp-request-byte-by-byte) explains each one.
- Put the token into the *unsigned* attributes. It did not exist when the card signed.
- If the server does not answer, write **no file**. Say that the PIN was right. The next try needs a new approval.

:::note Apple's helpful network library
`URLSession` changes this address to HTTPS, where the server hangs up. The project has a small HTTP client of its own for these requests.
:::

## Step 5: check it with somebody else's code

Your own validator shares your misunderstandings. Take the file apart with [open_signature.py](https://esemnbun.md/downloads/developers/open_signature.py) and give the parts to OpenSSL.

```sh
python3 open_signature.py signed.pdf
openssl cms -verify -binary -inform DER -in signature.der \
  -content covered.bin -noverify -out checked.bin
```

It must say `CMS Verification successful`. Change one byte of `covered.bin` and it must fail. `-noverify` only means that the certificate chain is not checked here.

## The visible stamp

A stamp is a picture. It proves nothing, but people expect it. It is drawn by the same widget that belongs to the signature, so it cannot be moved without breaking the signature. The three cores must draw exactly the same bytes, which `spec/pdf/stamp-vectors.json` checks.

## What goes wrong

| You see | Look at |
| --- | --- |
| "The document contains no signatures" | Nesting of the certificate attribute, form in the catalog |
| "The document was changed" | The fourth number of ByteRange is a length, not a position |
| Works for one file, fails for another | Compressed object tables. Test with many producers |
| The second signature takes 40 seconds | A text search that runs over 37,960 zeros again and again |
| OpenSSL fails, others are happy | `-binary` is missing, so OpenSSL changed the line ends |

## In the repository

`Formats/PDFStructure.swift`, `Formats/Signing.swift`, `Network/TrustServices.swift`, `spec/pdf/visible-signature.md`, and 44 test files in `spec/pdf/corpus/manifest.json`. More detail: [Formats and integrations](../formats-and-bridge.md).

**Next:** [6. Signed XML, and checking](xml-and-checking.md)

---
title: "4. Certificate, PIN, signature"
description: Read the certificate, check that it is the chosen card, send the PIN once and get an RSA signature from the chip.
sidebar_label: 4. Certificate, PIN, signature
---

# 4. Certificate, PIN, signature

**Goal:** 32 bytes of hash go in, 512 bytes of signature come out, and no PIN attempt is wasted.

## Read the certificate

The certificate is public. It says "this public key belongs to this person". It is in file `0001` of the signing application, and no PIN protects it.

1. SELECT the signing application, then the file.
2. Read 128 bytes at a time. The offset is in P1 and P2.
3. Stop when the certificate is complete. Its first four bytes say how long it is: `30 82` and a two-byte length.

Do not trust a fixed length. Our first version stopped at 1263 bytes, which is only the inner part. The certificate was cut and looked almost right. The whole one had 1799 bytes.

Show the person the name, the issuer and the date. Keep the **SHA-256 of the whole certificate**. It is the card's fingerprint from now on.

## The order of the dangerous part

```text
authenticate            chapter 3
read the certificate    from the chip, now
compare                 same SHA-256 as the one the person chose?
VERIFY                  PIN, one time
choose the key          MANAGE SECURITY ENVIRONMENT
sign                    INTERNAL AUTHENTICATE
```

Comparing and sending the PIN belong in **one function**. If they are two, somebody will one day call only the second.

## Send the PIN

`00 20 00 03`, then the PIN, inside the protected session. `03` is the number of the main PIN on this card. The answer decides everything:

![States of a PIN attempt: success, wrong PIN, blocked, or no clear answer. After an unknown result the program stops and never sends the PIN again by itself.](/img/developers/pin-outcomes.svg)

- `90 00`: go on.
- `63 Cx`: wrong. The last digit is the number of attempts left. Stop and say it.
- `69 83`: blocked. Explain the unblocking code (PUK) and who can help.
- **Nothing, or anything else: unknown.** Do not guess.

Wipe the PIN from memory as soon as it is sent, as well as your language allows.

## Sign

The chip does not want the document. It wants a **DigestInfo**: a short label that says "SHA-256", and the 32-byte hash.

```python
label = bytes.fromhex("3031300D060960864801650304020105000420")
digest_info = label + hashlib.sha256(data).digest()      # 51 bytes
```

The chip adds the padding of RSA itself, uses the private key and returns the signature. For the identity card that is 512 bytes (RSA-4096). USB tokens usually return 256 (RSA-2048).

**Check it at once** with the public key from the certificate. This takes a millisecond. It catches a wrong key, a cut answer and a broken driver before a bad document leaves the program.

## Saved PINs

People ask for this, so offer it, but do it properly:

- keep the PIN in the system's protected store (Keychain, Keystore, DPAPI, Secret Service), behind the fingerprint or the device password;
- file it under the certificate's fingerprint, never under a reader name;
- delete it after the first wrong PIN and after an unknown result;
- a saved PIN is **not a permission**. Every request still needs a yes.

## Changing a PIN

This looks like a small feature and is the most dangerous one. The identity card has three PIN objects that belong together. If you change one and stop, the card is in a mixed state. The project changes them in the vendor's order, checks each one, and says exactly what happened if a step fails. Read [`docs/integration/pin-change.md`](https://github.com/xfreebird/smartcard/blob/main/docs/integration/pin-change.md) before you even think about it.

## Check yourself

- Swap the card between choosing and signing. Does the program stop **before** the PIN?
- Pull the card out right after VERIFY. Does it say "unknown"?
- Search the code for a loop around VERIFY. There must be none.

## In the repository

`CosmoXCard.prepareForSigning`, `Services/SigningService.swift`, `Card/PINManagement.swift`, `Shared/Services/PinVault.swift`.

**Next:** [5. A signed PDF](signed-pdf.md)

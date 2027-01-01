---
title: "3. Open a protected session"
description: Mutual authentication, key derivation and secure messaging with a small Python implementation and a worked example you can check byte by byte.
sidebar_label: 3. A protected session
---

import ProtocolPlayer from '@site/src/components/ProtocolPlayer';

# 3. Open a protected session

**Goal:** both sides prove that they know a secret. After that, everything between your code and the chip is encrypted and sealed.

This is the hardest chapter. When it works, the rest is mostly careful reading.

## Why the card insists

Anybody can build a reader that listens. So the chip does not give the signature function to a stranger. First both sides show that they know a key, then they agree on new keys for this one session.

<ProtocolPlayer name="mutual-auth" />

[Open the full sequence as a picture](https://esemnbun.md/img/developers/seq-mutual-auth.svg)

## Where the keys come from

![Seed, serial number, class key and a constant give the two card keys. They protect the exchange. The two key halves give the session keys and the random values give the counter.](/img/developers/key-ladder.svg)

Follow the picture from the top:

1. The chip has a **serial number** and a **seed** in two small files. Everybody can read them.
2. The **class key** is the shared secret. With it you compute the two keys of *this* card.
3. You exchange random numbers and two halves of a new key, protected with those keys.
4. The two halves together give the **session keys**. When the power goes off, they are worthless.

Two details that cost us days: the file `D003` has **18** bytes, and the serial number is what follows the first two. And between GET CHALLENGE and the answer you may not send anything else.

## Wrapping a command

From now on each command goes into an envelope. The chip has the same keys and the same counter, so it can open it, and it notices any change.

<ProtocolPlayer name="secure-messaging" />

The same command in one picture, with real numbers:

![A plain SELECT command is padded, encrypted, sealed with a CMAC and packed into tags 87, 97 and 8E.](/img/developers/secure-message.svg)

## Build it: about 40 lines

Download [secure_messaging.py](https://esemnbun.md/downloads/developers/secure_messaging.py). It is the complete channel, small enough to read in one go. This is its heart:

```python
def wrap(self, cla, ins, p1, p2, data=b"", le=None):
    counter = self.step()
    header = bytes([cla | 0x0C, ins, p1, p2])
    body = b""
    if data:
        iv = aes(self.enc, modes.ECB(), counter)
        hidden = aes(self.enc, modes.CBC(iv), pad(data))
        body += tlv(0x87, b"\x01" + hidden) if ins % 2 == 0 else tlv(0x85, hidden)
    if le is not None:
        body += tlv(0x97, bytes([le]))
    body += tlv(0x8E, self.seal(counter + pad(header) + body))
```

Run it. With the made-up keys `00 01 … 1F` and `20 21 … 3F` and a counter of zero it must print:

```text
0C A4 00 0C 20 87 11 01 B0 E2 3C 32 BF 8A AB 4B 57 A3 0F EC 5B D2 B9 8E 97 01 00 8E 08 C0 67 17 65 4D 1C FD 84 00
```

Get the same line from your own code before you go on. Then add the other direction, `unwrap`. Its order is important: **check the seal first**, then decrypt, then remove the padding once.

:::tip Golden bytes
The project keeps such examples in `spec/vectors/card-crypto.json`. All three cores must produce exactly those bytes, and so does the Python file. When you port to another language, this file is your best friend.
:::

## When the card is confused

A reader keeps the chip under power. If another program left it in the middle of something, authentication can fail with `69 85`, `69 88` or a wrong seal.

The cure is one power cycle and one more try. **Only once, only before a PIN was sent**, and never for a `63 xx`, which means that the chip counted a failed proof. A loop at this place can lock the card for good.

## What goes wrong

| You see | Look at |
| --- | --- |
| `69 88` on the second command | The counter. It moves for the answer too, even when the answer is only a status |
| `69 88` on the first command | The header in the seal must be padded alone, before the tags follow |
| Answers are cut short | The final `00` of the wrapped command is missing. This card needs it always |
| The last bytes of a file disappear | The padding was removed twice |
| It crashes only sometimes | A slice that keeps its old index. In Swift, copy it into a new `Data` |

## Check yourself

- Change one bit of an answer. Does your code refuse it before it decrypts?
- Send a bare `90 00` inside a protected session. Is it refused?
- Does the log contain a key or a random value? It must not.

## In the repository

`Card/SecureChannel.swift`, `Card/Card.swift`, `CosmoXCard.kt`, `CosmoXCard.cs`, `spec/vectors/card-crypto.json`. More detail: [Card protocol](../card-protocol.md).

**Next:** [4. Certificate, PIN, signature](certificate-pin-signature.md)

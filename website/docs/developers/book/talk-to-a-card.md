---
title: "2. Talk to a card"
description: PC/SC, the answer to reset, APDU commands, status words and the traps of real readers, with a first program of ten lines.
sidebar_label: 2. Talk to a card
---

import ProtocolPlayer from '@site/src/components/ProtocolPlayer';

# 2. Talk to a card

**Goal:** a program that finds the reader, says hello to the card and understands the answer.

## Three layers under your code

Your code never speaks USB. It hands bytes to **PC/SC**, a service that every desktop system has. PC/SC talks to the reader with a USB protocol called **CCID**. The reader talks to the chip with a very old protocol called **T=1** (or the even older T=0).

<ProtocolPlayer name="apdu" />

On macOS, Linux and Windows you get the two lower layers for free. Android has no PC/SC, so there you write CCID and T=1 yourself. [Reader protocol](../reader-protocol.md) shows that work byte by byte.

## The first program

```python
from smartcard.System import readers

reader = readers()[0]
card = reader.createConnection()
card.connect()
print(reader, bytes(card.getATR()).hex(" ").upper())

data, sw1, sw2 = card.transmit([0x00, 0xA4, 0x00, 0x0C, 0x02, 0x3F, 0x00, 0x00])
print(f"{sw1:02X} {sw2:02X}")
```

Install it with `python -m pip install pyscard`. The first line it prints is the **answer to reset** (ATR): the card introduces itself when it gets power. The second should be `90 00`: success.

## Commands and answers

A command to a card is an **APDU**. An answer has data and always two status bytes.

![Fields of a command: CLA, INS, P1, P2, Lc, data and Le. The answer has data and two status bytes. A table explains the most important status words.](/img/developers/apdu-anatomy.svg)

You need only a handful of commands for the whole project:

| Command | Bytes start with | Does |
| --- | --- | --- |
| SELECT | `00 A4` | Opens an application or a file |
| READ BINARY | `00 B0` | Reads from the open file |
| GET CHALLENGE | `00 84` | Asks for random bytes |
| EXTERNAL AUTHENTICATE | `00 82` | Proves who we are |
| MANAGE SECURITY ENVIRONMENT | `00 22` | Chooses a key for the next step |
| VERIFY | `00 20` | Checks a PIN |
| INTERNAL AUTHENTICATE | `00 88` | Signs with the private key |
| GET RESPONSE | `00 C0` | Fetches the rest of a long answer |

A chip is a small file system. The root is the **master file**, `3F 00`. Applications have long names called AIDs, and files have two-byte numbers. SELECT walks through them like `cd`.

## Build it: a transport with one job

Hide PC/SC behind the smallest possible interface.

```text
interface Transport
    transmit(command) -> answer        # includes the two status bytes
    exclusive(work)                    # nobody else uses the card meanwhile
    powerCycle()                       # switch the chip off and on
```

Everything above this line can now be tested without a reader. Put these details inside the transport, once:

- **Long answers.** While the status is `61 xx`, send GET RESPONSE and join the parts. Stop after a sensible number of rounds.
- **Exclusive use.** Two programs that mix commands destroy a protected session. Hold a PC/SC transaction while you need the card alone.
- **Sizes.** Check that an answer has at least two bytes before you cut off the status.

## Who is in the reader?

Decide from the ATR **before you send anything**. A USB token is a card and a reader in one case. It needs another driver, and a command meant for an identity card can cost it an attempt.

![The ATR chooses the driver: unknown to the token table means identity card, known tokens get their own driver, an unknown token profile stops.](/img/developers/driver-choice.svg)

## What goes wrong

| You see | It is | Do |
| --- | --- | --- |
| No readers in the list | The service is off or the driver is missing | On Linux start `pcscd`. Check the cable with the system's own tool |
| `69 85` or `69 88` on the first command | An old session is still open in the chip | Switch the power off and on once, then start again |
| It works alone, fails with the vendor's app open | Two programs share the card | Take the transaction, or close the other program |
| Windows resets the card after five seconds | A transaction was idle for too long | Never hold one while you wait for a person or the network |
| Random numbers instead of handles on macOS | PC/SC types have 32 bits there and 64 on Linux | Include the real system header. Never copy the types |

## Check yourself

- Take the card out while the program runs. Do you get a clear message instead of a crash?
- Write a fake transport that returns prepared answers. Can your program run without a reader?

## In the repository

`Card/Transport.swift`, `Sources/CPCSC`, `Card/TokenRecognition.swift`, `android/transport-usb`, `spec/tokens/token-families.json`.

**Next:** [3. Open a protected session](protected-session.md)

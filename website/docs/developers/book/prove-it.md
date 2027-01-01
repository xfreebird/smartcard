---
title: "10. Prove it"
description: Golden bytes, a simulated card with a real key, independent verifiers, and honest words about what a test shows.
sidebar_label: 10. Prove it
---

# 10. Prove it

**Goal:** you can change any line and know within a minute whether signing still works, without a card.

![Six kinds of evidence, from golden bytes to the portal. A higher step never replaces a lower one.](/img/developers/evidence-ladder.svg)

## Golden bytes

A golden file has inputs and the exact output. `spec/vectors/card-crypto.json` says: with this key and this counter, this command becomes these bytes.

- Take them from a source that is not your own code: a standard, a recording, another program.
- Use made-up keys and names, so that the file can be public.
- Run all languages against the same file.

## A card made of software

The best tool in the project is a **simulated card**. It is a class with one method: a command goes in, an answer comes out. Inside, it is a strict little chip:

- it has its own keys and its own counter and refuses a wrong seal;
- it counts wrong PINs and blocks;
- it signs with a real RSA test key, so the signed PDF really verifies.

Make it **strict**. A friendly simulator that says yes to everything hides mistakes. When the real card surprises you, first teach the simulator the same behaviour. Watch your test fail. Then repair the code.

With it you can test what you must never try on a real card:

```text
wrong PIN                     -> exactly one VERIFY was sent
card swapped                  -> no VERIFY was sent
connection lost after VERIFY  -> "unknown", no second VERIFY
stuck session                 -> one power cycle, not two
```

Count the commands, not only the results. "It failed correctly" is not enough if it sent the PIN twice.

## Somebody else's eyes

After any change to a format, let other programs read the result:

| Program | Checks |
| --- | --- |
| OpenSSL | The CMS signature and the timestamp |
| qpdf, pypdf | The structure of the PDF |
| A PDF viewer | That people can open it |
| The vendor's libraries | What the portal will think |
| The JDK's XML signature | The XML |

Do not forget the opposite test: change one byte, and everybody must refuse.

## Screens without a card

Debug builds have made-up cards: `MSIGN_DEMO_CARDS=2` starts the app with two people who do not exist. Every screen, every language, light and dark, can be tested and photographed that way. Release builds ignore it.

## The real card

At some point the owner of a card puts it into a reader. Prepare it like a small experiment: one document, one device, one PIN, typed by the owner. Decide before what you want to learn. Write down the system, the reader, the card and the result, and nothing personal.

:::tip Use exact words
"Tested with the simulator", "tested with a real card on Windows 11" and "the portal accepted it" are three different sentences. The [devices page](/devices/) is built on that difference.
:::

## Run the project's tests

```sh
(cd swift/MoldSignKit && swift test)
(cd android && ./gradlew :core:test :transport-usb:testDebugUnitTest)
(cd windows && dotnet test MoldSign.Portable.slnf)
scripts/test-offline-macos.sh        # the same, with the network closed
```

The last one found tests that secretly needed the internet. More: [Testing and automation](../testing.md).

**Next:** [11. Ship it](ship-it.md)

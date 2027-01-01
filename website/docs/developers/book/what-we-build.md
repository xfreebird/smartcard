---
title: "1. What we build"
description: The whole system on one page, the rules that never change, what you need to start, and the path through the developer book.
sidebar_label: 1. What we build
---

import ProtocolPlayer from '@site/src/components/ProtocolPlayer';

# 1. What we build

This book shows how one developer could build eSemnBun by hand, and how to keep it working for years. It starts with a card in a reader and ends with apps in five stores.

You do not need to know smart cards. You need one programming language, some patience with bytes, and the habit of testing before you touch a real card.

![The twelve chapters in four parts: understand, sign, connect, keep it alive.](/img/developers/book-map.svg)

## The problem in one minute

A Moldovan identity card has a chip. In the chip is a **private key** that nobody can copy out, not even the owner. The chip signs a small piece of data when it gets the right PIN.

Everything else is our work:

- find the reader and talk to the chip;
- prove to the chip that we may talk to it;
- turn a PDF into the small piece of data, and the signature back into a PDF;
- let websites, scripts and AI agents ask for a signature, without letting them sign on their own.

There is no server of ours. Everything happens on the person's own device.

## The components

![Component diagram: five kinds of callers enter through screens, commands, the browser bridge, the MCP listener or file intake. All reach one signing service, which uses document builders, key drivers and a trust services client.](/img/developers/components.svg)

Three things in this picture matter more than the rest:

1. **There is one signing service.** Every door leads to it. If a check is there, nobody can go around it.
2. **Documents and cards do not know each other.** The document builder asks for "a signature of these 51 bytes". It does not care whether a card, a USB token or a phone made it.
3. **Transport is at the bottom.** A driver sends commands through "something that can send commands". So the same driver works with a USB reader, NFC, or a simulator in a test.

## One signature from start to finish

Press play, or step through at your own speed. You will build every step of this in the next chapters.

<ProtocolPlayer name="sign" />

## Five rules that never change

Write these down before the first line of code. A mistake here costs a person a blocked card and a day in an office.

| Rule | Why |
| --- | --- |
| Send a PIN once per request, never again by yourself | A few wrong attempts block the card |
| Compare the card in the reader with the chosen one just before the PIN | People swap cards while a window is open |
| No clear answer means *unknown*, not *failed* | The card may have signed, or counted a wrong attempt |
| Never write a PIN, a key or card data to a log, a file or a command line | Logs are copied, shared and kept |
| Never change the original document | The person must be able to compare |

## What you need

| Thing | For |
| --- | --- |
| A computer with macOS, Linux or Windows | Everything until chapter 8 |
| Python 3 with `cryptography` and `pyscard` | The small examples in this book |
| A PC/SC card reader | Chapter 2 and later. The project's own tests used a bit4id miniLector EVO |
| Your own card | Reading only, until your simulator passes every test |
| Swift, Kotlin or C# | The real thing. Pick one first and port later |

:::warning Your card is not a test tool
Reading the card without a PIN is harmless. Failed authentications and wrong PINs are not: the chip counts them. Write a simulated card first (chapter 10). Use the real one only for code that already passes.
:::

## What this book leaves out

The handbook explains the methods with keys that we made up. It does not print the card vendor's class key, real serial numbers, or recordings of real sessions. Chapter 12 explains how such facts were found, and how you find them again when something changes.

## How to read the source next to the book

| Folder | What is inside |
| --- | --- |
| `swift/MoldSignKit` | The first core. Used by the Apple apps, the Linux app and the command line on both |
| `android/core`, `windows/src/MoldSign.Core` | The same core in Kotlin and in C# |
| `spec` | The contracts: bytes and rules that all three must follow |
| `apple`, `android/app`, `windows/src`, `linux` | The apps around the cores |
| `docs` | Notes with every detail, including mistakes |

Each chapter ends with **In the repository**, a short list of the files that do the same thing for real.

**Next:** [2. Talk to a card](talk-to-a-card.md)

---
title: "12. Maintain it"
description: What will break, how to find the broken layer, how to learn a changed protocol again, and a calendar for one maintainer.
sidebar_label: 12. Maintain it
---

# 12. Maintain it

**Goal:** something breaks on a Tuesday evening, and you know where to look.

The card, the portal, the browsers and the systems belong to other people. They change without asking you. Good maintenance is mostly noticing early and changing little.

![Six symptoms with the place to look and what usually changes, followed by five steps: reproduce, fix the contract, fix three cores, check outside, write it down.](/img/developers/maintenance.svg)

## Find the layer first

Do not start with the code that you changed last. Go from the outside to the inside and stop at the first "no":

1. Does the system see the reader? `esemnbun readers`
2. Can the certificate be read? `esemnbun cert`. No PIN is needed. If this works, transport and protected session are fine.
3. Can a local PDF be signed? Then card, PIN and timestamp are fine, and the problem is the website part.
4. Does the bridge answer? Open `https://localhost.cts.md:18443/certificates` in a browser. Any answer, also a refusal, means that name, port and certificate work.
5. Does it fail for one person only? Ask for the diagnostic log.

The [diagnostic log](https://github.com/xfreebird/smartcard/blob/main/spec/diagnostics.md) has numbers and code words, no names and no documents. People can send it without fear. Keep it that way: never add a free text field.

## When a protocol changes

A new card generation or a new portal can make old knowledge wrong. This is how the project learned the protocol, and how you can learn it again. Do it with your own card and software that you installed yourself, and check what the law where you live allows.

| Step | How |
| --- | --- |
| 1. Record | Put a small library between the vendor's program and PC/SC. It writes down each command while you sign one test document |
| 2. Compare | Put the recording next to your own commands. Find the **first** difference. Ignore the rest for now |
| 3. Explain | Look it up in the standard (IAS/ECC, ISO 7816). A byte that you cannot explain is a risk |
| 4. Read | If the bytes are encrypted, the vendor's program shows the order of steps |
| 5. Prove | Turn it into a golden file with made-up keys, and teach the simulated card |
| 6. Port | Change the three cores until all of them agree with the file |

For documents it is easier. Sign the same file with the vendor's program and with yours, and compare byte by byte. Everything after the length of the original is the signature update.

:::danger Recordings are private
A recording of a real session contains names, certificates and material that others could use. Keep it in an ignored folder on an encrypted disk. Never put it into an issue, a chat or a public repository. Publish only what you rebuilt with made-up data.
:::

## Repair in this order

1. **Reproduce** it in a test. If you cannot, you are guessing.
2. **Change the contract** in `spec`, if the rule itself was wrong.
3. **Change all cores.** A fix in one language is a new bug in the other two.
4. **Ask an independent program**, and the owner of a card if hardware is involved.
5. **Write down why.** The next person will find the line strange and want to remove it.

## A calendar for one person

| When | What |
| --- | --- |
| Every week | Look at reports and failed builds. Read security messages for your libraries |
| Every month | Update libraries. Sign one document on the real portal |
| Every three months | Try the beta versions of the systems. Check that a build from an empty computer still works |
| Every year | Renew the Apple membership, certificates and profiles. Raise the Android target version |
| With an alarm, months before | End date of the `localhost.cts.md` certificate, of code signing certificates, and of the built-in chain certificates |
| Before every release | The five rules of chapter 1. Has somebody added a retry? |

## Decide what not to support

Each device, system and format costs time for as long as the project lives. Say "not supported" clearly and early. A device that works "maybe" gives you more mail than one that is refused with a good sentence. When you drop something, announce it one version earlier.

## Leave it for the next person

- One file says what is planned, done and decided. In the project it is `PLAN.md`, and it changes together with the code.
- Rules for people and coding agents are in `AGENTS.md`. Anything that you explain twice belongs there.
- Traps are written where people fall into them: next to the line, with the reason.
- Somebody else can release. Try it: let them do it once while you only watch.

## The end, and the beginning

You have seen every part: bytes on a cable, a session, a signature, a document, a bridge, an app, a release. None of them is magic, and each is small enough for an afternoon of reading.

Good next steps: [build and run the project](../build-and-run.md), pick a small task from [`PLAN.md`](https://github.com/xfreebird/smartcard/blob/main/PLAN.md), or read [the agent reference](../agents.md) if a coding agent helps you.

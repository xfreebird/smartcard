---
title: "8. Tokens, NFC and phones"
description: Add USB tokens without the maker's software, read the card over NFC, and use a phone as the reader of a computer.
sidebar_label: 8. Tokens, NFC, phones
---

import ProtocolPlayer from '@site/src/components/ProtocolPlayer';

# 8. Tokens, NFC and phones

**Goal:** the same document code works with every way to reach a private key.

If chapter 2 went well, this is only new drivers and new transports. The document builder does not change at all.

## USB tokens

A token looks like a memory stick. Inside are a reader and a chip. PC/SC shows it like any other reader, so you do not need the maker's driver on a modern system.

What changes is the language of the chip. Two families are built in.

### FEITIAN ePass2003

<ProtocolPlayer name="epass2003" />

This token has a clever login: the PIN never crosses the cable. The token sends a random number, and you answer with that number encrypted by a key made from the PIN.

### SafeNet eToken Fusion (IDPrime)

<ProtocolPlayer name="idprime" />

This token is simpler and more delicate. It has no protected session here, so the **PIN crosses the USB cable in clear form**. That is acceptable inside one computer and nowhere else. The driver refuses any transport that is not a local reader.

### Rules for tokens

- **Log out.** A token remembers the login as long as it has power. End every session with a power-off, also after an error.
- **Do not invent numbers.** ePass2003 does not say how many attempts are left. Neither should you.
- **A new model is an unknown device**, even in a familiar case. Read its ATR, add a profile and a simulator, then try it.
- **The maker's library is the last choice.** It can load only on a desktop, and it can show windows of its own. Offer it for models that you cannot speak to, and leave it off by default.

[Which devices work, with and without extra software](/devices/)

## NFC

A phone can read the same identity card through the air. The commands stay the same. What changes is time: the person holds a card against a phone and the hand moves.

- Ask for the PIN **first**, then start the scan. Nobody can type and hold a card.
- Do everything in one touch: read, compare, sign, all documents.
- If the connection breaks after the PIN was sent, the result is unknown. Do not scan again by yourself.
- Show success only when the last command is done.

The sequences for [Android](https://esemnbun.md/img/developers/nfc-android-sequence.svg) and [iPhone](https://esemnbun.md/img/developers/nfc-ios-sequence.svg) are different in the details of the system.

## The phone as the reader of a computer

A laptop has no reader, but the phone next to it has NFC. The computer builds the document and sends 51 bytes to the phone. The phone asks its owner, signs, and sends the signature back.

### First they have to trust each other

<ProtocolPlayer name="pairing" />

Why both a QR code and digits? The **code** tells the phone which computer it talks to. The **digits** prove that the person with the phone also sees that computer's screen. A photo of the code alone is not enough.

### Then every signature is one message

<ProtocolPlayer name="phone" />

Bluetooth's own pairing is not used. Our encryption is above it, so Bluetooth is only a pipe. **The PIN stays on the phone.** The protocol has no message that could carry it, and that is the best kind of guarantee.

If the link breaks while the phone is signing, do not send the request again. The card may have signed already.

## Check yourself

- Connect a token that is not in your table. Is no command sent?
- End the program with an error after the token login. Is the token logged out?
- Record the messages between computer and phone in a test. Does any of them contain the PIN?

## In the repository

`Card/EPass2003Card.swift`, `Card/IDPrimeCard.swift`, `apple/Apps/iOS/Services/NFCSigningSession.swift`, `android/app/…/nfc`, `PhoneSigner/`, `spec/phone-signer.md`, `spec/tokens/token-families.json`.

**Next:** [9. Apps, scripts and agents](apps-scripts-agents.md)

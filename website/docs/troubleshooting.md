---
title: Troubleshooting
sidebar_position: 4
---
# When something does not work

## Sign over NFC

If NFC stops, check whether a signed file already exists before trying again. Keep the card still against the antenna for the whole batch. On Android, check that NFC is on. A compatible USB reader is an alternative. [Sign with NFC](./nfc.md) lists each message and what to do.

## Reader or card is missing

Reconnect the reader, check the adapter and reinsert the card. Try a direct connection rather than a hub. Confirm the operating system recognizes your reader. Desktop apps may offer a configurable insertion helper.

If a token does not appear, check that **USB tokens** is on in the settings and that your model is on the list of [supported devices](/devices/). The device report under **Diagnostics** shows whether the reader or token responds. It does not ask for a PIN.

## The photo is missing

Open **Cards and devices** in Settings and choose a saved card to view its signing certificate, save an existing PIN or add a photo. To read a photo, scan the three lines on the back, check the values against the front, then read the chip and save the result. This step uses the printed document expiry and needs no signing PIN.

Check the document number including its letters, your birth date and the expiry printed on the card. A saved photo without a signing certificate can be linked by reading that same card again. If you remove a card, its saved PIN and photo are removed too. Your signed documents stay in place.

## Incorrect PIN

Stop and check which card is selected. Do not repeatedly guess: the card can lock after incorrect attempts. A blocked card requires help from the official card provider.

## Browser connection is unavailable

Another signing application may already own the local connection port. Close the competing app, then reconnect using eSemnBun's browser settings. If the browser requests local-network permission, review it for the site you intend to use.

## Report a problem

Include your app and OS versions, reader model, and steps to reproduce. Use fictional documents for examples. Do not attach PINs, identity-card photographs, private keys or confidential files. Visit [Support](/support).

---
title: "Fix a problem — Android phone"
sidebar_label: "Fix a problem"
sidebar_position: 13
description: "Quick answers for the reader, the card, the PIN and failed signatures."
pagination_prev: "platforms/android/preferences"
pagination_next: null
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Fix a problem

Quick answers for the reader, the card, the PIN and failed signatures.

## Card, reader and token
| What you see | What to do |
| --- | --- |
| The reader does not appear | Unplug it and plug it into another USB port, without a hub. |
| The card is not read | Take it out, wait a few seconds and put it back with the chip facing in. |
| NFC does not read the card | Take off the phone case, hold the card flat and slowly move it until the phone reacts. Then keep it still. |
| The token does not appear | See [Sign with a USB token](./usb-tokens.md). |
| Another name appears | Choose the right card before you enter the PIN. |

## PIN
| What you see | What to do |
| --- | --- |
| Wrong PIN | Stop and make sure you use the signing PIN. Three wrong attempts block an identity card. |
| The PIN is blocked | Only the issuer can unblock it. See [Forgot the PIN](./pin.md). |

## Signing
| What you see | What to do |
| --- | --- |
| The time stamp service does not answer | Check the internet connection and sign again. Nothing is wrong with your card. |
| A PDF cannot be signed | It may be damaged or protected with a password. Ask for another copy. |
| Some documents failed | The others are signed. Add only the failed ones again. |

<GuideScreenshot src="/img/guide/android-phone/en/sign-failure.png" alt="Signing" steps={[]} />

## Websites
See [Log in and sign on websites](./browser.md).

## Ask for help
Write to us from the [support page](/support/). Say which device, reader and version of the app you have and what you did. **Never send your PIN or private documents.**

---
title: "Semnează un document — iPhone"
sidebar_label: "Semnează un document"
sidebar_position: 2
description: "Semnează pas cu pas un PDF sau alt fișier, cu cardul sau cu tokenul."
pagination_prev: "platforms/ios/setup"
pagination_next: "platforms/ios/usb-tokens"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Semnează un document

Semnează pas cu pas un PDF sau alt fișier, cu cardul sau cu tokenul.

<div className="guide-needs">

**Ai nevoie de**

- Cardul sau tokenul, [conectat](./setup.md)
- PIN-ul de semnare
- Conexiune la internet, pentru marca temporală

</div>

Primești o copie nouă, semnată. Originalul rămâne neschimbat.

## Adaugă documentul

<GuideScreenshot src="/img/guide/iphone/ro/sign.png" alt="Adaugă documentul" steps={[{"text": "Verifică dacă este cardul cu care vrei să semnezi."}, {"text": "Alege fișierele. Poți adăuga mai multe și le semnezi împreună."}, {"text": "Verifică numele fiecărui document."}, {"text": "Apasă **Semnează**."}]} />

Poți și să deschizi un fișier în altă aplicație și să-l trimiți către eSemnBun.

## Introdu PIN-ul

<GuideScreenshot src="/img/guide/iphone/ro/pin.png" alt="Introdu PIN-ul" steps={[{"text": "Verifică încă o dată documentul."}, {"text": "Introdu PIN-ul de semnare. Nu este parola dispozitivului."}, {"text": "Apasă **Semnează**."}]} />

Cu **NFC**, lipește cardul de telefon când ți se cere și ține-l nemișcat până se termină citirea. O singură citire semnează toate documentele.
> **Oprește-te după un PIN greșit.** Trei încercări greșite la rând blochează cardul. Aplicația nu încearcă niciodată din nou singură.

## Ia documentul semnat

<GuideScreenshot src="/img/guide/iphone/ro/success.png" alt="Ia documentul semnat" steps={[{"text": "Aceasta este copia semnată. Numele ei se termină cu **-semnat**."}, {"text": "De aici o deschizi, o salvezi sau o trimiți. O găsești și mai târziu în Documente."}]} />

## Ce fișiere pot semna?
| Adaugi | Primești | Ce trimiți |
| --- | --- | --- |
| Un PDF | Un PDF cu semnătura în interior | Doar PDF-ul semnat |
| Orice alt fișier | Un fișier separat cu semnătura (.xml) | Fișierul .xml **și** originalul |

Păstrează formatul propus, dacă destinatarul nu cere altul. Dacă vrei un semn vizibil pe pagină, vezi [Adaugă o ștampilă](./stamp.md).

## A semnat deja altcineva?
Înainte să semnezi, eSemnBun arată cine a semnat deja PDF-ul. Semnătura ta se adaugă lângă celelalte, iar ele rămân valabile.

1. Persoanele care au semnat înaintea ta. Deschide un nume ca să vezi detaliile.

---
title: "Semnează un document — iPhone"
sidebar_label: "Semnează un document"
sidebar_position: 2
description: "Semnează pas cu pas un PDF sau alt fișier, cu cardul sau cu tokenul."
pagination_prev: "platforms/ios/setup"
pagination_next: "platforms/ios/usb-tokens"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';
import GuideAnimation from '@site/src/components/GuideAnimation';

# Semnează un document

Semnează pas cu pas un PDF sau alt fișier, cu cardul sau cu tokenul.

<div className="guide-needs">

**Ai nevoie de**

- Cardul sau tokenul, [conectat](./setup.md)
- PIN-ul de semnare
- Conexiune la internet, pentru marca temporală

</div>

<GuideAnimation src="/img/guide/iphone/ro/sign.gif" alt="Semnează pas cu pas un PDF sau alt fișier, cu cardul sau cu tokenul." />

Primești o copie nouă, semnată. Originalul rămâne neschimbat.

## Adaugă documentul

<GuideScreenshot src="/img/guide/iphone/ro/sign-empty.png" alt="Adaugă documentul" steps={[{"x": 6, "y": 82, "w": 88, "h": 7, "text": "Alege documentul. Poți alege mai multe și le semnezi împreună."}]} />

<GuideScreenshot src="/img/guide/iphone/ro/sign.png" alt="Adaugă documentul" steps={[{"x": 15.69, "y": 30.18, "w": 22.28, "h": 2.08, "text": "Verifică numele fiecărui document."}, {"x": 6, "y": 52.5, "w": 88, "h": 6.5, "text": "Verifică dacă este cardul cu care vrei să semnezi."}, {"x": 6, "y": 82, "w": 88, "h": 7, "text": "Apasă **Continuă**."}]} />

Poți și să deschizi un fișier în altă aplicație și să-l trimiți către eSemnBun.

## Introdu PIN-ul

<GuideScreenshot src="/img/guide/iphone/ro/pin.png" alt="Introdu PIN-ul" steps={[{"x": 14.19, "y": 17.54, "w": 24.02, "h": 1.86, "text": "Verifică încă o dată documentul."}, {"x": 4.5, "y": 30, "w": 91.0, "h": 6.5, "text": "Introdu PIN-ul de semnare. Nu este parola dispozitivului."}, {"x": 66.45, "y": 59.16, "w": 25.78, "h": 4.05, "text": "Apasă **Semnează**."}]} />

Cu **NFC**, lipește cardul de telefon când ți se cere și ține-l nemișcat până se termină citirea. O singură citire semnează toate documentele.
> **Oprește-te după un PIN greșit.** Trei încercări greșite la rând blochează cardul. Aplicația nu încearcă niciodată din nou singură.

## Ia documentul semnat

<GuideScreenshot src="/img/guide/iphone/ro/success.png" alt="Ia documentul semnat" steps={[{"x": 20.47, "y": 21.64, "w": 37.94, "h": 2.38, "text": "Aceasta este copia semnată. Numele ei se termină cu **-semnat**."}, {"x": 75, "y": 20.5, "w": 11.5, "h": 6.0, "text": "De aici o deschizi, o salvezi sau o trimiți. O găsești și mai târziu în Documente."}]} />

## Ce fișiere pot semna?
| Adaugi | Primești | Ce trimiți |
| --- | --- | --- |
| Un PDF | Un PDF cu semnătura în interior | Doar PDF-ul semnat |
| Orice alt fișier | Un fișier separat cu semnătura (.xml) | Fișierul .xml **și** originalul |

Păstrează formatul propus, dacă destinatarul nu cere altul. Dacă vrei un semn vizibil pe pagină, vezi [Adaugă o ștampilă](./stamp.md).

## A semnat deja altcineva?
Înainte să semnezi, eSemnBun arată cine a semnat deja PDF-ul. Semnătura ta se adaugă lângă celelalte, iar ele rămân valabile.

<GuideScreenshot src="/img/guide/iphone/ro/sign-signers.png" alt="A semnat deja altcineva?" steps={[{"x": 7, "y": 38.5, "w": 86, "h": 12.5, "text": "Persoanele care au semnat înaintea ta. Deschide un nume ca să vezi detaliile."}]} />

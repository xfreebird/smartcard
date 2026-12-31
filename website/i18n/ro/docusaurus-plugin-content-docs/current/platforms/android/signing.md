---
title: "Semnează un document — Telefon Android"
sidebar_label: "Semnează un document"
sidebar_position: 2
description: "Semnează pas cu pas un PDF sau alt fișier, cu cardul sau cu tokenul."
pagination_prev: "platforms/android/setup"
pagination_next: "platforms/android/usb-tokens"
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

<GuideAnimation src="/img/guide/android-phone/ro/sign.gif" alt="Semnează pas cu pas un PDF sau alt fișier, cu cardul sau cu tokenul." />

Primești o copie nouă, semnată. Originalul rămâne neschimbat.

## Adaugă documentul

<GuideScreenshot src="/img/guide/android-phone/ro/sign-empty.png" alt="Adaugă documentul" steps={[{"x": 5, "y": 83.5, "w": 89, "h": 7.0, "text": "Alege documentul. Poți alege mai multe și le semnezi împreună."}]} />

<GuideScreenshot src="/img/guide/android-phone/ro/sign.png" alt="Adaugă documentul" steps={[{"x": 16.42, "y": 28.44, "w": 19.47, "h": 1.78, "text": "Verifică numele fiecărui document."}, {"x": 12.5, "y": 48.5, "w": 74.0, "h": 21.0, "text": "Verifică dacă este cardul cu care vrei să semnezi."}, {"x": 5, "y": 83.5, "w": 89, "h": 7.0, "text": "Apasă **Continuă**."}]} />

Poți și să deschizi un fișier în altă aplicație și să-l trimiți către eSemnBun.

## Introdu PIN-ul

<GuideScreenshot src="/img/guide/android-phone/ro/pin.png" alt="Introdu PIN-ul" steps={[{"x": 8.39, "y": 47.96, "w": 17.26, "h": 1.46, "text": "Verifică încă o dată documentul."}, {"x": 8, "y": 51.5, "w": 83, "h": 7.5, "text": "Introdu PIN-ul de semnare. Nu este parola dispozitivului."}, {"x": 67.01, "y": 62.61, "w": 20.49, "h": 3.55, "text": "Apasă **Semnează**."}]} />

Cu **NFC**, lipește cardul de telefon când ți se cere și ține-l nemișcat până se termină citirea. O singură citire semnează toate documentele.
> **Oprește-te după un PIN greșit.** Trei încercări greșite la rând blochează cardul. Aplicația nu încearcă niciodată din nou singură.

## Ia documentul semnat

<GuideScreenshot src="/img/guide/android-phone/ro/success.png" alt="Ia documentul semnat" steps={[{"x": 16.45, "y": 24.27, "w": 38.06, "h": 1.74, "text": "Aceasta este copia semnată. Numele ei se termină cu **-semnat**."}, {"x": 83, "y": 22, "w": 9, "h": 5.5, "text": "De aici o deschizi, o salvezi sau o trimiți. O găsești și mai târziu în Documente."}]} />

## Ce fișiere pot semna?
| Adaugi | Primești | Ce trimiți |
| --- | --- | --- |
| Un PDF | Un PDF cu semnătura în interior | Doar PDF-ul semnat |
| Orice alt fișier | Un fișier separat cu semnătura (.xml) | Fișierul .xml **și** originalul |

Păstrează formatul propus, dacă destinatarul nu cere altul. Dacă vrei un semn vizibil pe pagină, vezi [Adaugă o ștampilă](./stamp.md).

## A semnat deja altcineva?
Înainte să semnezi, eSemnBun arată cine a semnat deja PDF-ul. Semnătura ta se adaugă lângă celelalte, iar ele rămân valabile.

<GuideScreenshot src="/img/guide/android-phone/ro/sign-signers.png" alt="A semnat deja altcineva?" steps={[{"x": 8, "y": 35.5, "w": 84, "h": 13.0, "text": "Persoanele care au semnat înaintea ta. Deschide un nume ca să vezi detaliile."}]} />

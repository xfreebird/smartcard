---
title: "Semnează un document — iPad"
sidebar_label: "Semnează un document"
sidebar_position: 2
description: "Semnează pas cu pas un PDF sau alt fișier, cu cardul sau cu tokenul."
pagination_prev: "platforms/ipad/setup"
pagination_next: "platforms/ipad/usb-tokens"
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

<GuideAnimation src="/img/guide/ipad/ro/sign.gif" alt="Semnează pas cu pas un PDF sau alt fișier, cu cardul sau cu tokenul." />

Primești o copie nouă, semnată. Originalul rămâne neschimbat.

## Adaugă documentul

<GuideScreenshot src="/img/guide/ipad/ro/sign-empty.png" alt="Adaugă documentul" steps={[{"x": 16.5, "y": 87, "w": 67.0, "h": 5.5, "text": "Alege documentul. Poți alege mai multe și le semnezi împreună."}]} />

<GuideScreenshot src="/img/guide/ipad/ro/sign.png" alt="Adaugă documentul" steps={[{"x": 17, "y": 31.5, "w": 66, "h": 5.5, "text": "Verifică dacă este cardul cu care vrei să semnezi."}, {"x": 22.15, "y": 18.15, "w": 11.61, "h": 1.5, "text": "Verifică numele fiecărui document."}, {"x": 16.5, "y": 87, "w": 67.0, "h": 5.5, "text": "Apasă **Semnează**."}]} />

Poți și să deschizi un fișier în altă aplicație și să-l trimiți către eSemnBun.

## Introdu PIN-ul

<GuideScreenshot src="/img/guide/ipad/ro/pin.png" alt="Introdu PIN-ul" steps={[{"x": 28.06, "y": 16.12, "w": 11.61, "h": 1.48, "text": "Verifică încă o dată documentul."}, {"x": 27.5, "y": 25, "w": 45.0, "h": 5, "text": "Introdu PIN-ul de semnare. Nu este parola dispozitivului."}, {"x": 64.03, "y": 58.42, "w": 14.56, "h": 3.51, "text": "Apasă **Semnează**."}]} />

> **Oprește-te după un PIN greșit.** Trei încercări greșite la rând blochează cardul. Aplicația nu încearcă niciodată din nou singură.

## Ia documentul semnat

<GuideScreenshot src="/img/guide/ipad/ro/success.png" alt="Ia documentul semnat" steps={[{"x": 23.39, "y": 13.2, "w": 18.42, "h": 1.8, "text": "Aceasta este copia semnată. Numele ei se termină cu **-semnat**."}, {"x": 74.5, "y": 12.5, "w": 6.0, "h": 4.0, "text": "De aici o deschizi, o salvezi sau o trimiți. O găsești și mai târziu în Documente."}]} />

## Ce fișiere pot semna?
| Adaugi | Primești | Ce trimiți |
| --- | --- | --- |
| Un PDF | Un PDF cu semnătura în interior | Doar PDF-ul semnat |
| Orice alt fișier | Un fișier separat cu semnătura (.xml) | Fișierul .xml **și** originalul |

Păstrează formatul propus, dacă destinatarul nu cere altul. Dacă vrei un semn vizibil pe pagină, vezi [Adaugă o ștampilă](./stamp.md).

## A semnat deja altcineva?
Înainte să semnezi, eSemnBun arată cine a semnat deja PDF-ul. Semnătura ta se adaugă lângă celelalte, iar ele rămân valabile.

<GuideScreenshot src="/img/guide/ipad/ro/sign-signers.png" alt="A semnat deja altcineva?" steps={[{"x": 21.5, "y": 25.5, "w": 52.0, "h": 7.5, "text": "Persoanele care au semnat înaintea ta. Deschide un nume ca să vezi detaliile."}]} />

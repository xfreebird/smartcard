---
title: "Semnează un document — Linux"
sidebar_label: "Semnează un document"
sidebar_position: 2
description: "Semnează pas cu pas un PDF sau alt fișier, cu cardul sau cu tokenul."
pagination_prev: "platforms/linux/setup"
pagination_next: "platforms/linux/usb-tokens"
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

<GuideAnimation src="/img/guide/linux/ro/sign.gif" alt="Semnează pas cu pas un PDF sau alt fișier, cu cardul sau cu tokenul." />

Primești o copie nouă, semnată. Originalul rămâne neschimbat.

## Adaugă documentul

<GuideScreenshot src="/img/guide/linux/ro/sign.png" alt="Adaugă documentul" steps={[{"x": 36.3, "y": 6.8, "w": 27.3, "h": 25.5, "text": "Verifică dacă este cardul cu care vrei să semnezi."}, {"x": 45.64, "y": 67.6, "w": 8.58, "h": 2.4, "text": "Alege fișierele. Poți adăuga mai multe și le semnezi împreună."}, {"x": 24.99, "y": 48.77, "w": 6.99, "h": 2.03, "text": "Verifică numele fiecărui document."}, {"x": 87.5, "y": 92.8, "w": 12.0, "h": 5.9, "text": "Apasă **Semnează**."}]} />

Poți și să tragi fișierele în fereastră.

## Introdu PIN-ul

<GuideScreenshot src="/img/guide/linux/ro/pin.png" alt="Introdu PIN-ul" steps={[{"x": 36.8, "y": 39.6, "w": 10.2, "h": 3.4, "text": "Verifică încă o dată documentul."}, {"x": 36.9, "y": 46.1, "w": 26.2, "h": 10.0, "text": "Introdu PIN-ul de semnare. Nu este parola dispozitivului."}, {"x": 50, "y": 70.4, "w": 13.2, "h": 6.5, "text": "Apasă **Semnează**."}]} />

> **Oprește-te după un PIN greșit.** Trei încercări greșite la rând blochează cardul. Aplicația nu încearcă niciodată din nou singură.

## Ia documentul semnat

<GuideScreenshot src="/img/guide/linux/ro/success.png" alt="Ia documentul semnat" steps={[{"x": 24.78, "y": 11.71, "w": 13.66, "h": 3.48, "text": "Aceasta este copia semnată. Numele ei se termină cu **-semnat**."}, {"x": 58.2, "y": 10.7, "w": 17.2, "h": 6.6, "text": "De aici o deschizi, o salvezi sau o trimiți. O găsești și mai târziu în Documente."}]} />

## Ce fișiere pot semna?
| Adaugi | Primești | Ce trimiți |
| --- | --- | --- |
| Un PDF | Un PDF cu semnătura în interior | Doar PDF-ul semnat |
| Orice alt fișier | Un fișier separat cu semnătura (.xml) | Fișierul .xml **și** originalul |

Păstrează formatul propus, dacă destinatarul nu cere altul. Dacă vrei un semn vizibil pe pagină, vezi [Adaugă o ștampilă](./stamp.md).

## A semnat deja altcineva?
Înainte să semnezi, eSemnBun arată cine a semnat deja PDF-ul. Semnătura ta se adaugă lângă celelalte, iar ele rămân valabile.

<GuideScreenshot src="/img/guide/linux/ro/sign-signers.png" alt="A semnat deja altcineva?" steps={[{"x": 23.9, "y": 57.3, "w": 52.4, "h": 15.0, "text": "Persoanele care au semnat înaintea ta. Deschide un nume ca să vezi detaliile."}]} />

---
title: "Semnează un document — Mac"
sidebar_label: "Semnează un document"
sidebar_position: 2
description: "Semnează pas cu pas un PDF sau alt fișier, cu cardul sau cu tokenul."
pagination_prev: "platforms/macos/setup"
pagination_next: "platforms/macos/usb-tokens"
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

<GuideAnimation src="/img/guide/macos/ro/sign.gif" alt="Semnează pas cu pas un PDF sau alt fișier, cu cardul sau cu tokenul." />

Primești o copie nouă, semnată. Originalul rămâne neschimbat.

## Adaugă documentul

<GuideScreenshot src="/img/guide/macos/ro/sign.png" alt="Adaugă documentul" steps={[{"x": 41.6, "y": 9.7, "w": 36.0, "h": 30.4, "text": "Verifică dacă este cardul cu care vrei să semnezi."}, {"x": 64.24, "y": 69.1, "w": 7.99, "h": 1.79, "text": "Alege fișierele. Poți adăuga mai multe și le semnezi împreună."}, {"x": 33.14, "y": 57.01, "w": 7.13, "h": 2.01, "text": "Verifică numele fiecărui document."}, {"x": 84.9, "y": 92.7, "w": 13.4, "h": 5.5, "text": "Apasă **Semnează**."}]} />

Poți și să tragi fișierele în fereastră.

## Introdu PIN-ul

<GuideScreenshot src="/img/guide/macos/ro/pin.png" alt="Introdu PIN-ul" steps={[{"x": 12.91, "y": 24.23, "w": 17.6, "h": 3.8, "text": "Verifică încă o dată documentul."}, {"x": 8.6, "y": 46.8, "w": 82.8, "h": 13.4, "text": "Introdu PIN-ul de semnare. Nu este parola dispozitivului."}, {"x": 75.24, "y": 89.08, "w": 18.62, "h": 5.82, "text": "Apasă **Semnează**."}]} />

> **Oprește-te după un PIN greșit.** Trei încercări greșite la rând blochează cardul. Aplicația nu încearcă niciodată din nou singură.

## Ia documentul semnat

<GuideScreenshot src="/img/guide/macos/ro/success.png" alt="Ia documentul semnat" steps={[{"x": 34.14, "y": 16.82, "w": 12.24, "h": 2.22, "text": "Aceasta este copia semnată. Numele ei se termină cu **-semnat**."}, {"x": 59.5, "y": 16.3, "w": 29.3, "h": 4.8, "text": "De aici o deschizi, o salvezi sau o trimiți. O găsești și mai târziu în Documente."}]} />

## Ce fișiere pot semna?
| Adaugi | Primești | Ce trimiți |
| --- | --- | --- |
| Un PDF | Un PDF cu semnătura în interior | Doar PDF-ul semnat |
| Orice alt fișier | Un fișier separat cu semnătura (.xml) | Fișierul .xml **și** originalul |

Păstrează formatul propus, dacă destinatarul nu cere altul. Dacă vrei un semn vizibil pe pagină, vezi [Adaugă o ștampilă](./stamp.md).

## A semnat deja altcineva?
Înainte să semnezi, eSemnBun arată cine a semnat deja PDF-ul. Semnătura ta se adaugă lângă celelalte, iar ele rămân valabile.

<GuideScreenshot src="/img/guide/macos/ro/sign-signers.png" alt="A semnat deja altcineva?" steps={[{"x": 33.2, "y": 68, "w": 51.2, "h": 10, "text": "Persoanele care au semnat înaintea ta. Deschide un nume ca să vezi detaliile."}]} />

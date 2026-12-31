---
title: "Semnează un document — Windows"
sidebar_label: "Semnează un document"
sidebar_position: 2
description: "Semnează pas cu pas un PDF sau alt fișier, cu cardul sau cu tokenul."
pagination_prev: "platforms/windows/setup"
pagination_next: "platforms/windows/usb-tokens"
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

<GuideAnimation src="/img/guide/windows/ro/sign.gif" alt="Semnează pas cu pas un PDF sau alt fișier, cu cardul sau cu tokenul." />

Primești o copie nouă, semnată. Originalul rămâne neschimbat.

## Adaugă documentul

<GuideScreenshot src="/img/guide/windows/ro/sign.png" alt="Adaugă documentul" steps={[{"x": 43.3, "y": 18.8, "w": 30.6, "h": 28.4, "text": "Verifică dacă este cardul cu care vrei să semnezi."}, {"x": 88.52, "y": 75.16, "w": 6.83, "h": 1.76, "text": "Alege fișierele. Poți adăuga mai multe și le semnezi împreună."}, {"x": 23.1, "y": 62.58, "w": 6.26, "h": 1.84, "text": "Verifică numele fiecărui document."}, {"x": 82.8, "y": 93.8, "w": 14.8, "h": 4.8, "text": "Apasă **Semnează**."}]} />

Poți și să tragi fișierele în fereastră.

## Introdu PIN-ul

<GuideScreenshot src="/img/guide/windows/ro/pin.png" alt="Introdu PIN-ul" steps={[{"x": 5.99, "y": 32.19, "w": 15.84, "h": 3.83, "text": "Verifică încă o dată documentul."}, {"x": 5.8, "y": 54, "w": 68.5, "h": 16, "text": "Introdu PIN-ul de semnare. Nu este parola dispozitivului."}, {"x": 68.6, "y": 84.6, "w": 26.0, "h": 9.3, "text": "Apasă **Semnează**."}]} />

> **Oprește-te după un PIN greșit.** Trei încercări greșite la rând blochează cardul. Aplicația nu încearcă niciodată din nou singură.

## Ia documentul semnat

<GuideScreenshot src="/img/guide/windows/ro/success.png" alt="Ia documentul semnat" steps={[{"x": 22.24, "y": 23.54, "w": 11.77, "h": 1.75, "text": "Aceasta este copia semnată. Numele ei se termină cu **-semnat**."}, {"x": 68.7, "y": 21.8, "w": 27.8, "h": 5.0, "text": "De aici o deschizi, o salvezi sau o trimiți. O găsești și mai târziu în Documente."}]} />

## Ce fișiere pot semna?
| Adaugi | Primești | Ce trimiți |
| --- | --- | --- |
| Un PDF | Un PDF cu semnătura în interior | Doar PDF-ul semnat |
| Orice alt fișier | Un fișier separat cu semnătura (.xml) | Fișierul .xml **și** originalul |

Păstrează formatul propus, dacă destinatarul nu cere altul. Dacă vrei un semn vizibil pe pagină, vezi [Adaugă o ștampilă](./stamp.md).

## A semnat deja altcineva?
Înainte să semnezi, eSemnBun arată cine a semnat deja PDF-ul. Semnătura ta se adaugă lângă celelalte, iar ele rămân valabile.

<GuideScreenshot src="/img/guide/windows/ro/sign-signers.png" alt="A semnat deja altcineva?" steps={[{"x": 19.8, "y": 70, "w": 77.6, "h": 15, "text": "Persoanele care au semnat înaintea ta. Deschide un nume ca să vezi detaliile."}]} />

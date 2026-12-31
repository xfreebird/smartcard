---
title: "Semnează un document — Windows 7, 8 și 8.1"
sidebar_label: "Semnează un document"
sidebar_position: 2
description: "Semnează pas cu pas un PDF sau alt fișier, cu cardul sau cu tokenul."
pagination_prev: "platforms/windows7/setup"
pagination_next: "platforms/windows7/usb-tokens"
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

<GuideAnimation src="/img/guide/windows7/ro/sign.gif" alt="Semnează pas cu pas un PDF sau alt fișier, cu cardul sau cu tokenul." />

Primești o copie nouă, semnată. Originalul rămâne neschimbat.

## Adaugă documentul

<GuideScreenshot src="/img/guide/windows7/ro/sign.png" alt="Adaugă documentul" steps={[{"x": 43.9, "y": 17.3, "w": 30.7, "h": 26.2, "text": "Verifică dacă este cardul cu care vrei să semnezi."}, {"x": 87.17, "y": 65, "w": 7.0, "h": 1.59, "text": "Alege fișierele. Poți adăuga mai multe și le semnezi împreună."}, {"x": 25, "y": 54.98, "w": 6.67, "h": 1.63, "text": "Verifică numele fiecărui document."}, {"x": 81, "y": 92.2, "w": 16.3, "h": 5.4, "text": "Apasă **Semnează**."}]} />

Poți și să tragi fișierele în fereastră.

## Introdu PIN-ul

<GuideScreenshot src="/img/guide/windows7/ro/pin.png" alt="Introdu PIN-ul" steps={[{"x": 7.71, "y": 24.86, "w": 12.99, "h": 2.1, "text": "Verifică încă o dată documentul."}, {"x": 4.4, "y": 60.7, "w": 76.3, "h": 7.8, "text": "Introdu PIN-ul de semnare. Nu este parola dispozitivului."}, {"x": 76.3, "y": 90.6, "w": 19.6, "h": 6.4, "text": "Apasă **Semnează**."}]} />

> **Oprește-te după un PIN greșit.** Trei încercări greșite la rând blochează cardul. Aplicația nu încearcă niciodată din nou singură.

## Ia documentul semnat

<GuideScreenshot src="/img/guide/windows7/ro/success.png" alt="Ia documentul semnat" steps={[{"x": 22.83, "y": 23.86, "w": 11.0, "h": 1.59, "text": "Aceasta este copia semnată. Numele ei se termină cu **-semnat**."}, {"x": 83.3, "y": 22.7, "w": 13.4, "h": 9.8, "text": "De aici o deschizi, o salvezi sau o trimiți. O găsești și mai târziu în Documente."}]} />

## Ce fișiere pot semna?
| Adaugi | Primești | Ce trimiți |
| --- | --- | --- |
| Un PDF | Un PDF cu semnătura în interior | Doar PDF-ul semnat |
| Orice alt fișier | Un fișier separat cu semnătura (.xml) | Fișierul .xml **și** originalul |

Păstrează formatul propus, dacă destinatarul nu cere altul. Dacă vrei un semn vizibil pe pagină, vezi [Adaugă o ștampilă](./stamp.md).

## A semnat deja altcineva?
Înainte să semnezi, eSemnBun arată cine a semnat deja PDF-ul. Semnătura ta se adaugă lângă celelalte, iar ele rămân valabile.

<GuideScreenshot src="/img/guide/windows7/ro/sign-signers.png" alt="A semnat deja altcineva?" steps={[{"x": 21.5, "y": 60.6, "w": 75.5, "h": 16.7, "text": "Persoanele care au semnat înaintea ta. Deschide un nume ca să vezi detaliile."}]} />

---
title: "Semnează un document — Mac"
sidebar_label: "Semnează un document"
sidebar_position: 2
description: "Semnează pas cu pas un PDF sau alt fișier, cu cardul sau cu tokenul."
pagination_prev: "platforms/macos/setup"
pagination_next: "platforms/macos/usb-tokens"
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

<GuideScreenshot src="/img/guide/macos/ro/sign.png" alt="Adaugă documentul" steps={[{"text": "Verifică dacă este cardul cu care vrei să semnezi."}, {"x": 64.24, "y": 69.1, "w": 7.99, "h": 1.79, "text": "Alege fișierele. Poți adăuga mai multe și le semnezi împreună."}, {"x": 33.14, "y": 57.01, "w": 7.13, "h": 2.01, "text": "Verifică numele fiecărui document."}, {"x": 6.94, "y": 1.32, "w": 11.49, "h": 3.9, "text": "Apasă Semnează."}]} />

Poți și să tragi fișierele în fereastră.

## Introdu PIN-ul

<GuideScreenshot src="/img/guide/macos/ro/pin.png" alt="Introdu PIN-ul" steps={[{"x": 12.91, "y": 24.23, "w": 17.6, "h": 3.8, "text": "Verifică încă o dată documentul."}, {"text": "Introdu PIN-ul de semnare. Nu este parola dispozitivului."}, {"x": 75.47, "y": 89.34, "w": 18.39, "h": 5.53, "text": "Apasă Semnează."}]} />

> **Oprește-te după un PIN greșit.** Trei încercări greșite la rând blochează cardul. Aplicația nu încearcă niciodată din nou singură.

## Ia documentul semnat

<GuideScreenshot src="/img/guide/macos/ro/success.png" alt="Ia documentul semnat" steps={[{"x": 34.14, "y": 16.82, "w": 12.24, "h": 2.22, "text": "Aceasta este copia semnată. Numele ei se termină cu -semnat."}, {"text": "De aici o deschizi, o salvezi sau o trimiți. O găsești și mai târziu în Documente."}]} />

## Ce fișiere pot semna?
| Adaugi | Primești | Ce trimiți |
| --- | --- | --- |
| Un PDF | Un PDF cu semnătura în interior | Doar PDF-ul semnat |
| Orice alt fișier | Un fișier separat cu semnătura (.xml) | Fișierul .xml **și** originalul |

Păstrează formatul propus, dacă destinatarul nu cere altul. Dacă vrei un semn vizibil pe pagină, vezi [Adaugă o ștampilă](./stamp.md).

## A semnat deja altcineva?
Înainte să semnezi, eSemnBun arată cine a semnat deja PDF-ul. Semnătura ta se adaugă lângă celelalte, iar ele rămân valabile.

<GuideScreenshot src="/img/guide/macos/ro/sign-signers.png" alt="A semnat deja altcineva?" steps={[{"text": "Persoanele care au semnat înaintea ta. Deschide un nume ca să vezi detaliile."}]} />

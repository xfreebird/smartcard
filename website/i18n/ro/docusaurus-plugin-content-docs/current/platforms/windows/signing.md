---
title: "Semnează un document — Windows"
sidebar_label: "Semnează un document"
sidebar_position: 2
description: "Semnează pas cu pas un PDF sau alt fișier, cu cardul sau cu tokenul."
pagination_prev: "platforms/windows/setup"
pagination_next: "platforms/windows/usb-tokens"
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

1. Verifică dacă este cardul cu care vrei să semnezi.
2. Alege fișierele. Poți adăuga mai multe și le semnezi împreună.
3. Verifică numele fiecărui document.
4. Apasă **Semnează**.

Poți și să tragi fișierele în fereastră.

## Introdu PIN-ul

<GuideScreenshot src="/img/guide/windows/ro/pin.png" alt="Introdu PIN-ul" steps={[{"text": "Verifică încă o dată documentul."}, {"text": "Introdu PIN-ul de semnare. Nu este parola dispozitivului."}, {"text": "Apasă **Semnează**."}]} />

> **Oprește-te după un PIN greșit.** Trei încercări greșite la rând blochează cardul. Aplicația nu încearcă niciodată din nou singură.

## Ia documentul semnat

<GuideScreenshot src="/img/guide/windows/ro/success.png" alt="Ia documentul semnat" steps={[{"text": "Aceasta este copia semnată. Numele ei se termină cu **-semnat**."}, {"text": "De aici o deschizi, o salvezi sau o trimiți. O găsești și mai târziu în Documente."}]} />

## Ce fișiere pot semna?
| Adaugi | Primești | Ce trimiți |
| --- | --- | --- |
| Un PDF | Un PDF cu semnătura în interior | Doar PDF-ul semnat |
| Orice alt fișier | Un fișier separat cu semnătura (.xml) | Fișierul .xml **și** originalul |

Păstrează formatul propus, dacă destinatarul nu cere altul. Dacă vrei un semn vizibil pe pagină, vezi [Adaugă o ștampilă](./stamp.md).

## A semnat deja altcineva?
Înainte să semnezi, eSemnBun arată cine a semnat deja PDF-ul. Semnătura ta se adaugă lângă celelalte, iar ele rămân valabile.

1. Persoanele care au semnat înaintea ta. Deschide un nume ca să vezi detaliile.

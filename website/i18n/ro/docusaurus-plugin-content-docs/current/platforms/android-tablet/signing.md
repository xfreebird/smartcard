---
title: "Semnează un document — Tabletă Android"
sidebar_label: "Semnează un document"
sidebar_position: 2
description: "Semnează pas cu pas un PDF sau alt fișier, cu cardul sau cu tokenul."
pagination_prev: "platforms/android-tablet/setup"
pagination_next: "platforms/android-tablet/usb-tokens"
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

<GuideAnimation src="/img/guide/android-tablet/ro/sign.gif" alt="Semnează pas cu pas un PDF sau alt fișier, cu cardul sau cu tokenul." />

Primești o copie nouă, semnată. Originalul rămâne neschimbat.

## Adaugă documentul

<GuideScreenshot src="/img/guide/android-tablet/ro/sign-empty.png" alt="Adaugă documentul" steps={[{"x": 31, "y": 90.5, "w": 45.5, "h": 9.0, "text": "Alege documentul. Poți alege mai multe și le semnezi împreună."}]} />

<GuideScreenshot src="/img/guide/android-tablet/ro/sign.png" alt="Adaugă documentul" steps={[{"x": 36.46, "y": 30.89, "w": 7.64, "h": 2.55, "text": "Verifică numele fiecărui document."}, {"x": 38.5, "y": 56.5, "w": 31.0, "h": 30.0, "text": "Verifică dacă este cardul cu care vrei să semnezi."}, {"x": 31, "y": 90.5, "w": 45.5, "h": 9.0, "text": "Apasă **Continuă**."}]} />

Poți și să deschizi un fișier în altă aplicație și să-l trimiți către eSemnBun.

## Introdu PIN-ul

<GuideScreenshot src="/img/guide/android-tablet/ro/pin.png" alt="Introdu PIN-ul" steps={[{"x": 36.48, "y": 30.88, "w": 7.57, "h": 2.43, "text": "Verifică încă o dată documentul."}, {"x": 29, "y": 51.5, "w": 42, "h": 9.0, "text": "Introdu PIN-ul de semnare. Nu este parola dispozitivului."}, {"x": 61.08, "y": 64.09, "w": 9.38, "h": 3.68, "text": "Apasă **Semnează**."}]} />

> **Oprește-te după un PIN greșit.** Trei încercări greșite la rând blochează cardul. Aplicația nu încearcă niciodată din nou singură.

## Ia documentul semnat

<GuideScreenshot src="/img/guide/android-tablet/ro/success.png" alt="Ia documentul semnat" steps={[{"x": 35.76, "y": 28.6, "w": 12.5, "h": 2.33, "text": "Aceasta este copia semnată. Numele ei se termină cu **-semnat**."}, {"x": 70.5, "y": 26, "w": 5.0, "h": 7, "text": "De aici o deschizi, o salvezi sau o trimiți. O găsești și mai târziu în Documente."}]} />

## Ce fișiere pot semna?
| Adaugi | Primești | Ce trimiți |
| --- | --- | --- |
| Un PDF | Un PDF cu semnătura în interior | Doar PDF-ul semnat |
| Orice alt fișier | Un fișier separat cu semnătura (.xml) | Fișierul .xml **și** originalul |

Păstrează formatul propus, dacă destinatarul nu cere altul. Dacă vrei un semn vizibil pe pagină, vezi [Adaugă o ștampilă](./stamp.md).

## A semnat deja altcineva?
Înainte să semnezi, eSemnBun arată cine a semnat deja PDF-ul. Semnătura ta se adaugă lângă celelalte, iar ele rămân valabile.

<GuideScreenshot src="/img/guide/android-tablet/ro/sign-signers.png" alt="A semnat deja altcineva?" steps={[{"x": 32, "y": 40.5, "w": 43.5, "h": 17.5, "text": "Persoanele care au semnat înaintea ta. Deschide un nume ca să vezi detaliile."}]} />

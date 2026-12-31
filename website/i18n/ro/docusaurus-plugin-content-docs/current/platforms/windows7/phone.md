---
title: "Semnează cu telefonul — Windows 7, 8 și 8.1"
sidebar_label: "Semnează cu telefonul"
sidebar_position: 4
description: "Folosește telefonul ca cititor de carduri al acestui calculator, prin Bluetooth."
pagination_prev: "platforms/windows7/usb-tokens"
pagination_next: "platforms/windows7/stamp"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';
import GuideAnimation from '@site/src/components/GuideAnimation';

# Semnează cu telefonul

Folosește telefonul ca cititor de carduri al acestui calculator, prin Bluetooth.

<div className="guide-needs">

**Ai nevoie de**

- Un iPhone sau un telefon Android cu eSemnBun
- Bluetooth pornit pe ambele dispozitive
- Cardul tău

</div>

<GuideAnimation src="/img/guide/windows7/ro/phone.gif" alt="Folosește telefonul ca cititor de carduri al acestui calculator, prin Bluetooth." />

Nu ai cititor de carduri? Telefonul citește cardul și trimite înapoi doar semnătura. Documentele rămân pe calculator, iar PIN-ul rămâne pe telefon.
> **Pe Windows 7 ai nevoie de un adaptor Bluetooth special.** Cele obișnuite nu funcționează. Îți trebuie un BLED112 sau un adaptor cu cip Broadcom și programul Broadcom pentru Bluetooth LE. Opțiunea este experimentală: un cititor de carduri sau un token USB este mai simplu.

## Conectează telefonul o singură dată
În **Semnează**, alege **Telefon**, apoi **Conectează un telefon…**.

<GuideScreenshot src="/img/guide/windows7/ro/phone-scan.png" alt="Conectează telefonul o singură dată" steps={[{"x": 6.7, "y": 24.2, "w": 30.9, "h": 40.5, "text": "**iPhone:** deschide Camera, îndreapt-o spre cod și apasă linkul eSemnBun. **Android:** în eSemnBun, deschide **Setări → Semnează pe un computer → Conectează un computer** și scanează codul."}]} />

<GuideScreenshot src="/img/guide/windows7/ro/phone-code.png" alt="Conectează telefonul o singură dată" steps={[{"x": 4.5, "y": 31.9, "w": 91.0, "h": 31.0, "text": "Scrie pe telefon aceste șase cifre. Atât: data viitoare se conectează singur."}]} />

## Semnează

<GuideScreenshot src="/img/guide/windows7/ro/sign-phone.png" alt="Semnează" steps={[{"x": 46.5, "y": 17.7, "w": 25.3, "h": 26.5, "text": "Ține eSemnBun deschis pe telefon până când aici apare că este conectat."}]} />

1. Adaugă documentul pe calculator și apasă **Semnează**.
2. Pe telefon, verifică cererea, introdu PIN-ul și ține cardul lângă telefon.

Cât timp este ales **Telefon**, și site-urile care cer o semnătură folosesc telefonul.

## Dacă nu se conectează
| Ce se întâmplă | Ce faci |
| --- | --- |
| Telefonul nu este găsit | Deschide eSemnBun pe telefon, ține ecranul aprins și pornește Bluetooth. |
| Codul a expirat | Este valabil cinci minute. Apasă din nou **Conectează un telefon…**. |
| Ți-ai schimbat telefonul | Deschide **Opțiuni pentru telefon**, șterge telefonul vechi și conectează-l pe cel nou. |

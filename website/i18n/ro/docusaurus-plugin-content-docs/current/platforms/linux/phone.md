---
title: "Semnează cu telefonul — Linux"
sidebar_label: "Semnează cu telefonul"
sidebar_position: 4
description: "Folosește telefonul ca cititor de carduri al acestui calculator, prin Bluetooth."
pagination_prev: "platforms/linux/usb-tokens"
pagination_next: "platforms/linux/stamp"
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

<GuideAnimation src="/img/guide/linux/ro/phone.gif" alt="Folosește telefonul ca cititor de carduri al acestui calculator, prin Bluetooth." />

Nu ai cititor de carduri? Telefonul citește cardul și trimite înapoi doar semnătura. Documentele rămân pe calculator, iar PIN-ul rămâne pe telefon.

## Conectează telefonul o singură dată
În **Semnează**, alege **Telefon**, apoi **Conectează un telefon…**.

<GuideScreenshot src="/img/guide/linux/ro/phone-scan.png" alt="Conectează telefonul o singură dată" steps={[{"x": 43.8, "y": 32.2, "w": 12.2, "h": 18.0, "text": "**iPhone:** deschide Camera, îndreapt-o spre cod și apasă linkul eSemnBun. **Android:** în eSemnBun, deschide **Setări → Semnează pe un computer → Conectează un computer** și scanează codul."}]} />

<GuideScreenshot src="/img/guide/linux/ro/phone-code.png" alt="Conectează telefonul o singură dată" steps={[{"x": 40.4, "y": 47.7, "w": 19.2, "h": 8.0, "text": "Scrie pe telefon aceste șase cifre. Atât: data viitoare se conectează singur."}]} />

## Semnează

<GuideScreenshot src="/img/guide/linux/ro/sign-phone.png" alt="Semnează" steps={[{"x": 36.3, "y": 6.8, "w": 27.3, "h": 29.8, "text": "Ține eSemnBun deschis pe telefon până când aici apare că este conectat."}]} />

1. Adaugă documentul pe calculator și apasă **Semnează**.
2. Pe telefon, verifică cererea, introdu PIN-ul și ține cardul lângă telefon.

Cât timp este ales **Telefon**, și site-urile care cer o semnătură folosesc telefonul.

## Dacă nu se conectează
| Ce se întâmplă | Ce faci |
| --- | --- |
| Telefonul nu este găsit | Deschide eSemnBun pe telefon, ține ecranul aprins și pornește Bluetooth. |
| Codul a expirat | Este valabil cinci minute. Apasă din nou **Conectează un telefon…**. |
| Ți-ai schimbat telefonul | Deschide **Opțiuni pentru telefon**, șterge telefonul vechi și conectează-l pe cel nou. |

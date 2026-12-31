---
title: "Pregătește-te să semnezi — Windows 7, 8 și 8.1"
sidebar_label: "Pregătește-te să semnezi"
sidebar_position: 1
description: "Instalează eSemnBun, conectează cardul sau tokenul și verifică dacă este recunoscut."
pagination_prev: "platforms/windows7"
pagination_next: "platforms/windows7/signing"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Pregătește-te să semnezi

Instalează eSemnBun, conectează cardul sau tokenul și verifică dacă este recunoscut.

<div className="guide-needs">

**Ai nevoie de**

- Cartea de identitate electronică sau tokenul USB
- PIN-ul de semnare
- Un cititor de carduri USB sau un telefon cu eSemnBun

</div>

1. Deschide [Descărcări](/downloads/) și ia programul de instalare pentru **Windows 7**: **x64** pentru Windows pe 64 de biți, **x86** pentru 32 de biți. Merge și pe Windows 8 și 8.1.
2. Windows 7 are nevoie de Service Pack 1 și .NET Framework 4.6.1 sau mai nou. Dacă programul de instalare spune că lipsește ceva, rulează întâi Windows Update.

## Conectează cardul
Conectează cititorul și introdu cardul cu cipul înainte. Tokenul USB se pune direct în calculator. În acest moment nu ți se cere PIN-ul.

<GuideScreenshot src="/img/guide/windows7/ro/connect.png" alt="Conectează cardul" steps={[{"x": 1.2, "y": 13.9, "w": 17.5, "h": 4.6, "text": "Deschide **Semnează**."}]} />

<GuideScreenshot src="/img/guide/windows7/ro/sign-empty.png" alt="Conectează cardul" steps={[{"x": 43.9, "y": 17.3, "w": 30.7, "h": 26.2, "text": "Verifică numele de pe card. Punctul verde arată că poți semna."}, {"x": 55.67, "y": 64.09, "w": 7.17, "h": 1.82, "text": "Alege primul document."}]} />

> **Nu ai cititor?** Telefonul poate citi cardul în locul lui. Vezi [Semnează cu telefonul](./phone.md).
> **Cardul este în cititor, dar nu apare?** Windows 7 poate să nu observe un card introdus dinainte. Scoate-l și pune-l la loc.
Mai departe: [Semnează un document](./signing.md).

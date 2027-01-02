---
title: "Pregătește-te să semnezi — Linux"
sidebar_label: "Pregătește-te să semnezi"
sidebar_position: 1
description: "Instalează eSemnBun, conectează cardul sau tokenul și verifică dacă este recunoscut."
pagination_prev: "platforms/linux"
pagination_next: "platforms/linux/signing"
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

1. Deschide [Descărcări](/downloads/) și ia pachetul potrivit: **DEB** pentru Ubuntu și Debian, **RPM** pentru Fedora sau **Flatpak** pentru alte distribuții.
2. Pachetele DEB și RPM instalează și serviciul pentru carduri. Pentru Flatpak, instalează `pcscd` și `ccid` din distribuția ta.
3. Pe Fedora, Ubuntu și Debian poți adăuga în schimb depozitul de pachete eSemnBun, cu comenzile de sub descărcările pentru Linux. Ce instalezi din el se actualizează apoi odată cu sistemul.

## Conectează cardul
Conectează cititorul și introdu cardul cu cipul înainte. Tokenul USB se pune direct în calculator. În acest moment nu ți se cere PIN-ul.

<GuideScreenshot src="/img/guide/linux/ro/connect.png" alt="Conectează cardul" steps={[{"x": 28.0, "y": 0.4, "w": 11.0, "h": 4.8, "text": "Deschide **Semnează**."}]} />

<GuideScreenshot src="/img/guide/linux/ro/sign-empty.png" alt="Conectează cardul" steps={[{"x": 36.3, "y": 6.8, "w": 27.3, "h": 25.5, "text": "Verifică numele de pe card. Punctul verde arată că poți semna."}, {"x": 45.78, "y": 59.83, "w": 8.43, "h": 1.74, "text": "Alege primul document."}]} />

> **Nu ai cititor?** Telefonul poate citi cardul în locul lui. Vezi [Semnează cu telefonul](./phone.md).
Mai departe: [Semnează un document](./signing.md).

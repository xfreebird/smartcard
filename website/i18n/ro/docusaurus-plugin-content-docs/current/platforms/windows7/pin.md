---
title: "Salvează sau schimbă PIN-ul — Windows 7, 8 și 8.1"
sidebar_label: "Salvează sau schimbă PIN-ul"
sidebar_position: 8
description: "Semnează fără să scrii PIN-ul de fiecare dată sau schimbă PIN-ul cardului ori al tokenului."
pagination_prev: "platforms/windows7/browser"
pagination_next: "platforms/windows7/saved-cards"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';
import GuideAnimation from '@site/src/components/GuideAnimation';

# Salvează sau schimbă PIN-ul

Semnează fără să scrii PIN-ul de fiecare dată sau schimbă PIN-ul cardului ori al tokenului.

<div className="guide-needs">

**Ai nevoie de**

- PIN-ul actual

</div>

<GuideAnimation src="/img/guide/windows7/ro/pin.gif" alt="Semnează fără să scrii PIN-ul de fiecare dată sau schimbă PIN-ul cardului ori al tokenului." />

## Salvează PIN-ul pe acest dispozitiv
Când semnezi, bifează opțiunea care salvează PIN-ul în contul tău Windows. Data viitoare alege PIN-ul salvat și confirmă cu amprenta. Dacă nu ai cititor de amprentă, poți permite folosirea PIN-ului salvat doar prin contul Windows. În acest caz, blochează calculatorul când pleci.

<GuideScreenshot src="/img/guide/windows7/ro/pin.png" alt="Salvează PIN-ul pe acest dispozitiv" steps={[{"x": 4.4, "y": 70.5, "w": 75.0, "h": 4.8, "text": "Păstrează PIN-ul pe acest dispozitiv, protejat."}]} />

Salvarea PIN-ului aici nu îl schimbă pe card. Îl poți șterge oricând din [cardurile salvate](./saved-cards.md) sau din setările tokenurilor USB.

## Schimbă PIN-ul
Conectează cardul sau tokenul, deschide meniul **⋯** al acestuia și alege schimbarea PIN-ului.

<GuideScreenshot src="/img/guide/windows7/ro/pin-change.png" alt="Schimbă PIN-ul" steps={[{"x": 4.4, "y": 26.8, "w": 91.0, "h": 9.3, "text": "Scrie PIN-ul pe care îl folosești acum."}, {"x": 4.4, "y": 39.1, "w": 91.0, "h": 9.3, "text": "Scrie PIN-ul nou, apoi repetă-l."}, {"x": 70.4, "y": 89.6, "w": 25.0, "h": 6.5, "text": "Confirmă și lasă cardul sau tokenul conectat până la final."}]} />

<GuideScreenshot src="/img/guide/windows7/ro/pin-changed.png" alt="Schimbă PIN-ul" steps={[]} />

| Dispozitiv | PIN-ul nou |
| --- | --- |
| Carte de identitate | Exact 8 cifre |
| Token ePass2003 sau SafeNet | Între 8 și 16 cifre |

Dacă PIN-ul era salvat aici, eSemnBun îl șterge pe cel vechi. Salvează-l pe cel nou când ți se propune.

## Ai uitat PIN-ul sau este blocat?
eSemnBun nu poate debloca un PIN. Nu încerca la întâmplare: fiecare încercare greșită te apropie de blocarea cardului.
- **Carte de identitate:** mergi la centrul de servicii publice care eliberează cărți de identitate.
- **Token USB:** contactează compania care l-a eliberat.

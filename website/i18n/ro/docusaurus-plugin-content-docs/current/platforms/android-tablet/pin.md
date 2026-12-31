---
title: "Salvează sau schimbă PIN-ul — Tabletă Android"
sidebar_label: "Salvează sau schimbă PIN-ul"
sidebar_position: 8
description: "Semnează fără să scrii PIN-ul de fiecare dată sau schimbă PIN-ul cardului ori al tokenului."
pagination_prev: "platforms/android-tablet/browser"
pagination_next: "platforms/android-tablet/saved-cards"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';
import GuideAnimation from '@site/src/components/GuideAnimation';

# Salvează sau schimbă PIN-ul

Semnează fără să scrii PIN-ul de fiecare dată sau schimbă PIN-ul cardului ori al tokenului.

<div className="guide-needs">

**Ai nevoie de**

- PIN-ul actual
- Pentru schimbarea PIN-ului: cardul într-un cititor USB, nu prin NFC

</div>

<GuideAnimation src="/img/guide/android-tablet/ro/pin.gif" alt="Semnează fără să scrii PIN-ul de fiecare dată sau schimbă PIN-ul cardului ori al tokenului." />

## Salvează PIN-ul pe acest dispozitiv
Când semnezi, activează **Ține minte PIN-ul** înainte să confirmi. Data viitoare confirmi cu amprenta, fața sau parola dispozitivului.

<GuideScreenshot src="/img/guide/android-tablet/ro/pin.png" alt="Salvează PIN-ul pe acest dispozitiv" steps={[{"x": 29, "y": 59.3, "w": 42, "h": 6.8, "text": "Păstrează PIN-ul pe acest dispozitiv, protejat."}]} />

Salvarea PIN-ului aici nu îl schimbă pe card. Îl poți șterge oricând din [cardurile salvate](./saved-cards.md) sau din setările tokenurilor USB.

## Schimbă PIN-ul
Conectează cardul sau tokenul, deschide meniul **⋯** al acestuia și alege schimbarea PIN-ului.

<GuideScreenshot src="/img/guide/android-tablet/ro/pin-change.png" alt="Schimbă PIN-ul" steps={[{"x": 30.81, "y": 30.67, "w": 6.1, "h": 1.67, "text": "Scrie PIN-ul pe care îl folosești acum."}, {"x": 31.1, "y": 40.67, "w": 4.94, "h": 1.43, "text": "Scrie PIN-ul nou, apoi repetă-l."}, {"x": 54.46, "y": 86.67, "w": 15.21, "h": 3.87, "text": "Confirmă și lasă cardul sau tokenul conectat până la final."}]} />

<GuideScreenshot src="/img/guide/android-tablet/ro/pin-changed.png" alt="Schimbă PIN-ul" steps={[]} />

| Dispozitiv | PIN-ul nou |
| --- | --- |
| Carte de identitate | Exact 8 cifre |
| Token ePass2003 sau SafeNet | Între 8 și 16 cifre |

Dacă PIN-ul era salvat aici, eSemnBun îl șterge pe cel vechi. Salvează-l pe cel nou când ți se propune.

## Ai uitat PIN-ul sau este blocat?
eSemnBun nu poate debloca un PIN. Nu încerca la întâmplare: fiecare încercare greșită te apropie de blocarea cardului.
- **Carte de identitate:** mergi la centrul de servicii publice care eliberează cărți de identitate.
- **Token USB:** contactează compania care l-a eliberat.

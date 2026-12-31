---
title: "Salvează sau schimbă PIN-ul — Tabletă Android"
sidebar_label: "Salvează sau schimbă PIN-ul"
sidebar_position: 8
description: "Semnează fără să scrii PIN-ul de fiecare dată sau schimbă PIN-ul cardului ori al tokenului."
pagination_prev: "platforms/android-tablet/browser"
pagination_next: "platforms/android-tablet/saved-cards"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Salvează sau schimbă PIN-ul

Semnează fără să scrii PIN-ul de fiecare dată sau schimbă PIN-ul cardului ori al tokenului.

<div className="guide-needs">

**Ai nevoie de**

- PIN-ul actual
- Pentru schimbarea PIN-ului: cardul într-un cititor USB, nu prin NFC

</div>

## Salvează PIN-ul pe acest dispozitiv
Când semnezi, activează **Ține minte PIN-ul** înainte să confirmi. Data viitoare confirmi cu amprenta, fața sau parola dispozitivului.

<GuideScreenshot src="/img/guide/android-tablet/ro/pin.png" alt="Salvează PIN-ul pe acest dispozitiv" steps={[{"text": "Păstrează PIN-ul pe acest dispozitiv, protejat."}]} />

Salvarea PIN-ului aici nu îl schimbă pe card. Îl poți șterge oricând din [cardurile salvate](./saved-cards.md) sau din setările tokenurilor USB.

## Schimbă PIN-ul
Conectează cardul sau tokenul, deschide meniul **⋯** al acestuia și alege schimbarea PIN-ului.

1. Scrie PIN-ul pe care îl folosești acum.
2. Scrie PIN-ul nou, apoi repetă-l.
3. Confirmă și lasă cardul sau tokenul conectat până la final.

| Dispozitiv | PIN-ul nou |
| --- | --- |
| Carte de identitate | Exact 8 cifre |
| Token ePass2003 sau SafeNet | Între 8 și 16 cifre |

Dacă PIN-ul era salvat aici, eSemnBun îl șterge pe cel vechi. Salvează-l pe cel nou când ți se propune.

## Ai uitat PIN-ul sau este blocat?
eSemnBun nu poate debloca un PIN. Nu încerca la întâmplare: fiecare încercare greșită te apropie de blocarea cardului.
- **Carte de identitate:** mergi la centrul de servicii publice care eliberează cărți de identitate.
- **Token USB:** contactează compania care l-a eliberat.

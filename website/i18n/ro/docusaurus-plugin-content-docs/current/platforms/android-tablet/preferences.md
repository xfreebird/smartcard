---
title: "Modifică setările — Tabletă Android"
sidebar_label: "Modifică setările"
description: "Alege cum semnezi, personalizează ștampila și găsește opțiunile de diagnosticare."
pagination_prev: "platforms/android-tablet/browser"
pagination_next: "platforms/android-tablet/help"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Modifică setările — Tabletă Android

[Ghidurile platformei](../android-tablet.md) · [Primii pași](./setup.md)

Alege cum semnezi, personalizează ștampila și găsește opțiunile de diagnosticare.

## Limbă, aspect, demonstrație și suport

Alege un card în [**Setări → Carduri și dispozitive**](../android-tablet/saved-cards.md) pentru a verifica certificatul, a adăuga fotografia sau a gestiona PIN-ul salvat. Poți sări peste fotografie și să semnezi imediat.

Lângă **Metodă implicită**, undele indică NFC, iar pictograma cardului indică cititorul. Apasă pe pictogramă ca să schimbi metoda. **Semnează** și **Browser** folosesc aceeași alegere. Schimbă cardul implicit în **Carduri salvate**.

<GuideScreenshot src="/img/guide/android-tablet/ro/cards-current.png" alt="Setări de semnare" caption="Setări de semnare" steps={[{"text": "Găsești cardurile salvate în secțiunea Semnare.", "x": 17, "y": 26}]} />

Schimbă limba și aspectul în Setări. În **Setări**, activează **Mod demonstrativ** și confirmă pentru a încerca aplicația cu carduri fictive și documente de exemplu. Rezultatele sunt simulări și nu reprezintă semnături valide. Dezactivează-l înainte de a semna cu propriul card.

### Personalizează ștampila

Deschide secțiunea **Ștampilă** din setări. Alege stema, opțiunea fără imagine sau o imagine personalizată. Selectează un fișier PNG, JPEG ori SVG simplu și verifică previzualizarea. Alege motivul semnării și dacă apare numele aplicației. Cererile de pe site-uri folosesc motivul standard.

### Verifică cititorul

În **Diagnosticare**, folosește raportul dispozitivului ca să verifici un cititor sau token fără PIN. Raportul identifică dispozitivele; semnarea necesită un profil acceptat și un certificat eligibil. Verifică raportul înainte de a-l trimite.

Dacă problema apare doar uneori, activează **Jurnal de diagnosticare** în aceeași secțiune, reproduce problema o dată și oprește înregistrarea. Verifică jurnalul înainte să îl trimiți. Îl poți șterge tot aici.

<GuideScreenshot src="/img/guide/android-tablet/ro/settings.png" alt="Diagnosticare și ajutor" caption="Diagnosticare și ajutor" steps={[{"text": "Verifică opțiunile de diagnosticare.", "x": 19, "y": 69}]} />

### Tokenuri USB în 0.2.28

Deschide **Setări → Carduri și dispozitive → Tokenuri USB**. Opțiunea stabilă **Tokenuri USB** controlează profilurile native separat de clienții instalați opționali. Este activă la o instalare nouă și păstrează o dezactivare explicită anterioară după actualizare. ePass2003 și IDPrime native nu necesită opțiunea experimentală.

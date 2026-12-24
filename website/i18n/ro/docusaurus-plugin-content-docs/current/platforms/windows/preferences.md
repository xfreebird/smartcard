---
title: "Modifică setările — Windows"
sidebar_label: "Modifică setările"
description: "Alege cum semnezi, personalizează ștampila și găsește opțiunile de diagnosticare."
pagination_prev: "platforms/windows/documents"
pagination_next: "platforms/windows/browser"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Modifică setările — Windows

[Ghidurile platformei](../windows.md) · [Instalare și conectarea cititorului](./setup.md)

Alege cum semnezi, personalizează ștampila și găsește opțiunile de diagnosticare.

## Configurări, PIN-uri și pictograma din zona de notificare

Alege un card în [**Setări → Carduri salvate**](../windows/saved-cards.md) pentru a verifica certificatul, a adăuga fotografia sau a gestiona PIN-ul salvat. Poți sări peste fotografie și să semnezi imediat.

Pictograma din zona de notificare oferă acces la aplicație și la acțiunile ei. Închiderea ferestrei principale poate lăsa eSemnBun pornit; folosește **Quit (Ieșire)** când vrei să îl oprești. În Configurări stabilește dacă se deschide la autentificare sau la introducerea unui cititor/card. Activează mai întâi opțiunea relevantă, apoi reconectează cititorul pentru a verifica comportamentul.

În **Setări**, activează **Mod demonstrativ** și confirmă pentru a încerca aplicația cu carduri fictive și documente de exemplu. Rezultatele sunt simulări și nu reprezintă semnături valide. Dezactivează-l înainte de a semna cu propriul card. În **Despre** găsești versiunea instalată și site-ul aplicației.

### Schimbă limba și aspectul

<GuideScreenshot src="/img/guide/windows/ro/settings-current.png" alt="Setări de semnare" caption="Setări de semnare" steps={[{"text": "Deschide Carduri salvate din Setări pentru a gestiona cardurile.", "x": 24, "y": 28}]} />

### Conexiune browser și cereri locale

<GuideScreenshot src="/img/guide/windows/ro/lower.png" alt="Conexiune browser și cereri locale" steps={[{"x": 24.631, "y": 18, "text": "Activează Conexiune browser pentru site-ul dorit pe acest computer."}, {"text": "Pentru o ștampilă pe documentele semnate online, deschide Ștampilă din Setări și activează opțiunea pentru site-uri."}]} />

### Găsește versiunea instalată

<GuideScreenshot src="/img/guide/windows/ro/about.png" alt="Găsește versiunea instalată" steps={[{"x": 61.162, "y": 32, "text": "Deschide Despre în Setări și notează versiunea instalată când raportezi o problemă."}]} />

### Personalizează ștampila

Deschide secțiunea **Ștampilă** din setări. Alege stema, opțiunea fără imagine sau o imagine personalizată. Selectează un fișier PNG, JPEG ori SVG simplu și verifică previzualizarea. Alege motivul semnării și dacă apare numele aplicației. Cererile de pe site-uri folosesc motivul standard.

<GuideScreenshot src="/img/guide/windows/ro/stamp-settings.png" alt="Setările ștampilei" caption="Setările ștampilei" steps={[{"text": "Alege imaginea de lângă textul ștampilei.", "x": 74, "y": 36}]} />

### Verifică cititorul

În **Diagnosticare**, folosește raportul dispozitivului ca să verifici cititorul fără PIN. Recunoașterea experimentală identifică tokenurile USB, dar nu activează semnarea cu ele. Verifică raportul înainte de a-l trimite.

Dacă problema apare doar uneori, activează **Jurnal de diagnosticare** în aceeași secțiune, reproduce problema o dată și oprește înregistrarea. Verifică jurnalul înainte să îl trimiți. Îl poți șterge tot aici.

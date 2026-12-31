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

Alege un card în [**Setări → Carduri și dispozitive**](../windows/saved-cards.md) pentru a verifica certificatul, a adăuga fotografia sau a gestiona PIN-ul salvat. Poți sări peste fotografie și să semnezi imediat.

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

În **Diagnosticare**, folosește raportul dispozitivului ca să verifici un cititor sau token fără PIN. Raportul identifică dispozitivele; semnarea necesită un profil acceptat și un certificat eligibil. Verifică raportul înainte de a-l trimite.

Dacă problema apare doar uneori, activează **Jurnal de diagnosticare** în aceeași secțiune, reproduce problema o dată și oprește înregistrarea. Verifică jurnalul înainte să îl trimiți. Îl poți șterge tot aici.

### Tokenuri USB în 0.2.28

Deschide **Setări → Carduri și dispozitive → Tokenuri USB**. Opțiunea stabilă **Tokenuri USB** controlează profilurile native separat de clienții instalați opționali. Este activă la o instalare nouă și păstrează o dezactivare explicită anterioară după actualizare. ePass2003 și IDPrime native nu necesită opțiunea experimentală.

Pe edițiile desktop compatibile, **Software client instalat** conține activări experimentale separate pentru profilul original SafeNet Java și ACS CryptoMate64. Software-ul compatibil trebuie să fie deja instalat. Când este disponibilă stocarea protejată, aceste căi oferă alegerea de a salva PIN-ul. Acesta se stochează doar după o operație reușită cu semnătură verificată. PIN-urile clienților salvate rămân separate de PIN-urile și rolurile tokenurilor native.

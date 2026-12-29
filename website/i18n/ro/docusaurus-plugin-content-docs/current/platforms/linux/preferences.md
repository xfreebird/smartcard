---
title: "Modifică setările — Linux"
sidebar_label: "Modifică setările"
description: "Alege cum semnezi, personalizează ștampila și găsește opțiunile de diagnosticare."
pagination_prev: "platforms/linux/browser"
pagination_next: "platforms/linux/approval"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Modifică setările — Linux

[Ghidurile platformei](../linux.md) · [Instalare și conectarea cititorului](./setup.md)

Alege cum semnezi, personalizează ștampila și găsește opțiunile de diagnosticare.

## Alege limba și aspectul

Alege un card în [**Preferințe → Carduri și dispozitive**](../linux/saved-cards.md) pentru a verifica certificatul, a adăuga fotografia sau a gestiona PIN-ul salvat. Poți sări peste fotografie și să semnezi imediat.

În **Preferințe → General**, activează **Mod demonstrativ** și confirmă pentru a încerca aplicația cu carduri fictive și documente de exemplu. Rezultatele sunt simulări și nu reprezintă semnături valide. Revino la fereastra inițială pentru a semna cu propriul card.

<GuideScreenshot src="/img/guide/linux/ro/settings-current.png" alt="Setări de semnare" caption="Setări de semnare" steps={[{"text": "Alege metoda de semnare și deschide Carduri salvate.", "x": 24, "y": 47}]} />

### Personalizează ștampila

Deschide secțiunea **Ștampilă** din setări. Alege stema, opțiunea fără imagine sau o imagine personalizată. Selectează un fișier PNG, JPEG ori SVG simplu și verifică previzualizarea. Alege motivul semnării și dacă apare numele aplicației. Cererile de pe site-uri folosesc motivul standard.

<GuideScreenshot src="/img/guide/linux/ro/stamp-settings.png" alt="Setările ștampilei" caption="Setările ștampilei" steps={[{"text": "Selectează imaginea pentru ștampilă.", "x": 74, "y": 40}]} />

### Verifică cititorul

În **Diagnosticare**, folosește raportul dispozitivului ca să verifici un cititor sau token fără PIN. Raportul identifică dispozitivele; semnarea necesită un profil acceptat și un certificat eligibil. Verifică raportul înainte de a-l trimite.

Dacă problema apare doar uneori, activează **Jurnal de diagnosticare** în aceeași secțiune, reproduce problema o dată și oprește înregistrarea. Verifică jurnalul înainte să îl trimiți. Îl poți șterge tot aici.

## Gestionează PIN-urile și accesul site-urilor

Deblochează portcheiul sistemului când ți se cere. Salvează PIN-ul doar în contul propriu. Pentru semnarea pe site-uri verifică conexiunea pentru browser în Preferințe și lasă aplicația deschisă.

<GuideScreenshot src="/img/guide/linux/ro/settings.png" alt="Preferințe" caption="Preferințe" steps={[{"text": "Deschide raportul dispozitivului din Diagnosticare.", "x": 16, "y": 46}]} />

### Tokenuri USB în 0.2.28

Deschide **Preferințe → Carduri și dispozitive → Tokenuri USB**. Opțiunea stabilă **Tokenuri USB** controlează profilurile native separat de clienții instalați opționali. Este activă la o instalare nouă și păstrează o dezactivare explicită anterioară după actualizare. ePass2003 și IDPrime native nu necesită opțiunea experimentală.

Pe edițiile desktop compatibile, **Software client instalat** conține activări experimentale separate pentru profilul original SafeNet Java și ACS CryptoMate64. Software-ul compatibil trebuie să fie deja instalat. Când este disponibilă stocarea protejată, aceste căi oferă alegerea de a salva PIN-ul. Acesta se stochează doar după o operație reușită cu semnătură verificată. PIN-urile clienților salvate rămân separate de PIN-urile și rolurile tokenurilor native.

## Păstrează aplicația disponibilă în fundal

Derulează în Preferințe la opțiunile de fundal și pornire. Rularea în fundal păstrează conexiunea browser după închiderea ferestrei. Pornirea la autentificare activează detectarea în fundal. Afișarea la introducerea cardului funcționează cât aplicația rulează; nu este un serviciu separat permanent.

<GuideScreenshot src="/img/guide/linux/ro/background.png" alt="Păstrează aplicația disponibilă în fundal" steps={[{"text": "Alege rularea în fundal și pornirea dacă sunt necesare.", "x": 68, "y": 42}, {"text": "Alege dacă introducerea cardului deschide aplicația pornită.", "x": 68, "y": 61}]} />

## Găsește versiunea și actualizează sigur

Deschide meniul aplicației → Despre eSemnBun pentru versiune și site. Folosește verificarea actualizărilor când este disponibilă ori canalul original al pachetului. Instalează un pachet compatibil; verificarea nu înlocuiește aplicația automat. Pentru suport oferă versiunile și cititorul, niciodată PIN-ul.

<GuideScreenshot src="/img/guide/linux/ro/about.png" alt="Găsește versiunea și actualizează sigur" steps={[{"text": "Deschide Despre eSemnBun.", "x": 58, "y": 49}, {"text": "Citește versiunea și site-ul înainte de suport.", "x": 50, "y": 56}]} />

## Deschide ajutorul și comenzile aplicației

Meniul aplicației oferă Preferințe, Despre, Verifică actualizările și Ieșire. Pentru ajutor online deschide [depanarea](/docs/troubleshooting). Închiderea ferestrei poate lăsa aplicația în fundal; alege Ieșire pentru oprire. Pentru automatizare continuă cu ghidul CLI Linux.

<GuideScreenshot src="/img/guide/linux/ro/menu.png" alt="Deschide ajutorul și comenzile aplicației" steps={[{"text": "Deschide meniul aplicației.", "x": 89, "y": 3}, {"text": "Alege Preferințe, Ajutor, actualizare sau Ieșire.", "x": 89, "y": 14}]} />

---
title: "Modifică setările — Mac"
sidebar_label: "Modifică setările"
description: "Alege cum semnezi, personalizează ștampila și găsește opțiunile de diagnosticare."
pagination_prev: "platforms/macos/browser"
pagination_next: "platforms/macos/automation"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Modifică setările — Mac

[Ghidurile platformei](../macos.md) · [Instalare și conectarea cititorului](./setup.md)

Alege cum semnezi, personalizează ștampila și găsește opțiunile de diagnosticare.

## Configurează limba, aspectul și descoperirea în sistem

În **Setări → General**, activează **Mod demonstrativ** și confirmă pentru a încerca aplicația cu carduri fictive și documente de exemplu. Rezultatele sunt simulări și nu reprezintă semnături valide. Dezactivează-l înainte de a semna cu propriul card. Tot aici poți schimba limba și aspectul aplicației.

Deschide **Setări → Carduri și tokenuri**. Alege **Dispozitive conectate** ca să vezi un card sau un token, să salvezi PIN-ul ori să asociezi un telefon. În **Tokenuri USB** gestionezi suportul și PIN-urile tokenurilor salvate. **Cărți de identitate salvate** conține actele păstrate pe acest Mac; folosește **Adaugă o carte de identitate** pentru a înregistra unul.

În **Setări → Ștampilă** poți activa și **Arată ștampila la semnarea pe site-uri**. Semnarea pe site-uri folosește motivul standard.

Pentru descoperirea Spotlight/Siri activează Găsește documentele semnate în Siri și Spotlight. Sunt expuse numai numele și datele PDF/XML-urilor semnate, lizibile și deținute de aplicație. Conținutul, identitatea din certificat și PIN-ul nu sunt indexate. În ediția independentă, fișierele arbitrare de lângă originale nu sunt eligibile; sunt eligibile numai importurile deținute de aplicație. Dezactivează opțiunea pentru eliminarea indexului.

<GuideScreenshot src="/img/guide/macos/ro/settings.png" alt="Configurări generale" caption="Aspectul anterior al configurărilor generale" steps={[{"text": "Alege limba și aspectul în General.", "x": 92, "y": 34.6}]} />

Alege un card în [**Setări → Carduri și tokenuri → Cărți de identitate salvate**](../macos/saved-cards.md) pentru a verifica certificatul, a adăuga fotografia sau a gestiona datele salvate. Pentru a vedea un card sau token conectat, a salva PIN-ul ori a asocia un telefon, deschide **Dispozitive conectate** în aceeași filă.

### Personalizează ștampila

Deschide secțiunea **Ștampilă** din setări. Alege stema, opțiunea fără imagine sau o imagine personalizată. Selectează un fișier PNG, JPEG ori SVG simplu și verifică previzualizarea. Alege motivul semnării și dacă apare numele aplicației. Cererile de pe site-uri folosesc motivul standard.

<GuideScreenshot src="/img/guide/macos/ro/stamp-settings.png" alt="Setările ștampilei" caption="Setările ștampilei" steps={[{"text": "Verifică imaginea în previzualizare.", "x": 74, "y": 48}]} />

### Verifică cititorul

În **Diagnosticare**, folosește raportul dispozitivului ca să verifici un cititor sau token fără PIN. Raportul identifică dispozitivele; semnarea necesită un profil acceptat și un certificat eligibil. Verifică raportul înainte de a-l trimite.

Dacă problema apare doar uneori, activează **Jurnal de diagnosticare** în aceeași secțiune, reproduce problema o dată și oprește înregistrarea. Verifică jurnalul înainte să îl trimiți. Îl poți șterge tot aici.

<GuideScreenshot src="/img/guide/macos/ro/diagnostics.png" alt="Diagnosticare în setările generale" caption="Diagnosticare în setările generale" steps={[{"text": "Verifică cititorul cu ajutorul raportului dispozitivului.", "x": 23, "y": 87}]} />

### Tokenuri USB în 0.2.28

Deschide **Setări → Carduri și tokenuri → Tokenuri USB**. Opțiunea stabilă **Tokenuri USB** controlează profilurile native separat de clienții instalați opționali. Este activă la o instalare nouă și păstrează o dezactivare explicită anterioară după actualizare. ePass2003 și IDPrime native nu necesită opțiunea experimentală.

Pe edițiile desktop compatibile, **Software client instalat** conține activări experimentale separate pentru profilul original SafeNet Java și ACS CryptoMate64. Software-ul compatibil trebuie să fie deja instalat. Când este disponibilă stocarea protejată, aceste căi oferă alegerea de a salva PIN-ul. Acesta se stochează doar după o operație reușită cu semnătură verificată. PIN-urile clienților salvate rămân separate de PIN-urile și rolurile tokenurilor native.

## Bara de meniu, pornirea, actualizările și ajutorul

1. Apasă pictograma eSemnBun din bara de meniu pentru fereastra principală, Configurări sau Despre. Închiderea ferestrei poate lăsa aplicația activă; alege **Ieșire** pentru oprire.
2. În **Configurări → General**, derulează la opțiunile de pornire. Activează **Pornește la autentificare** dacă dorești. Aprobările macOS sunt în **Configurări sistem → General → Elemente de autentificare**.
3. Activează **Deschide aplicația la conectarea cititorului sau introducerea cardului** la prima lansare sau în **Configurări → General** și aprobă elementul de fundal în configurările sistemului dacă macOS o cere. Un utilitar separat deschide apoi eSemnBun la introducerea cardului, chiar și după ieșire. Funcția este disponibilă atât în ediția Mac App Store, cât și în ediția independentă.
4. Pentru ediția independentă, folosește **Caută actualizări** și instalează DMG-ul nou. Copiile App Store se actualizează prin magazin. Păstrează același canal de distribuție.
5. În **Despre eSemnBun** găsești versiunea instalată; folosește Ajutor sau [Suport](/support), indicând versiunile aplicației/macOS, cititorul/adaptorul și pașii de reproducere. Nu trimite PIN-ul.

<GuideScreenshot src="/img/guide/macos/ro/onboarding.png" alt="Alege dacă aplicația pornește la autentificare sau se deschide la conectarea cititorului ori introducerea cardului. Poți schimba opțiunile mai târziu." steps={[{"text": "Alege dacă aplicația pornește la autentificare sau se deschide la conectarea cititorului ori introducerea cardului. Poți schimba opțiunile mai târziu.", "x": 36, "y": 51}]} />

<GuideScreenshot src="/img/guide/macos/ro/menu-bar.png" alt="Deschide eSemnBun din bara de meniu pentru a verifica starea cardului și a accesa documentele recente." steps={[{"text": "Verifică în bara de meniu ce card este activ și alege Semnează sau Verifică.", "x": 23, "y": 56}]} />

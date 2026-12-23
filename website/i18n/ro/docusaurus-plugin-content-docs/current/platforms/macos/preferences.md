---
title: "Modifică setările — Mac"
sidebar_label: "Modifică setările"
description: "Gestionează limba, aspectul, PIN-urile salvate, pornirea și actualizările."
pagination_prev: "platforms/macos/browser"
pagination_next: "platforms/macos/automation"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Modifică setările — Mac

[Ghidurile platformei](../macos.md) · [Instalare și conectarea cititorului](./setup.md)

Gestionează limba, aspectul, PIN-urile salvate, pornirea și actualizările.

## Configurează limba, aspectul și descoperirea în sistem

În **Setări → General** poți schimba limba și aspectul. Dezactivează modul demonstrativ înainte de a citi propriul card.

Pentru descoperirea Spotlight/Siri activează Găsește documentele semnate în Siri și Spotlight. Sunt expuse numai numele și datele PDF/XML-urilor semnate, lizibile și deținute de aplicație. Conținutul, identitatea din certificat și PIN-ul nu sunt indexate. În ediția independentă, fișierele arbitrare de lângă originale nu sunt eligibile; sunt eligibile numai importurile deținute de aplicație. Dezactivează opțiunea pentru eliminarea indexului.

<GuideScreenshot src="/img/guide/macos/ro/settings.png" alt="Alege limba interfeței." steps={[{"text": "Alege limba interfeței.", "x": 87, "y": 61}, {"text": "Alege aspectul aplicației.", "x": 88, "y": 69}, {"text": "Poți activa descoperirea documentelor semnate în Siri și Spotlight.", "x": 86, "y": 85}]} />

### Citește un card și salvează fotografia

După o semnare reușită, cardul apare în **Setări → Carduri salvate**, chiar dacă nu salvezi PIN-ul. Pentru a adăuga un card fără să semnezi, conectează un cititor compatibil. Nu ai nevoie de PIN-ul de semnare pentru a citi fotografia.

1. În **Carduri salvate**, apasă **Adaugă un card** în partea de sus. Introdu cardul și alege cititorul dacă sunt conectate mai multe.
2. Arată camerei spatele cardului, alege o fotografie a acestuia sau introdu numărul documentului, data nașterii și data expirării. Verifică cele trei valori.
3. Dacă ai scos cardul, introdu același card în cititor. Apasă **Citește cardul** și lasă-l în cititor. Verifică rezultatul și alege **Salvează fotografia și datele** dacă vrei o copie protejată pe acest Mac.

### Gestionează un card salvat

În **Pe acest Mac**, extinde un card. Verifică identificatorul cardului. Dacă apare **Certificat de semnătură**, extinde această secțiune pentru a verifica data expirării. Cardul ales pentru semnare rămâne același.

- La **Fotografie și date**, apasă **Previzualizare** pentru a deschide copia salvată fără a citi cipul. Folosește Touch ID sau parola Mac-ului când ți se cere. Poți deschide copia fără cardul fizic, chiar dacă aplicația afișează doar identificatorul cardului.
- Pentru o nouă citire, introdu același card, deschide detaliile din fila **Card** și alege **Citește de pe cip**. Aplicația poate folosi numărul documentului, data nașterii și data expirării din copia deblocată, fără să mai scanezi spatele cardului.
- Dacă nu ai salvat încă o copie, apasă **Adaugă date** și introdu cardul corespunzător în cititor.
- La **PIN pentru semnare**, introdu cardul corespunzător, apasă **Salvează PIN-ul** și introdu PIN-ul de două ori.

Apasă **…** lângă numele cardului pentru a deschide **Opțiuni pentru card**. Alege ce vrei să ștergi și confirmă.

- **Șterge PIN-ul salvat** păstrează cardul și celelalte date.
- **Șterge copia salvată** elimină fotografia și datele documentului, inclusiv valorile salvate anterior separat pentru citirea cipului.
- **Șterge datele salvate** apare dacă ai salvat doar cele trei valori pentru citirea cipului. Le poți folosi în continuare pentru a citi același card până când le ștergi.
- **Uită cardul** elimină cardul și toate datele sale salvate pe acest Mac. **Documentele semnate și fișierele exportate rămân acolo unde le-ai salvat.**

Dacă ai salvat mai multe PIN-uri, sub listă apare **Șterge toate PIN-urile**.

### Alege cât timp rămân deblocate datele

În partea de jos a paginii **Setări → Carduri salvate**, la **Păstrează datele deblocate**, alege **Cere de fiecare dată**, 1, 5, 15, 30 sau 60 de minute ori **Până la blocarea Mac-ului**. Intervalul implicit este de 15 minute de la prima deblocare a fiecărui card. Redeschiderea copiei nu prelungește intervalul. **Blochează acum** blochează toate copiile salvate. Setarea nu deblochează PIN-ul de semnare.

<GuideScreenshot src="/img/guide/macos/ro/saved-cards.png" alt="Cardurile salvate într-o versiune anterioară a aplicației eSemnBun." caption="Cardurile salvate într-o versiune anterioară a aplicației eSemnBun." steps={[{"text": "În versiunea actuală, deschide cardul din Carduri salvate pentru a găsi opțiunea Uită cardul.", "x": 87, "y": 37}]} />

## Bara de meniu, pornirea, actualizările și ajutorul

1. Apasă pictograma eSemnBun din bara de meniu pentru fereastra principală, Configurări sau Despre. Închiderea ferestrei poate lăsa aplicația activă; alege **Ieșire** pentru oprire.
2. În **Configurări → General**, derulează la opțiunile de pornire. Activează **Pornește la autentificare** dacă dorești. Aprobările macOS sunt în **Configurări sistem → General → Elemente de autentificare**.
3. Activează **Deschide aplicația la conectarea cititorului sau introducerea cardului** la prima lansare sau în **Configurări → General** și aprobă elementul de fundal în configurările sistemului dacă macOS o cere. Un utilitar separat deschide apoi eSemnBun la introducerea cardului, chiar și după ieșire. Funcția este disponibilă atât în ediția Mac App Store, cât și în ediția independentă.
4. Pentru ediția independentă, folosește **Caută actualizări** și instalează DMG-ul nou. Copiile App Store se actualizează prin magazin. Păstrează același canal de distribuție.
5. În **Despre eSemnBun** găsești versiunea instalată; folosește Ajutor sau [Suport](/support), indicând versiunile aplicației/macOS, cititorul/adaptorul și pașii de reproducere. Nu trimite PIN-ul.

<GuideScreenshot src="/img/guide/macos/ro/onboarding.png" alt="Alege dacă aplicația pornește la autentificare sau se deschide la conectarea cititorului ori introducerea cardului. Poți schimba opțiunile mai târziu." steps={[{"text": "Alege dacă aplicația pornește la autentificare sau se deschide la conectarea cititorului ori introducerea cardului. Poți schimba opțiunile mai târziu.", "x": 36, "y": 55}]} />

<GuideScreenshot src="/img/guide/macos/ro/menu-bar.png" alt="Deschide eSemnBun din bara de meniu pentru a verifica starea cardului și a accesa documentele recente." steps={[{"text": "Deschide eSemnBun din bara de meniu pentru a verifica starea cardului și a accesa documentele recente.", "x": 23, "y": 55}]} />

Modul demonstrativ normal este o opțiune intenționată în Configurări, cu date fictive și avertisment vizibil; nu produce semnături electronice valide.

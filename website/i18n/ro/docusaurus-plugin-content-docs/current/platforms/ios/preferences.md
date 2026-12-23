---
title: "Modifică setările — iPhone"
sidebar_label: "Modifică setările"
description: "Gestionează limba, aspectul, PIN-urile salvate, pornirea și actualizările."
pagination_prev: "platforms/ios/browser"
pagination_next: "platforms/ios/automation"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Modifică setările — iPhone

[Ghidurile platformei](../ios.md) · [Primii pași](./setup.md)

Gestionează limba, aspectul, PIN-urile salvate, pornirea și actualizările.

## Schimbă limba, aspectul și confidențialitatea

În **Setări**, modul demonstrativ folosește date fictive și nu produce semnături valide. Dezactivează-l pentru a citi propriul card.

Alege româna, engleza, rusa sau limba sistemului și aspectul Luminos, Întunecat sau Sistem. În Despre găsești versiunea instalată și legăturile de asistență. Activează ștampila PDF din browser dacă vrei o marcă vizibilă pentru solicitările acceptate.

<GuideScreenshot src="/img/guide/iphone/ro/cards-current.png" alt="Carduri și cititoare în Setări" steps={[{"text": "Carduri și cititoare în Setări", "x": 29, "y": 34}]} />

<GuideScreenshot src="/img/guide/iphone/ro/saved-cards.png" alt="Cardurile salvate într-o versiune anterioară a aplicației eSemnBun." caption="Cardurile salvate într-o versiune anterioară a aplicației eSemnBun." steps={[{"text": "În versiunea actuală, deschide cardul din Carduri salvate pentru a găsi opțiunea Uită cardul.", "x": 28, "y": 35}]} />

### Citește un card și salvează fotografia

După o semnare reușită, cardul apare în **Setări → Carduri salvate**, chiar dacă nu salvezi PIN-ul. Ține cardul la îndemână când îi citești fotografia prima dată. Nu ai nevoie de PIN-ul de semnare.

1. În **Carduri salvate**, apasă **Citește cardul** sau butonul plus. Alege **NFC** sau **Cititor de carduri**.
2. Scanează cele trei rânduri de pe spatele cardului, alege o fotografie a acestuia sau introdu manual numărul documentului, data nașterii și data expirării. Compară cele trei valori cu cele de pe card.
3. Pentru NFC, apasă **Citește prin NFC** și ține cardul lângă partea de sus a iPhone-ului până se încheie citirea. Dacă folosești cititorul, introdu același card și apasă **Citește prin cititor**.
4. Verifică fotografia și datele. Alege **Salvează fotografia și datele** dacă vrei o copie protejată pe acest dispozitiv. Cardul apare în **Carduri salvate** chiar dacă aplicația nu a putut citi certificatul de semnătură.

### Gestionează un card salvat

În **Carduri salvate**, apasă pe cardul dorit. Dacă numele coincid, verifică identificatorul cardului. La **PIN pentru semnare** vezi dacă PIN-ul este salvat. Dacă apare **Certificat de semnătură**, extinde această secțiune pentru a verifica data expirării.

La **Fotografie și date**, apasă **Citește cardul** dacă nu ai salvat încă o copie. Dacă ai o copie, apasă **Deblochează** și autentifică-te pe dispozitiv pentru a o deschide fără cardul fizic. Dacă ai deblocat deja copia, apasă **Vezi**.

După actualizare, cardurile salvate apar automat aici. Poți debloca fotografia chiar și fără certificatul de semnătură. Dacă vrei să adaugi certificatul, deschide cardul, apasă **Asociază cu cardul** și citește din nou același card. Dacă ai deblocat deja copia, aplicația poate completa cele trei câmpuri fără să mai scanezi spatele cardului. Nu ai nevoie de PIN-ul de semnare.

- **Șterge PIN-ul salvat** păstrează cardul și fotografia. PIN-ul de pe card nu se schimbă, iar un card blocat rămâne blocat.
- **Șterge copia salvată** din ecranul cu fotografia elimină doar fotografia și datele documentului.
- **Uită cardul** elimină de pe acest dispozitiv cardul, PIN-ul salvat și copiile asociate. **Documentele semnate rămân acolo unde le-ai salvat.**

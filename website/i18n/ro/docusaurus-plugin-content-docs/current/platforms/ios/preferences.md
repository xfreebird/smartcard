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

După o semnare reușită, cardul apare în **Setări → Carduri salvate**, chiar dacă nu salvezi PIN-ul. Poți adăuga cardul și citind fotografia și datele sale. Pentru această citire nu ai nevoie de PIN-ul de semnare.

1. În **Carduri salvate**, apasă **Citește cardul** sau **+**. Alege **NFC** sau **Cititor de carduri**.
2. Scanează cele trei rânduri de pe spatele cardului, alege o fotografie a acestuia sau introdu manual numărul documentului, data nașterii și data expirării. Compară cele trei valori cu cele de pe card.
3. Pentru NFC, apasă **Citește prin NFC** și ține cardul lângă partea de sus a iPhone-ului până se încheie citirea. Dacă folosești cititorul, introdu același card și apasă **Citește prin cititor**.
4. După o citire prin NFC, eSemnBun îți poate cere confirmarea înainte de a asocia certificatul de semnare. Confirmă doar dacă ai folosit același card pe tot parcursul citirii. Dacă certificatul este deja asociat cu acest document, aplicația nu mai cere confirmarea.
5. Verifică fotografia și datele. În timpul aceleiași citiri, eSemnBun verifică certificatul public de semnare al cardului. După confirmare, aplicația înregistrează automat certificatul și îl asociază cu copia salvată a aceluiași document, dacă există.
6. Butoanele **Închide** și **Salvează cardul** rămân vizibile când derulezi. Apasă **Salvează cardul** pentru a păstra o copie protejată a fotografiei și a datelor pe acest iPhone, chiar dacă aplicația nu a putut confirma certificatul. Apasă **Închide** pentru a ieși fără să salvezi o copie.

Când treci la altă aplicație, eSemnBun păstrează în memorie valorile introduse sau scanate și fotografia și datele citite de pe cip. Aceste date temporare se șterg când închizi ecranul cardului sau când aplicația pierde accesul la datele protejate de pe iPhone. Pentru a redeschide o copie salvată după ce revii în aplicație, autentifică-te din nou.

### Setează PIN-ul pe acest iPhone

După confirmarea certificatului, poți apăsa **Setează PIN-ul** imediat după citire sau mai târziu, deschizând cardul în **Setări → Carduri salvate**. Opțiunea apare dacă nu ai salvat deja PIN-ul acestui card. Poți salva PIN-ul fără să salvezi fotografia.

Introdu de două ori PIN-ul de semnare pe care îl folosești deja (4–8 cifre). Aplicația îl salvează în Portchei doar pe acest iPhone. **PIN-ul de pe cip rămâne neschimbat.** Poți folosi PIN-ul salvat atât prin NFC, cât și cu un cititor de carduri. Cardul îl verifică doar când semnezi.

### Gestionează un card salvat

Poți salva mai multe carduri. Fotografia salvată nu este suficientă pentru a semna.

În **Carduri salvate**, apasă pe cardul dorit. Dacă numele coincid, verifică identificatorul cardului. Rândul **PIN** arată dacă ai salvat PIN-ul. Dacă apare **Certificat de semnătură**, extinde această secțiune pentru a verifica data expirării.

La **Fotografie și date**, apasă **Citește cardul** dacă nu ai salvat încă o copie. Dacă ai o copie, apasă **Deblochează** și autentifică-te pe dispozitiv pentru a o deschide fără cardul fizic. Dacă ai deblocat deja copia, apasă **Vezi**.

După actualizare, cardurile salvate apar automat aici. Dacă o copie salvată nu are certificat de semnătură, selecteaz-o în **Carduri salvate** și apasă **Asociază cu cardul**. Citește din nou același card prin NFC sau cu un cititor conectat. Dacă ai deblocat copia, eSemnBun poate completa cele trei câmpuri fără să mai scanezi spatele cardului. Nu ai nevoie de PIN-ul de semnare.

- **Șterge PIN-ul salvat** păstrează cardul și fotografia. PIN-ul de pe card nu se schimbă, iar un card blocat rămâne blocat.
- **Șterge copia salvată** din ecranul cu fotografia elimină doar fotografia și datele documentului.
- **Uită cardul** elimină de pe acest dispozitiv cardul, PIN-ul salvat și copiile asociate. **Documentele semnate rămân acolo unde le-ai salvat.**

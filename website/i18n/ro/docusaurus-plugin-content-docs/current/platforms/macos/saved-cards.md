---
title: "Gestionează cardurile salvate — Mac"
sidebar_label: "Gestionează cardurile salvate"
description: "Citește și salvează fotografia, gestionează PIN-ul sau șterge un card."
pagination_prev: "platforms/macos/setup"
pagination_next: "platforms/macos/signing"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Gestionează cardurile salvate — Mac

[Ghidurile platformei](../macos.md) · [Instalare și conectarea cititorului](./setup.md)

Citește și salvează fotografia, gestionează PIN-ul sau șterge un card.

## Cardul, fotografia și PIN-ul

Poți semna fără a scana versoul cardului. Pentru citirea fotografiei și a datelor personale nu ai nevoie de PIN-ul de semnare.

<GuideScreenshot src="/img/guide/macos/ro/saved-cards.png" alt="Carduri salvate" caption="Carduri salvate" steps={[{"text": "Apasă Previzualizare pentru a debloca fotografia și datele salvate.", "x": 77, "y": 35}]} />

### Adaugă un card sau fotografia și datele sale

După ce semnezi cu succes folosind un cititor conectat la acest Mac, cardul apare în **Setări → Carduri salvate**, chiar dacă nu salvezi PIN-ul. Semnarea prin telefon nu adaugă automat cardul pe Mac.

Pentru a înregistra un card fără să semnezi, apasă **Adaugă un card**. Dacă apare deja în listă și nu are fotografie, extinde-l și apasă **Adaugă date**. În ambele cazuri poți alege **Cititor de carduri** sau **Telefon**. Alegerea schimbă metoda de semnare în toată aplicația. Nu ai nevoie de PIN-ul de semnare.

**Cititor de carduri**

1. Introdu cardul, alege cititorul dacă sunt conectate mai multe și apasă **Citește cardul** pentru a deschide scanerul.
2. Arată camerei spatele cardului, alege o fotografie a acestuia sau introdu numărul documentului, data nașterii și data expirării. Verifică cele trei valori.
3. Dacă ai scos cardul, introdu același card în cititor. Apasă din nou **Citește cardul** și lasă cardul în cititor până apare fotografia.

**Telefon**

1. Ține eSemnBun deschis pe telefonul asociat. Așteaptă stabilirea conexiunii și verifică ce card este selectat pe telefon. Mac-ul folosește certificatul de semnare transmis de telefon prin conexiunea activă.
2. Pentru a înregistra un card nou, apasă **Adaugă un card**. Mac-ul salvează doar certificatul de semnare și închide fereastra. Fotografia și PIN-ul rămân pe telefon.
3. Pentru a vedea apoi fotografia, extinde acel card în **Carduri salvate**. Dacă ai deja o copie pe Mac, alege **Previzualizare** și deblocheaz-o. În caz contrar, apasă **Adaugă date** și alege **Telefon**.
4. Pentru a solicita copia salvată pe iPhone, alege **Preia datele de pe iPhone**. Pe iPhone, verifică numele Mac-ului, aprobă transferul și autentifică-te.

Dacă ai citit cipul sau ai primit o copie de pe iPhone, verifică rezultatul. Alege **Salvează fotografia și datele** doar dacă vrei o copie protejată în Portchei pe acest Mac.

### Gestionează un card salvat

În **Pe acest Mac**, extinde un card. Verifică identificatorul cardului. Dacă apare **Certificat de semnătură**, extinde această secțiune pentru a verifica data expirării. Cardul ales pentru semnare rămâne același.

- La **Fotografie și date**, apasă **Previzualizare** pentru a deschide copia salvată fără a citi cipul. Folosește Touch ID sau parola Mac-ului când ți se cere. Poți deschide copia fără cardul fizic, chiar dacă aplicația afișează doar identificatorul cardului.
- Pentru o nouă citire, introdu același card, deschide detaliile din fila **Card** și alege **Citește de pe cip**. Aplicația poate folosi numărul documentului, data nașterii și data expirării din copia deblocată, fără să mai scanezi spatele cardului.
- Pentru a salva un **PIN pentru semnare** pe acest Mac, alege **Cititor de carduri**. Introdu cardul corespunzător, apasă **Salvează PIN-ul** și introdu PIN-ul de două ori. Când semnezi prin **Telefon**, PIN-ul rămâne pe telefon.

Apasă **…** lângă numele cardului pentru a deschide **Opțiuni pentru card**. Alege ce vrei să ștergi și confirmă.

- **Șterge PIN-ul salvat** păstrează cardul și celelalte date.
- **Șterge copia salvată** elimină fotografia și datele documentului, inclusiv valorile salvate anterior separat pentru citirea cipului.
- **Șterge datele salvate** apare dacă ai salvat doar cele trei valori pentru citirea cipului. Le poți folosi în continuare pentru a citi același card până când le ștergi.
- **Uită cardul** elimină cardul și toate datele sale salvate pe acest Mac. **Documentele semnate și fișierele exportate rămân acolo unde le-ai salvat.**

Dacă ai salvat mai multe PIN-uri, sub listă apare **Șterge toate PIN-urile**.

### Alege cât timp rămân deblocate datele

În partea de jos a paginii **Setări → Carduri salvate**, la **Păstrează datele deblocate**, alege **Cere de fiecare dată**, 1, 5, 15, 30 sau 60 de minute ori **Până la blocarea Mac-ului**. Intervalul implicit este de 15 minute de la prima deblocare a fiecărui card. Redeschiderea copiei nu prelungește intervalul. **Blochează acum** blochează toate copiile salvate. Setarea nu deblochează PIN-ul de semnare.

<GuideScreenshot src="/img/guide/macos/ro/identity.png" alt="Fotografia și datele documentului" caption="Fotografia și datele documentului" steps={[{"text": "Compară data expirării documentului cu data de pe card.", "x": 79, "y": 51}]} />

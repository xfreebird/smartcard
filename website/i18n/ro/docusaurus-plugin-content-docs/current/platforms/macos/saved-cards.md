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

După ce semnezi cu succes folosind un cititor conectat la acest Mac, cardul apare în **Setări → Carduri și tokenuri → Cărți de identitate salvate**, chiar dacă nu salvezi PIN-ul. Semnarea prin telefon nu adaugă automat cardul pe Mac.

Pentru a înregistra un card fără să semnezi, apasă **Adaugă o carte de identitate**. Dacă apare deja în listă și nu are fotografie, extinde-l și apasă **Adaugă date**. În ambele cazuri poți alege **Cititor de carduri** sau **Telefon**. Alegerea schimbă metoda de semnare în toată aplicația. Nu ai nevoie de PIN-ul de semnare.

**Cititor de carduri**

1. Introdu cardul, alege cititorul dacă sunt conectate mai multe și apasă **Citește cardul** pentru a deschide scanerul.
2. Arată camerei spatele cardului, alege o fotografie a acestuia sau introdu numărul documentului, data nașterii și data expirării. Verifică cele trei valori.
3. Dacă ai scos cardul, introdu același card în cititor. Apasă din nou **Citește cardul** și lasă cardul în cititor până apare fotografia.

**Telefon**

1. Ține eSemnBun deschis pe telefonul asociat. Așteaptă stabilirea conexiunii și verifică ce card este selectat pe telefon. Mac-ul folosește certificatul de semnare transmis de telefon prin conexiunea activă.
2. Pentru a înregistra un card nou, apasă **Adaugă o carte de identitate**. Mac-ul salvează doar certificatul de semnare și închide fereastra. Fotografia și PIN-ul rămân pe telefon.
3. Pentru a vedea apoi fotografia, extinde acel card în **Cărți de identitate salvate**. Dacă ai deja o copie pe Mac, alege **Previzualizare** și deblocheaz-o. În caz contrar, apasă **Adaugă date** și alege **Telefon**.
4. Pentru a solicita copia salvată pe iPhone, alege **Preia datele de pe iPhone**. Pe iPhone, verifică numele Mac-ului, aprobă transferul și autentifică-te.

Dacă ai citit cipul sau ai primit o copie de pe iPhone, verifică rezultatul. Alege **Salvează fotografia și datele** doar dacă vrei o copie protejată în Portchei pe acest Mac.

### Gestionează un card salvat

În **Pe acest Mac**, extinde un card. Verifică identificatorul cardului. Dacă apare **Certificat de semnătură**, extinde această secțiune pentru a verifica data expirării. Cardul ales pentru semnare rămâne același.

- La **Fotografie și date**, apasă **Previzualizare** pentru a deschide copia salvată fără a citi cipul. Folosește Touch ID sau parola Mac-ului când ți se cere. Poți deschide copia fără cardul fizic, chiar dacă aplicația afișează doar identificatorul cardului.
- Pentru o nouă citire, introdu același card, deschide detaliile din fila **Card** și alege **Citește de pe cip**. Aplicația poate folosi numărul documentului, data nașterii și data expirării din copia deblocată, fără să mai scanezi spatele cardului.
- Pentru a salva un **PIN pentru semnare** pe acest Mac, deschide **Setări → Carduri și tokenuri → Dispozitive conectate**, selectează cardul corespunzător și apasă **Salvează PIN-ul**. Introdu PIN-ul de două ori. Când semnezi prin **Telefon**, PIN-ul rămâne pe telefon.

Apasă **…** lângă numele cardului pentru a deschide **Opțiuni pentru card**. Alege ce vrei să ștergi și confirmă.

- **Șterge PIN-ul salvat** păstrează cardul și celelalte date.
- **Șterge copia salvată** elimină fotografia și datele documentului, inclusiv valorile salvate anterior separat pentru citirea cipului.
- **Șterge datele salvate** apare dacă ai salvat doar cele trei valori pentru citirea cipului. Le poți folosi în continuare pentru a citi același card până când le ștergi.
- **Uită cardul** elimină cardul și toate datele sale salvate pe acest Mac. **Documentele semnate și fișierele exportate rămân acolo unde le-ai salvat.**

Dacă ai salvat mai multe PIN-uri, sub listă apare **Șterge toate PIN-urile**.

### Alege cât timp rămân deblocate datele

În partea de jos a paginii **Setări → Carduri și tokenuri → Cărți de identitate salvate**, la **Păstrează datele deblocate**, alege **Cere de fiecare dată**, 1, 5, 15, 30 sau 60 de minute ori **Până la blocarea Mac-ului**. Intervalul implicit este de 15 minute de la prima deblocare a fiecărui card. Redeschiderea copiei nu prelungește intervalul. **Blochează acum** blochează toate copiile salvate. Setarea nu deblochează PIN-ul de semnare.

<GuideScreenshot src="/img/guide/macos/ro/identity.png" alt="Fotografia și datele documentului" caption="Fotografia și datele documentului" steps={[{"text": "Compară data expirării documentului cu data de pe card.", "x": 79, "y": 51}]} />

### PIN-uri de token USB salvate

Când este disponibilă stocarea protejată, salvarea PIN-ului unui token nativ este opțională și rămâne dezactivată până o alegi. Datele salvate aparțin tokenului, certificatului și rolului PIN exact: **PIN utilizator** și **PIN de semnare** rămân separate chiar dacă valorile coincid. Verifică rolul și certificatul înainte de aprobare. Un PIN separat de semnare permite un document per operație. Gestionează sau șterge PIN-urile tokenurilor din pagina **Tokenuri USB** a setărilor, inclusiv cu tokenul deconectat. Ștergerea unui PIN salvat nu schimbă PIN-ul tokenului.

Deschide **Setări → Carduri și tokenuri → Dispozitive conectate** pentru a salva PIN-ul din detaliile tokenului conectat sau salvează-l după o semnare reușită. Un PIN salvat manual este marcat neverificat până este acceptat de token într-o semnătură reușită. Reutilizarea necesită autentificarea pe dispozitiv.

### PIN-uri pentru clienți instalați

Când este disponibilă stocarea protejată, solicitările clienților desktop instalați oferă și ele alegerea de a salva PIN-ul. Acesta se stochează doar după o operație reușită cu semnătură verificată. Înregistrările rămân separate de PIN-urile și rolurile tokenurilor native. Reutilizarea nu omite aprobarea cererii sau accesul protejat. Integrarea SAC MPass candidată nu este încă disponibilă într-o versiune lansată și are propria înregistrare; fiecare autentificare necesită consimțământ nou și acces protejat.

### Schimbă PIN-ul eID

Pentru un eID eligibil aflat într-un cititor conectat la acest dispozitiv, deschide **Opțiuni card → Schimbă PIN-ul** pentru cardul selectat. Acțiunea este disponibilă și din setările sau detaliile sale. Schimbarea PIN-ului tokenurilor nu este disponibilă în eSemnBun.

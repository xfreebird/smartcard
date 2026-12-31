---
title: "Gestionează cardurile salvate — Tabletă Android"
sidebar_label: "Gestionează cardurile salvate"
description: "Citește și salvează fotografia, gestionează PIN-ul sau șterge un card."
pagination_prev: "platforms/android-tablet/setup"
pagination_next: "platforms/android-tablet/signing"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Gestionează cardurile salvate — Tabletă Android

[Ghidurile platformei](../android-tablet.md) · [Primii pași](./setup.md)

Citește și salvează fotografia, gestionează PIN-ul sau șterge un card.

## Cardul, fotografia și PIN-ul

Poți semna fără a scana versoul cardului. Pentru citirea fotografiei și a datelor personale nu ai nevoie de PIN-ul de semnare.

Deschide **Setări → Carduri și dispozitive**. După o semnare reușită, aplicația înregistrează cardul chiar dacă nu salvezi PIN-ul. Ca să adaugi un card fără să semnezi, apasă **Adaugă un card** dacă lista este goală sau **+** pentru încă un card. Pentru un card deja înregistrat, alege cardul și deschide **Fotografie și date**.

<GuideScreenshot src="/img/guide/android-tablet/ro/saved-cards.png" alt="Carduri salvate" caption="Carduri salvate" steps={[{"text": "Alege un card ca să vezi ce ai salvat pe dispozitiv.", "x": 18, "y": 16}]} />

### Citește și salvează

Scanează toate cele trei rânduri din partea de jos a versoului. Poți alege și o fotografie sau introduce manual cele trei valori de pe fața cardului. Verifică numărul documentului, data nașterii și **data expirării documentului**. Certificatul de semnare poate expira la altă dată.

**NFC.** Alege **Citește prin NFC** și ține cardul nemișcat lângă dispozitiv. Dacă aplicația cere să citească certificatul de semnare, apropie din nou același card. Certificatul asociază copia cu acel card de semnare.

**Cititor de carduri.** Conectează cititorul, introdu același card și alege **Citește prin cititor**. Lasă cardul în cititor până apare rezultatul.

Verifică previzualizarea. Apasă **Salvează cardul** pentru a păstra o copie protejată pe dispozitiv. **Închide** iese fără a salva. După salvare, deblochează copia ca să o vezi fără cardul fizic, să copiezi o valoare sau să exporți fotografia în Fișiere ori Poze. Fotografia exportată rămâne în afara aplicației.

<GuideScreenshot src="/img/guide/android-tablet/ro/identity.png" alt="Fotografia și datele documentului" caption="Fotografia și datele documentului" steps={[{"text": "Compară data expirării documentului cu data de pe card.", "x": 79, "y": 34}]} />

### Alege cardul și gestionează PIN-ul

Primul card cu certificat de semnare devine implicit. Deschide alt card înregistrat și apasă **Setează implicit**. **Semnează** și **Browser** folosesc aceeași metodă și același card. La semnare ai nevoie de cardul fizic.

După înregistrarea certificatului, deschide **PIN** și alege **Setează PIN-ul** pentru a salva PIN-ul de semnare pe care îl ai deja. PIN-ul de pe card rămâne neschimbat. Cardul îl verifică la semnare.

După actualizare, verifică lista înainte să adaugi din nou cardul. Dacă o copie mai veche nu are certificat de semnare, citește același card pentru a le asocia. Numele titularului nu identifică singur cardul.

Dacă ștergi PIN-ul salvat, păstrezi cardul și fotografia. Ștergerea copiei salvate elimină fotografia și datele personale. Dacă elimini cardul, ștergi și PIN-ul salvat și toate datele asociate de pe dispozitiv. Documentele semnate și fotografiile exportate rămân unde le-ai salvat.

### PIN-uri de token USB salvate

Când este disponibilă stocarea protejată, salvarea PIN-ului unui token nativ este opțională și rămâne dezactivată până o alegi. Datele salvate aparțin tokenului, certificatului și rolului PIN exact: **PIN utilizator** și **PIN de semnare** rămân separate chiar dacă valorile coincid. Verifică rolul și certificatul înainte de aprobare. Un PIN separat de semnare permite un document per operație. Gestionează sau șterge PIN-urile tokenurilor din pagina **Tokenuri USB** a setărilor, inclusiv cu tokenul deconectat. Ștergerea unui PIN salvat nu schimbă PIN-ul tokenului.

PIN-ul se salvează doar după o semnătură reușită. Reutilizarea necesită autentificarea pe dispozitiv când este disponibilă.

### Schimbă PIN-ul eID

Pentru un eID eligibil aflat într-un cititor conectat la acest dispozitiv, deschide **Opțiuni card → Schimbă PIN-ul** pentru cardul selectat. Acțiunea este disponibilă și din setările sau detaliile sale. Schimbarea PIN-ului tokenurilor nu este disponibilă în eSemnBun.

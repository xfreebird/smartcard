---
title: "Gestionează cardurile salvate — Windows"
sidebar_label: "Gestionează cardurile salvate"
description: "Citește și salvează fotografia, gestionează PIN-ul sau șterge un card."
pagination_prev: "platforms/windows/setup"
pagination_next: "platforms/windows/signing"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Gestionează cardurile salvate — Windows

[Ghidurile platformei](../windows.md) · [Instalare și conectarea cititorului](./setup.md)

Citește și salvează fotografia, gestionează PIN-ul sau șterge un card.

## Cardul, fotografia și PIN-ul

Poți semna fără a scana versoul cardului. Pentru citirea fotografiei și a datelor personale nu ai nevoie de PIN-ul de semnare.

Deschide **Setări → Carduri salvate**. Alege un card cu care ai semnat sau selectează **Adaugă un card** cu cardul introdus în cititor. Verifică numele și certificatul înainte să continui.

<GuideScreenshot src="/img/guide/windows/ro/saved-cards.png" alt="Carduri salvate" caption="Carduri salvate" steps={[{"text": "Alege Previzualizare pentru a deschide copia salvată.", "x": 84, "y": 31}]} />

### Adaugă fotografia și datele

Deschide fotografia și datele cardului. Alege cititorul pentru a citi cipul.

Scanează toate cele trei rânduri din partea de jos a versoului. Poți alege și o fotografie sau introduce manual cele trei valori de pe fața cardului. Verifică numărul documentului, data nașterii și **data expirării documentului**. Certificatul de semnare poate expira la altă dată.

Pune același card înapoi în cititor. Pornește citirea, verifică fotografia și decide dacă salvezi copia. Pentru a folosi telefonul asociat, alege cardul pe telefon, solicită datele salvate și aprobă transferul pe telefon.

<GuideScreenshot src="/img/guide/windows/ro/identity.png" alt="Fotografia și datele documentului" caption="Fotografia și datele documentului" steps={[{"text": "Compară data expirării documentului cu data de pe card.", "x": 79, "y": 43}]} />

### Salvează PIN-ul de semnare

Alege **Salvează PIN-ul** pentru card și introdu de două ori PIN-ul de semnare actual. Windows Hello protejează PIN-ul salvat pe acest computer. Salvarea nu modifică PIN-ul de pe card. Cardul îl verifică la semnare.

După actualizare, caută mai întâi cardul în listă. Dacă vezi doar un PIN salvat sau o copie mai veche, introdu același card în cititor pentru ca aplicația să-i poată identifica certificatul de semnare. Verifică titularul înainte de a face modificări.

### Vezi sau elimină un card

Poți debloca o copie fără card. Copiază valorile pe rând sau exportă fotografia într-un fișier. Sub listă alege durata deblocării ori blochează datele imediat după consultare. PIN-ul de semnare este protejat separat. Pentru a-l salva pe computer, introdu cardul corespunzător, alege opțiunea PIN și introdu PIN-ul existent.

Dacă ștergi PIN-ul salvat, păstrezi cardul și fotografia. Ștergerea copiei salvate elimină fotografia și datele personale. Dacă elimini cardul, ștergi și PIN-ul salvat și toate datele asociate de pe dispozitiv. Documentele semnate și fotografiile exportate rămân unde le-ai salvat.

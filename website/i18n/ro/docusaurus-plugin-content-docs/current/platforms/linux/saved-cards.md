---
title: "Gestionează cardurile salvate — Linux"
sidebar_label: "Gestionează cardurile salvate"
description: "Citește și salvează fotografia, gestionează PIN-ul sau șterge un card."
pagination_prev: "platforms/linux/setup"
pagination_next: "platforms/linux/signing"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Gestionează cardurile salvate — Linux

[Ghidurile platformei](../linux.md) · [Instalare și conectarea cititorului](./setup.md)

Citește și salvează fotografia, gestionează PIN-ul sau șterge un card.

## Cardul, fotografia și PIN-ul

Poți semna fără a scana versoul cardului. Pentru citirea fotografiei și a datelor personale nu ai nevoie de PIN-ul de semnare.

Deschide **Preferințe → Semnare → Carduri salvate**. Alege un card cu care ai semnat sau selectează **Adaugă un card** cu cardul introdus în cititor. Verifică numele și certificatul înainte să continui.

<GuideScreenshot src="/img/guide/linux/ro/saved-pins.png" alt="Carduri salvate" caption="Carduri salvate" steps={[{"text": "Alege Vezi detaliile pentru a debloca fotografia salvată.", "x": 18, "y": 28}]} />

### Adaugă fotografia și datele

Deschide fotografia și datele cardului. Alege cititorul pentru a citi cipul.

Scanează toate cele trei rânduri din partea de jos a versoului. Poți alege și o fotografie sau introduce manual cele trei valori de pe fața cardului. Verifică numărul documentului, data nașterii și **data expirării documentului**. Certificatul de semnare poate expira la altă dată.

Dacă aplicația solicită recunoașterea textului, instalează Tesseract 5 cu datele pentru limba engleză. Poți introduce valorile manual și fără Tesseract.

Pune același card înapoi în cititor. Pornește citirea, verifică fotografia și decide dacă salvezi copia. Pentru a folosi telefonul asociat, alege cardul pe telefon, solicită datele salvate și aprobă transferul pe telefon.

<GuideScreenshot src="/img/guide/linux/ro/identity.png" alt="Fotografia și datele documentului" caption="Fotografia și datele documentului" steps={[{"text": "Compară data expirării documentului cu data de pe card.", "x": 79, "y": 74}]} />

### Salvează PIN-ul de semnare

Lasă cardul în cititor și alege **Setează PIN-ul**. Introdu PIN-ul de semnare existent și deblochează portcheiul sistemului dacă ți se cere. Salvarea nu modifică PIN-ul de pe card. Cardul îl verifică la semnare.

După actualizare, caută mai întâi cardul în listă. Dacă vezi doar un PIN salvat sau o copie mai veche, introdu același card în cititor pentru ca aplicația să-i poată identifica certificatul de semnare. Verifică titularul înainte de a face modificări.

### Vezi sau elimină un card

Poți debloca o copie fără card. Copiază valorile pe rând sau exportă fotografia într-un fișier. Sub listă alege durata deblocării ori blochează datele imediat după consultare. PIN-ul de semnare este protejat separat. Pentru a-l salva pe computer, introdu cardul corespunzător, alege opțiunea PIN și introdu PIN-ul existent.

Dacă ștergi PIN-ul salvat, păstrezi cardul și fotografia. Ștergerea copiei salvate elimină fotografia și datele personale. Dacă elimini cardul, ștergi și PIN-ul salvat și toate datele asociate de pe dispozitiv. Documentele semnate și fotografiile exportate rămân unde le-ai salvat.

Deschide meniul cardului preferat și setează-l ca implicit. Dacă portcheiul sistemului este blocat, deblochează-l înainte să salvezi PIN-ul.

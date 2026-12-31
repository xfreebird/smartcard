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

Deschide **Preferințe → Carduri și dispozitive**. Alege un card cu care ai semnat sau selectează **Adaugă un card** cu cardul introdus în cititor. Verifică numele și certificatul înainte să continui.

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

### PIN-uri de token USB salvate

Când este disponibilă stocarea protejată, salvarea PIN-ului unui token nativ este opțională și rămâne dezactivată până o alegi. Datele salvate aparțin tokenului, certificatului și rolului PIN exact: **PIN utilizator** și **PIN de semnare** rămân separate chiar dacă valorile coincid. Verifică rolul și certificatul înainte de aprobare. Un PIN separat de semnare permite un document per operație. Gestionează sau șterge PIN-urile tokenurilor din pagina **Tokenuri USB** a setărilor, inclusiv cu tokenul deconectat. Ștergerea unui PIN salvat nu schimbă PIN-ul tokenului.

PIN-ul se salvează în Secret Service doar după o semnătură reușită. Reutilizarea necesită confirmare locală explicită; nu promite o solicitare separată de deblocare a sistemului.

### PIN-uri pentru clienți instalați

Când este disponibilă stocarea protejată, solicitările clienților desktop instalați oferă și ele alegerea de a salva PIN-ul. Acesta se stochează doar după o operație reușită cu semnătură verificată. Înregistrările rămân separate de PIN-urile și rolurile tokenurilor native. Reutilizarea nu omite aprobarea cererii sau accesul protejat. Integrarea SAC MPass candidată nu este încă disponibilă într-o versiune lansată și are propria înregistrare; fiecare autentificare necesită consimțământ nou și acces protejat.

### Schimbă PIN-ul eID

Pentru un eID eligibil aflat într-un cititor conectat la acest dispozitiv, deschide **Opțiuni card → Schimbă PIN-ul** pentru cardul selectat. Acțiunea este disponibilă și din setările sau detaliile sale. Schimbarea PIN-ului tokenurilor nu este disponibilă în eSemnBun.

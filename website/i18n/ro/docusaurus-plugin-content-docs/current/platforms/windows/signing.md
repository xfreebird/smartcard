---
title: "Semnează documente — Windows"
sidebar_label: "Semnează documente"
description: "Adaugă fișiere, alege formatul și ștampila, aprobă și salvează rezultatul."
pagination_prev: "platforms/windows/saved-cards"
pagination_next: "platforms/windows/verification"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Semnează documente — Windows

[Ghidurile platformei](../windows.md) · [Instalare și conectarea cititorului](./setup.md)

Adaugă fișiere, alege formatul și ștampila, aprobă și salvează rezultatul.

## Semnează documente din aplicație sau Explorer

În **Sign (Semnează)**, trage documentele în zona cu contur întrerupt sau alege **Choose files… (Alege fișiere…)**. Dacă ediția instalată oferă integrare în meniul contextual Explorer, poți trimite și fișierele selectate din Explorer în eSemnBun.

1. Adaugă fișierele și verifică formatul afișat lângă fiecare.
2. Pentru PDF folosește **PAdES-T** ca să încorporezi semnătura în PDF. XAdES produce XML; XML-ul detașat trebuie păstrat împreună cu documentul original.
3. Confirmă identitatea selectată, alege **Sign (Semnează)** și verifică cererea de autorizare înainte să introduci PIN-ul cardului sau să autentifici o intrare salvată.
4. Ține cititorul conectat până la finalizare. Folosește acțiunile rezultatului pentru a deschide sau localiza fișierele produse.

Autorizarea lotului se aplică listei de documente aprobate și cardului selectat. Dacă un element eșuează, citește eroarea înainte de a reîncerca. Nu confunda rezultatele finalizate cu intrările nesemnate. Consultă [formatele de semnare și erorile](/docs/signing).

### Pregătește lotul de semnare

<GuideScreenshot src="/img/guide/windows/ro/queue.png" alt="Pregătește lotul de semnare" steps={[{"x": 90.59, "y": 71, "text": "Alege fișierele sau trage-le în zona punctată."}, {"x": 33.764, "y": 54, "text": "Verifică formatul; folosește Ștampilă dezactivată pentru o ștampilă PDF opțională."}, {"x": 88.561, "y": 96, "text": "Verifică cardul selectat și alege Semnează pentru lotul afișat."}]} />

### Poziționează ștampila PDF vizibilă

<GuideScreenshot src="/img/guide/windows/ro/stamp.png" alt="Poziționează ștampila PDF vizibilă" steps={[{"x": 18.542, "y": 85, "text": "Mută și redimensionează ștampila în previzualizarea PDF. Textul urmează limba aplicației."}, {"x": 69.28, "y": 34, "text": "Alege pagina selectată sau toate paginile; opțional, aplică poziția tuturor PDF-urilor din listă."}, {"x": 93.635, "y": 96, "text": "Alege Aplică pentru a salva poziția înainte de semnare."}]} />

### Verifică autorizarea semnării

<GuideScreenshot src="/img/guide/windows/ro/pin.png" alt="Verifică autorizarea semnării" steps={[{"x": 50, "y": 41, "text": "Verifică identitatea selectată și lista completă de documente."}, {"x": 50, "y": 64, "text": "Introdu PIN-ul de semnare al cardului fizic doar după verificarea cererii. Nu ghici și nu repeta automat."}]} />

### Găsește rezultatele finalizate

<GuideScreenshot src="/img/guide/windows/ro/success.png" alt="Găsește rezultatele finalizate" steps={[{"text": "Deschide fișierul direct din rândul său.", "x": 80, "y": 21}, {"text": "Folosește butonul cu dosar pentru a localiza fișierul salvat.", "x": 90, "y": 21}]} />

### Pagini de dimensiuni diferite

Alege o pagină, toate paginile sau un interval. Dacă PDF-ul conține pagini verticale și orizontale, verifică fiecare pagină selectată în previzualizare. Mută ștampila de pe text și redimensioneaz-o din colț. Imaginea își păstrează proporțiile. [Alege o imagine proprie](../windows/preferences.md) în setări. Ștampila vizibilă singură nu dovedește cine a semnat.

Ca să muți ștampila pe o singură pagină din cele selectate, dezactivează **Același loc pe fiecare pagină**. Deschide pagina și mută ștampila. Lasă opțiunea activată dacă vrei să muți toate ștampilele împreună.

## Semnează cu cardul de la telefon

Dacă nu ai un cititor pe computer, citește cardul cu telefonul asociat. Acesta trimite semnătura prin Bluetooth. Documentele rămân pe computer. Introdu PIN-ul de semnare doar pe telefon.

Ai nevoie de Bluetooth pe ambele dispozitive și de eSemnBun pe un telefon care poate semna cu cardul tău: un iPhone sau un telefon Android cu NFC ori cu cititor USB.

1. Deschide **Semnează** și alege **Telefon** în alegerea **Cititor de carduri / Telefon** din rândul de titlu al paginii Semnează. Prima dată, alege **Conectează un telefon…**. Pornește Bluetooth; dacă sistemul întreabă, permite aplicației eSemnBun să îl folosească.
2. Computerul afișează un cod de conectare. Pe iPhone, deschide Camera, îndreapt-o spre cod și deschide legătura eSemnBun. Pe Android, deschide eSemnBun, apoi **Setări → Semnează pe un computer → Conectează un computer** și scanează codul acolo. Codul este valabil cinci minute și poate fi folosit o singură dată.
3. Confirmă pe telefon, apoi tastează pe telefon cele șase cifre pe care computerul le afișează acum. Conectează doar un telefon pe care îl ții în mână.
4. Ține eSemnBun deschis pe telefon cât semnezi. Linia de stare de sub card trece de la **Deschide eSemnBun pe ‹telefon›** la **‹telefon› este conectat**. Cardul afișat este cel ales pe telefon.
5. Adaugă documente și semnează ca de obicei. Urmărește linia de stare: **Confirmă pe telefon**, **Apropie cardul de telefon**, apoi **Se semnează…**. Pentru mai multe documente, telefonul cere PIN-ul o singură dată și cardul o dată pentru fiecare document.

Telefonul răspunde doar cât eSemnBun este deschis pe ecranul lui. Dacă este blocat sau altă aplicație este în față, legătura se încheie și computerul anunță acest lucru; deschide aplicația pe telefon și încearcă din nou. Un PIN greșit nu este reîncercat automat niciodată.

Cât timp este ales **Telefon**, site-urile care semnează prin eSemnBun primesc cardul de pe telefon, și numai pe acesta: în **Browser** și în alt browser de pe acest computer. Cererea apare pe telefon cu site-ul lângă numele computerului. Aprob-o și tastează PIN-ul acolo; pe computer nu se cere nimic. Pentru mai multe documente de pe același site telefonul întreabă o singură dată, apoi cere cardul o dată pentru fiecare document. Ține fereastra eSemnBun deschisă pe computer: cu fereastra închisă telefonul nu este căutat. O cerere locală de automatizare (MCP) urmează aceeași alegere: verifică și aprobă PDF-ul pe computer, apoi confirmă pe telefon și tastează PIN-ul acolo. Decriptarea fișierelor are nevoie în continuare de un cititor de carduri la acest computer.

Pentru a elimina un telefon, folosește **Opțiuni pentru telefon** de lângă alegere sau **Setări → Telefon pentru semnare**, apoi **Uită ‹telefon›**. Pe telefon, deschide **Setări → Semnează pe un computer** și alege **Uită** în dreptul acestui computer. Când uiți ultimul telefon, se șterge și cheia de conectare a acestui computer.

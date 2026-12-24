---
title: "Semnează documente — Linux"
sidebar_label: "Semnează documente"
description: "Adaugă fișiere, alege formatul și ștampila, aprobă și salvează rezultatul."
pagination_prev: "platforms/linux/saved-cards"
pagination_next: "platforms/linux/verification"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Semnează documente — Linux

[Ghidurile platformei](../linux.md) · [Instalare și conectarea cititorului](./setup.md)

Adaugă fișiere, alege formatul și ștampila, aprobă și salvează rezultatul.

## Adaugă documentele lotului

Alege sau trage toate documentele în Semnează. Poți selecta mai multe fișiere. Verifică numele și elimină intrările nedorite înainte de autorizare. Tragerea depinde de managerul de fișiere; selectorul rămâne disponibil.

<GuideScreenshot src="/img/guide/linux/ro/sign.png" alt="Adaugă documentele lotului" steps={[{"text": "Deschide Semnează.", "x": 41, "y": 4}, {"text": "Alege fișierele sau trage-le în zona punctată.", "x": 50, "y": 68}, {"text": "Elimină un fișier nedorit din meniul rândului.", "x": 73, "y": 44}, {"text": "Alege Semnează după verificarea întregului lot.", "x": 91, "y": 96}]} />

## Alege formatul semnăturii

Semnătura PDF este PAdES-T și rămâne în PDF. Semnătura XML este XAdES-BES; XML cu marcă temporală este XAdES-T; XML cu date de validare este XAdES-C. Formatele cu marcă temporală/date de stare necesită serviciile de rețea corespunzătoare. Păstrează XML-ul detașat cu originalul nemodificat.

<GuideScreenshot src="/img/guide/linux/ro/format.png" alt="Alege formatul semnăturii" steps={[{"text": "Deschide meniul cu trei puncte.", "x": 70, "y": 44}, {"text": "Alege formatul cerut de destinatar.", "x": 70, "y": 60}, {"text": "Elimină un fișier nedorit din același meniu.", "x": 73, "y": 76}]} />

## Plasează o ștampilă PDF opțională

Deschide meniul fișierului și alege Adaugă ștampilă. Ștampila vizibilă este opțională și nu înlocuiește semnătura criptografică. Nu acoperi conținutul important. PDF-ul exemplu este marcat explicit ca nesemnat.

<GuideScreenshot src="/img/guide/linux/ro/stamp.png" alt="Plasează o ștampilă PDF opțională" steps={[{"text": "Activează ștampila și alege paginile.", "x": 79, "y": 19}, {"text": "Trage/redimensionează ștampila în previzualizare.", "x": 22, "y": 44}, {"text": "Aplică plasarea sau anulează modificarea.", "x": 80, "y": 85}]} />

### Pagini de dimensiuni diferite

Alege o pagină, toate paginile sau un interval. Dacă PDF-ul conține pagini verticale și orizontale, verifică fiecare pagină selectată în previzualizare. Mută ștampila de pe text și redimensioneaz-o din colț. Imaginea își păstrează proporțiile. [Alege o imagine proprie](../linux/preferences.md) în setări. Ștampila vizibilă singură nu dovedește cine a semnat.

Ca să muți ștampila pe o singură pagină din cele selectate, dezactivează **Același loc pe fiecare pagină**. Deschide pagina și mută ștampila. Lasă opțiunea activată dacă vrei să muți toate ștampilele împreună.

## Verifică și autorizează lotul

Folosește PIN-ul de semnare al cardului selectat, nu parola Linux. Verifică titularul și întregul lot. Un lot nou cere altă aprobare. Oprește-te după un PIN incorect și confirmă-l; încercările repetate pot bloca cardul. Dialogul de exemplu nu accesează seiful real și dezactivează memorarea.

<GuideScreenshot src="/img/guide/linux/ro/pin.png" alt="Verifică și autorizează lotul" steps={[{"text": "Verifică titularul și numele documentelor.", "x": 50, "y": 38}, {"text": "Introdu PIN-ul în câmpul protejat.", "x": 50, "y": 53}, {"text": "Alege Semnează; anulează o cerere neașteptată.", "x": 59, "y": 64}]} />

## Așteaptă semnarea și marca temporală

Lasă cititorul conectat până la rezultat. Marca temporală necesită rețea. Eroarea de rețea diferă de PIN incorect; citește mesajul înaintea altei cereri deliberate.

<GuideScreenshot src="/img/guide/linux/ro/progress.png" alt="Așteaptă semnarea și marca temporală" steps={[{"text": "Așteaptă etapele curente și rezultatul final.", "x": 50, "y": 75}]} />

## Găsește fișierul rezultat

Aplicația creează un rezultat separat, păstrând intrarea. Folosește rândul finalizat pentru deschidere/localizare. Păstrează originalul cu XML-ul detașat.

<GuideScreenshot src="/img/guide/linux/ro/success.png" alt="Găsește fișierul rezultat" steps={[{"text": "Deschide fișierul direct din rândul său.", "x": 72, "y": 40}, {"text": "Folosește butonul cu dosar pentru a localiza fișierul salvat.", "x": 80, "y": 40}]} />

## Rezolvă eroarea unui document

Un lot poate conține rezultate și erori. Păstrează rezultatele finalizate, citește eroarea și corectează cauza înaintea unei noi cereri. PIN-ul nu este reîncercat automat, iar un fișier defect nu este reparat automat.

<GuideScreenshot src="/img/guide/linux/ro/failure.png" alt="Rezolvă eroarea unui document" steps={[{"text": "Citește eroarea fișierului înaintea altei cereri.", "x": 36, "y": 48}]} />

## Semnează cu cardul de la telefon

Dacă nu ai un cititor pe computer, citește cardul cu telefonul asociat. Acesta trimite semnătura prin Bluetooth. Documentele rămân pe computer. Introdu PIN-ul de semnare doar pe telefon.

Ai nevoie de Bluetooth pe ambele dispozitive și de eSemnBun pe un telefon care poate semna cu cardul tău: un iPhone sau un telefon Android cu NFC ori cu cititor USB.

1. Deschide **Semnează** și alege **Telefon** în alegerea **Cititor de carduri / Telefon** din bara de antet. Prima dată, alege **Conectează un telefon…**. Pornește Bluetooth; dacă sistemul întreabă, permite aplicației eSemnBun să îl folosească.
2. Computerul afișează un cod de conectare. Pe iPhone, deschide Camera, îndreapt-o spre cod și deschide legătura eSemnBun. Pe Android, deschide eSemnBun, apoi **Setări → Semnează pe un computer → Conectează un computer** și scanează codul acolo. Codul este valabil cinci minute și poate fi folosit o singură dată.
3. Confirmă pe telefon, apoi tastează pe telefon cele șase cifre pe care computerul le afișează acum. Conectează doar un telefon pe care îl ții în mână.
4. Ține eSemnBun deschis pe telefon cât semnezi. Linia de stare de sub card trece de la **Deschide eSemnBun pe ‹telefon›** la **‹telefon› este conectat**. Cardul afișat este cel ales pe telefon.
5. Adaugă documente și semnează ca de obicei. Urmărește linia de stare: **Confirmă pe telefon**, **Apropie cardul de telefon**, apoi **Se semnează…**. Pentru mai multe documente, telefonul cere PIN-ul o singură dată și cardul o dată pentru fiecare document.

Telefonul răspunde doar cât eSemnBun este deschis pe ecranul lui. Dacă este blocat sau altă aplicație este în față, legătura se încheie și computerul anunță acest lucru; deschide aplicația pe telefon și încearcă din nou. Un PIN greșit nu este reîncercat automat niciodată.

Cât timp este ales **Telefon**, site-urile care semnează prin eSemnBun primesc cardul de pe telefon, și numai pe acesta: în **Browser** și în alt browser de pe acest computer. Cererea apare pe telefon cu site-ul lângă numele computerului. Aprob-o și tastează PIN-ul acolo; pe computer nu se cere nimic. Pentru mai multe documente de pe același site telefonul întreabă o singură dată, apoi cere cardul o dată pentru fiecare document. Ține fereastra eSemnBun deschisă pe computer: cu fereastra închisă telefonul nu este căutat. O cerere locală de automatizare (MCP) urmează aceeași alegere: verifică și aprobă PDF-ul pe computer, apoi confirmă pe telefon și tastează PIN-ul acolo. Decriptarea fișierelor are nevoie în continuare de un cititor de carduri la acest computer.

Pentru a elimina un telefon, folosește **Opțiuni pentru telefon** de lângă alegere sau **Preferințe → Telefon pentru semnare**, apoi **Uită ‹telefon›**. Pe telefon, deschide **Setări → Semnează pe un computer** și alege **Uită** în dreptul acestui computer. Când uiți ultimul telefon, se șterge și cheia de conectare a acestui computer.

<GuideScreenshot src="/img/guide/linux/ro/phone.png" alt="Conectarea telefonului" caption="Conectarea telefonului" steps={[{"text": "Alege Telefon pentru a semna de pe dispozitivul asociat.", "x": 12, "y": 4}]} />

---
title: "Semnează documente — iPhone"
sidebar_label: "Semnează documente"
description: "Adaugă fișiere, alege formatul și ștampila, aprobă și salvează rezultatul."
pagination_prev: "platforms/ios/saved-cards"
pagination_next: "platforms/ios/verification"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Semnează documente — iPhone

[Ghidurile platformei](../ios.md) · [Primii pași](./setup.md)

Adaugă fișiere, alege formatul și ștampila, aprobă și salvează rezultatul.

## Adaugă documente și alege formatul semnăturii

### Alege cum semnezi

Alege **Cu telefonul · NFC** în **Semnează** și adaugă documentul. Apasă **Continuă**, verifică cererea și confirmă PIN-ul de semnare. Ține cardul lângă antena NFC a telefonului până când aplicația confirmă finalizarea.

Cu un cititor USB, lasă cititorul conectat și cardul introdus până se finalizează semnarea și aplicarea mărcii temporale.

Deschide Semnează și alege fișiere din Fișiere sau dintr-un furnizor cloud. Descarcă întâi documentele disponibile doar în cloud dacă accesul eșuează. Poți trimite fișiere și din meniul de partajare al altei aplicații către extensia eSemnBun. Extinde lista, verifică numele, elimină fișierele nedorite din opțiunile lor și alege formatul cerut. PDF-urile folosesc PAdES-T; celelalte fișiere folosesc XAdES. XML-ul detașat trebuie păstrat împreună cu originalul nemodificat. XAdES-BES nu are marcă temporală, T o adaugă, iar C include referințe la certificate și stare. XML-ul încorporat include conținutul original. Formatele cu marcă temporală necesită serviciile publice de încredere.

<GuideScreenshot src="/img/guide/iphone/ro/sign.png" alt="Confirmă titularul selectat înainte de semnare." steps={[{"text": "Confirmă titularul selectat înainte de semnare.", "x": 13, "y": 57}, {"text": "Deschide meniul pentru a adăuga documente.", "x": 89, "y": 34}, {"text": "Extinde lista și deschide opțiunile unui document pentru a alege formatul sau a adăuga o ștampilă.", "x": 73, "y": 34}, {"text": "Verifică lista, apoi apasă Continuă.", "x": 68, "y": 86}]} />

## Plasează o ștampilă vizibilă într-un PDF

Deschide opțiunile unui PDF și alege Adaugă/Editează ștampila. Ștampila vizibilă este opțională; dovada semnării rămâne semnătura criptografică. Evită acoperirea textului existent.

Textul ștampilei urmează limba aleasă în aplicație (română, engleză sau rusă).

În **Setări → Ștampilă**, alege motivul semnării PDF-urilor în aplicație și dacă vrei să apară rândul „Semnat cu eSemnBun”. Poți folosi stema Republicii Moldova, alege **Fără imagine** sau selecta un fișier SVG, PNG ori JPEG din Fișiere. Poți alege o imagine și din Poze.

<GuideScreenshot src="/img/guide/iphone/ro/stamp.png" alt="Trage ștampila pentru mutare și colțurile pentru redimensionare." steps={[{"text": "Mută ștampila prin glisare. Trage de colț pentru a-i schimba dimensiunea.", "x": 30, "y": 57}, {"text": "Alege o pagină, toate paginile sau Alese pentru a indica un interval.", "x": 25, "y": 81}, {"text": "Opțional, aplică poziția tuturor PDF-urilor din listă, apoi apasă Aplică.", "x": 87, "y": 12}]} />

### Pagini de dimensiuni diferite

Alege o pagină, toate paginile sau un interval. Dacă PDF-ul conține pagini verticale și orizontale, verifică fiecare pagină selectată în previzualizare. Mută ștampila de pe text și redimensioneaz-o din colț. Imaginea își păstrează proporțiile. [Alege o imagine proprie](../ios/preferences.md) în setări. Ștampila vizibilă singură nu dovedește cine a semnat.

Ca să muți ștampila pe o singură pagină din cele selectate, dezactivează **Același loc pe fiecare pagină**. Deschide pagina și mută ștampila. Lasă opțiunea activată dacă vrei să muți toate ștampilele împreună.

## Verifică cererea și autorizează semnarea

Pentru o cerere de pe un site, verifică originea și întreaga listă de documente înainte de acceptare. Anulează cererile neașteptate. Pentru un lot local, verifică lista și fereastra PIN. Fiecare lot nou necesită aprobare; sesiunea acoperă doar documentele afișate și cardul ales.

<GuideScreenshot src="/img/guide/iphone/ro/consent.png" alt="Verifică site-ul solicitant și operația dorită." steps={[{"text": "Verifică site-ul solicitant și operația dorită.", "x": 16, "y": 54}, {"text": "Verifică toate documentele; acceptă numai o cerere inițiată de tine.", "x": 86, "y": 91}]} />
<GuideScreenshot src="/img/guide/iphone/ro/pin.png" alt="Verifică titularul și numele fișierelor selectate." steps={[{"text": "Verifică titularul și numele fișierelor selectate.", "x": 49, "y": 24}, {"text": "Introdu PIN-ul QSCD corect în câmpul protejat.", "x": 8, "y": 34}, {"text": "Activează memorarea PIN-ului doar pe un dispozitiv personal de încredere; accesul ulterior cere autentificarea oferită de dispozitiv.", "x": 86, "y": 40}, {"text": "Apasă Semnează pentru autorizare sau Anulează pentru oprire.", "x": 88, "y": 61}]} />

## Așteaptă finalizarea și salvează rezultatul semnat

Pentru NFC, ține cardul lângă telefon până se încheie scanarea. Pentru USB, lasă cititorul conectat și cardul introdus până se finalizează semnarea și aplicarea mărcii temporale.

În **Semnează**, găsești fișierele finalizate la **Documente semnate**. Apasă **Partajează** lângă un fișier pentru a-l salva în Fișiere sau a-l trimite către altă aplicație. Îl poți partaja și mai târziu din **Documente**. Pentru o semnătură XML detașată, trimite și fișierul original.

După o semnare reușită prin NFC, eSemnBun salvează certificatul public de semnare al cardului pe acest iPhone. Dacă nu ai salvat încă fotografia și datele, apasă **Adaugă datele cardului** pentru a le citi separat, fără PIN-ul de semnare. Poți sări peste acest pas sau îl poți face mai târziu în **Setări → Semnare → Carduri salvate**.

<GuideScreenshot src="/img/guide/iphone/ro/progress.png" alt="Așteaptă finalizarea etapei curente fără a scoate cardul." steps={[{"text": "Așteaptă finalizarea etapei curente fără a scoate cardul.", "x": 10, "y": 18}]} />
<GuideScreenshot src="/img/guide/iphone/ro/success.png" alt="Selectează fișierul finalizat pentru a-l deschide. Folosește Partajează de lângă nume pentru a trimite o copie." steps={[{"text": "Selectează fișierul finalizat pentru a-l deschide. Folosește Partajează de lângă nume pentru a trimite o copie.", "x": 39, "y": 23}]} />

## Rezolvă o eroare la un document

Citește eroarea documentului afectat. Păstrează rezultatele deja finalizate și corectează fișierul ori conexiunea înainte de a porni intenționat un lot nou. PIN-ul nu este reîncercat automat. Dacă PIN-ul este greșit, oprește-te și confirmă PIN-ul și cardul selectat; trei încercări greșite pot bloca actul. Aplicația nu îl poate debloca. Reconectarea nu repară un PDF invalid.

<GuideScreenshot src="/img/guide/iphone/ro/file-error.png" alt="Citește eroarea documentului înainte de o nouă încercare." steps={[{"text": "Citește eroarea documentului înainte de o nouă încercare.", "x": 50, "y": 53}]} />

## Semnează pe un computer

iPhone-ul tău poate fi cititorul de carduri al unui computer pe care rulează eSemnBun pe macOS, Windows sau Linux. Computerul trimite doar ce este necesar pentru o semnătură: numele documentelor, site-ul, dacă cererea vine de la unul, și un hash criptografic. Documentele rămân pe computer, iar PIN-ul rămâne pe acest iPhone.

1. Pe computer, deschide eSemnBun, apoi **Semnează**, alege **Telefon** și **Conectează un telefon…**. Computerul afișează un cod de conectare.
2. Deschide Camera pe acest iPhone, îndreapt-o spre cod și deschide legătura eSemnBun.
3. În **Conectezi acest telefon la ‹computer›?** alege **Conectează**. Permite Bluetooth când sistemul întreabă: eSemnBun îl folosește doar pentru a comunica cu computerele conectate de tine. Conectează doar un computer pe care îl folosești chiar acum.
4. Tastează cele șase cifre pe care computerul le afișează acum.
5. Deschide **Setări → Semnează pe un computer**. **Cardul folosit** arată cardul cu care va semna computerul. Dacă nu este afișat niciunul, alege **Citește cardul** și apropie cardul de iPhone sau alege un card în ecranul Semnează.
6. Ține eSemnBun deschis cât semnezi pe computer. Fiecare lot sosește ca o cerere care numește computerul, documentele și titularul cardului. Refuz-o sau alege **Semnează**, introdu PIN-ul ori folosește-l pe cel salvat, apoi apropie cardul de iPhone pentru fiecare document sau lasă-l într-un cititor conectat. PIN-ul este cerut o singură dată pentru un lot.

Un computer poate ajunge la acest iPhone doar cât eSemnBun este deschis pe ecran. Când părăsești aplicația, legătura se încheie și PIN-ul lotului este uitat. Un PIN greșit nu este reîncercat automat niciodată; computerul află câte încercări au rămas.

Ce s-a semnat apare în istoricul aplicației ca **Semnat pentru ‹computer›**. Pentru a nu mai avea încredere într-un computer, deschide **Setări → Semnează pe un computer** și alege **Uită** în dreptul lui. Când uiți ultimul computer, se șterge și cheia de conectare de pe acest iPhone.

### Trimite datele cardului pe computer

Ca să afișezi pe computer o fotografie salvată, selectează cardul respectiv pe acest dispozitiv. În aplicația desktop, alege **Telefon** și solicită datele cardului. Verifică numele computerului pe acest dispozitiv. Alege **Trimite o singură dată** și deblochează copia doar dacă vrei să îi trimiți fotografia și toate datele salvate, inclusiv IDNP-ul și adresa, dacă există. Computerul poate păstra o copie. Pentru acest transfer nu introduci PIN-ul de semnare și nu semnezi nimic.

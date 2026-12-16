---
title: "Semnează documente — Telefon Android"
sidebar_label: "Semnează documente"
description: "Adaugă fișiere, alege formatul și ștampila, aprobă și salvează rezultatul."
pagination_prev: "platforms/android/setup"
pagination_next: "platforms/android/verification"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Semnează documente — Telefon Android

[Ghidurile platformei](../android.md) · [Primii pași](./setup.md)

Adaugă fișiere, alege formatul și ștampila, aprobă și salvează rezultatul.

## Adaugă fișiere și pregătește un lot

### Alege cum semnezi

Alege **Cu telefonul · NFC** în **Semnează** și adaugă documentul. Apasă **Continuă**, verifică cererea și confirmă PIN-ul de semnare. Ține cardul lângă antena NFC a dispozitivului până când aplicația confirmă finalizarea. Pe Android trebuie să activezi NFC.

Pentru USB, conectează cititorul prin [adaptorul](/devices) potrivit, alege **Cu un cititor de carduri** în **Semnează** și introdu cardul. Dacă sunt mai multe carduri conectate, selectează titularul dorit înainte de a continua. Cu un cititor USB, lasă cititorul conectat și cardul introdus până se finalizează semnarea și aplicarea mărcii temporale.

Păstrează cititorul conectat până apar toate rezultatele. Originalul rămâne separat de fișierul semnat. Poți distribui documente din Fișiere sau altă aplicație către eSemnBun.

<GuideScreenshot src="/img/guide/android-phone/ro/sign.png" alt="Adaugă fișiere și pregătește un lot" steps={[{"text": "Glisează la cardul dorit și verifică indicatorul Folosit pentru semnare.", "x": 9.1, "y": 19.5}, {"text": "Atinge Adaugă documente și selectează unul sau mai multe fișiere în selectorul sistemului. Descarcă mai întâi fișierele din cloud dacă nu sunt disponibile.", "x": 14.1, "y": 65.1}, {"text": "Extinde Arată fișierele pentru a verifica fiecare nume. Folosește meniul lotului pentru setări comune sau meniul rândului pentru un fișier.", "x": 13.6, "y": 58.5}, {"text": "Atinge Semnează după verificarea cardului și a întregii liste.", "x": 53, "y": 84}]} />

## Alege semnătura PDF sau XML

Semnătura PDF (PAdES-T) este inclusă în PDF. XAdES creează XML: păstrează originalul împreună cu semnătura detașată. Formatele cu marcă temporală sau date de validare au nevoie de serviciile de încredere. Ștampila vizibilă este opțională și nu înlocuiește semnătura digitală.

<GuideScreenshot src="/img/guide/android-phone/ro/format.png" alt="Alege semnătura PDF sau XML" steps={[{"text": "Deschide meniul cu trei puncte al fișierului. Alege formatul semnăturii sau elimină fișierul adăugat greșit.", "x": 50.4, "y": 22.8}, {"text": "Pentru PDF, activează ștampila vizibilă dacă vrei să o poziționezi înainte de aprobare. Semnarea XML produce aici o semnătură detașată; păstrează originalul."}]} />

## Poziționează ștampila vizibilă

Editorul de poziționare se deschide înainte de solicitarea PIN-ului, când ștampila este activată. Nu acoperi textul important.

Etichetele ștampilei urmează limba aplicației aleasă în setările General.

<GuideScreenshot src="/img/guide/android-phone/ro/stamp.png" alt="Poziționează ștampila vizibilă" steps={[{"text": "Trage ștampila pe pagină; ajustează dimensiunea cu mânerele din colțuri.", "x": 38, "y": 58}, {"text": "Folosește săgețile paginii, apoi alege O pagină, Toate paginile sau Oprit.", "x": 41.3, "y": 80.6}, {"text": "Alege dacă poziția se aplică tuturor PDF-urilor din lot și atinge Aplică. Anulează revine fără aprobarea semnării.", "x": 81.7, "y": 93.0}]} />

## Verifică și autorizează

Verifică titularul, numele documentelor, formatul și site-ul solicitant, dacă apare. Poți reutiliza un PIN salvat pentru cardul selectat când este disponibilă autentificarea pe dispozitiv. Nu trimite PIN-ul într-o cerere de suport.

<GuideScreenshot src="/img/guide/android-phone/ro/pin.png" alt="Verifică și autorizează" steps={[{"text": "Introdu PIN-ul de semnare al cardului selectat în câmpul protejat. Aprobarea acoperă numai cererea afișată.", "x": 6.8, "y": 55.7}, {"text": "Atinge Semnează. Păstrează aplicația și cititorul disponibile până se termină lotul. Anulează o cerere neașteptată.", "x": 67.6, "y": 64.9}]} />

## Urmărește progresul semnării

Cardul de progres arată etapa activă: conectare, autentificare, citirea certificatului, verificarea PIN-ului, semnare, marcă temporală, informații de revocare sau scrierea rezultatului. Unele etape pot dura cât răspunde serviciul extern.

<GuideScreenshot src="/img/guide/android-phone/ro/sign-progress.png" alt="Urmărește progresul semnării" steps={[{"text": "După aprobare, urmărește etapa și păstrează cititorul conectat. Așteaptă rezultatul final înainte de deschidere sau distribuire.", "x": 13.6, "y": 49.7}, {"text": "Dacă apare o eroare, urmează mesajul afișat. Nu introduce PIN-ul repetat și nu porni alt lot cât cererea actuală este activă."}]} />

## Rezolvă eroarea unui fișier

Eroarea aparține fișierului afectat. Verifică celelalte rânduri și rezultatele finalizate; o eroare nu înseamnă că toate documentele au eșuat. Exemplul arată o eroare a serviciului de marcă temporală pentru un fișier dintr-un lot mixt.

<GuideScreenshot src="/img/guide/android-phone/ro/sign-failure.png" alt="Rezolvă eroarea unui fișier" steps={[{"text": "Citește mesajul de sub fișier. Pentru rețea sau marca temporală, restabilește conexiunea ori așteaptă serviciul. Pentru un fișier ilizibil, folosește un original valid.", "x": 5.8, "y": 73.2}, {"text": "Păstrează rezultatele reușite, corectează cauza și pornește intenționat o nouă semnare doar pentru fișierele necesare. PIN-ul nu se reîncearcă automat; după avertizarea de PIN greșit, oprește-te și verifică titularul și PIN-ul înainte de altă încercare."}]} />

## Deschide, salvează sau distribuie rezultatul

Pe Android 10 și ulterior, rezultatele obișnuite se salvează în Downloads/eSemnBun. Pentru XAdES detașat, păstrează XML-ul și originalul. Dacă un fișier eșuează, citește eroarea și verifică rezultatele finalizate înainte de un nou lot.

<GuideScreenshot src="/img/guide/android-phone/ro/results.png" alt="Deschide, salvează sau distribuie rezultatul" steps={[{"text": "Atinge numele unui fișier finalizat pentru a-l deschide.", "x": 14.9, "y": 25.2}, {"text": "Atinge pictograma Distribuie de lângă nume pentru a trimite o copie.", "x": 81.8, "y": 25.2}, {"text": "Alege Vezi în Documente pentru a deschide biblioteca.", "x": 38.1, "y": 48.9}]} />

## Semnează pe un computer

Telefonul tău poate fi cititorul de carduri al unui computer pe care rulează eSemnBun pe macOS, Windows sau Linux. Computerul trimite doar ce este necesar pentru o semnătură: numele documentelor, site-ul, dacă cererea vine de la unul, și un hash criptografic. Documentele rămân pe computer, iar PIN-ul rămâne pe acest telefon. Acest parcurs nu este încă ilustrat. Se aplică versiunilor care afișează **Semnează pe un computer** în Setări.

1. Pe computer, deschide eSemnBun, apoi **Semnează**, alege **Telefon** și **Conectează un telefon…**. Computerul afișează un cod de conectare.
2. Pe acest telefon, deschide **Setări → Semnează pe un computer → Conectează un computer**. Aplicația explică faptul că folosește camera doar pentru a citi codul, apoi Android cere accesul la cameră. Îndreaptă camera spre cod. Nicio imagine nu este salvată sau trimisă. Un cod deschis din aplicația Cameră a dispozitivului ajunge în același loc.
3. În **Conectezi acest telefon la ‹computer›?** alege **Conectează**. Prima dată, Android cere **Dispozitive din apropiere**, numele său pentru accesul la Bluetooth: eSemnBun îl folosește doar pentru a primi cereri de semnare de la computerele conectate de tine. Conectează doar un computer pe care îl folosești chiar acum.
4. Tastează cele șase cifre pe care computerul le afișează acum.
5. **Cardul folosit** arată cardul cu care va semna computerul: cardul ales pentru semnare pe acest telefon. Cu NFC, dacă nu este afișat niciunul, alege **Citește cardul** și apropie cardul de telefon. Cu un cititor USB, introdu cardul.
6. Ține eSemnBun deschis cât semnezi pe computer. Fiecare lot deschide foaia de PIN cu computerul, documentele și titularul cardului. Anulează pentru a refuza sau introdu PIN-ul (un PIN salvat este oferit ca de obicei), apoi apropie cardul de telefon pentru fiecare document sau lasă-l în cititorul USB. PIN-ul este cerut o singură dată pentru un lot.

Un computer poate ajunge la acest telefon doar cât eSemnBun este deschis pe ecran. Când părăsești aplicația, legătura se încheie și PIN-ul lotului este uitat. Un PIN greșit nu este reîncercat automat niciodată; computerul află câte încercări au rămas. Conectarea unui computer nu este disponibilă în Modul demonstrativ.

Ce s-a semnat apare în istoricul aplicației ca **Semnat pentru ‹computer›**. Pentru a nu mai avea încredere într-un computer, deschide **Setări → Semnează pe un computer** și alege **Uită** în dreptul lui. Când uiți ultimul computer, se șterge și cheia de conectare de pe acest telefon.

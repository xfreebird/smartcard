---
title: "Semnează pe site-uri — Mac"
sidebar_label: "Semnează pe site-uri"
description: "Conectează un serviciu, verifică cererile și gestionează sesiunile web."
pagination_prev: "platforms/macos/documents"
pagination_next: "platforms/macos/preferences"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Semnează pe site-uri — Mac

[Ghidurile platformei](../macos.md) · [Instalare și conectarea cititorului](./setup.md)

Conectează un serviciu, verifică cererile și gestionează sesiunile web.

## Folosește un serviciu și gestionează marcajele

Deschide **Browser** și alege o dală salvată (inclusiv MPass) sau introdu adresa site-ului. Alege browserul integrat sau extern. În bara laterală, **Card** deschide detaliile despre cititor și card. Dalele predefinite folosesc pictogramele site-urilor. Bara de adrese rămâne în bara de instrumente de sus, atât pe pagina de pornire, cât și pe site. Apasă **⌘L** pentru a selecta adresa și **Enter** pentru a o deschide.

Pe pagina deschisă, **Marcaje → Salvează această pagină** completează titlul și adresa. Verifică pictograma și salvează. Dacă pagina este deja salvată, alege **Editează acest marcaj**. Din browserul extern, copiază adresa și adaug-o în eSemnBun. **Gestionează marcajele** deschide lista. **Adaugă marcaj** deschide un formular gol. Alege o intrare existentă pentru a o edita. Confirmă ștergerea pentru a o elimina.

<GuideScreenshot src="/img/guide/macos/ro/browser.png" alt="Pagina de pornire a browserului pe macOS, cu cinci pictograme de site și câmpul de adresă centrat." steps={[{"x": 78, "y": 22, "text": "Alege unde să se deschidă site-ul."}, {"x": 66, "y": 31, "text": "Deschide MPass apăsând pictograma sa."}, {"x": 54, "y": 4, "text": "Apasă ⌘L pentru a introduce altă adresă."}, {"x": 98, "y": 4, "text": "Deschide Marcaje pentru a adăuga sau gestiona un site salvat."}]} />

## Verifică fiecare cerere de semnare de pe site

Navighează la autentificarea/semnarea cu act electronic a serviciului. Citește originea și întreaga listă de documente în eSemnBun. Nu aproba cereri neașteptate. Încrederea temporară în site este opțională și limitată; nu autorizează o listă necunoscută de documente viitoare. După aprobare, completează pasul PIN și revino la serviciu pentru rezultat.

<GuideScreenshot src="/img/guide/macos/ro/consent.png" alt="Verifică fiecare cerere de semnare de pe site" steps={[{"x": 51, "y": 20, "text": "Confirmă site-ul exact care cere semnătura."}, {"x": 49, "y": 54, "text": "Derulează toate documentele și confirmă cardul și formatul."}, {"x": 81, "y": 92, "text": "Alege Semnează numai pentru cererea așteptată sau Refuză pentru anulare."}]} />

### Salvarea PIN-urilor tokenurilor USB

În aplicațiile candidate de pe platformele acceptate, solicitarea de PIN din aplicație pentru cererile web ePass2003 native oferă salvare opțională când este disponibilă stocarea protejată, ca la semnarea PDF. Fiecare cerere web USB necesită în continuare consimțământ nou și acces protejat la PIN-ul salvat. Aplicația stochează un PIN nou introdus în browser doar după reușita operației corespunzătoare și verificarea semnăturii. Acceptanța dedicată pentru acest flux extins rămâne în așteptare.

Calea desktop SafeNet MPass rămâne o integrare candidată, încă indisponibilă într-o versiune lansată. Când este disponibilă stocarea protejată, salvarea opțională folosește o înregistrare separată de PIN-urile și rolurile PDF native, doar după o operație reușită a cărei semnătură este verificată de eSemnBun. Fiecare autentificare necesită în continuare consimțământ nou și acces protejat. SAC compatibil rămâne o instalare separată, cu activare explicită. iOS și Android nu pot folosi această integrare desktop.

## Configurările browserului și curățarea datelor

1. Deschide **Configurări → Conexiune cu browserul** și activează răspunsurile când ai nevoie de conexiunea locală. Atât ediția Mac App Store, cât și ediția independentă permit Browser-ul integrat și browserele externe compatibile.
2. Pentru un browser extern, lasă eSemnBun pornit pe același Mac, conectează cititorul USB, introdu cardul și așteaptă afișarea identității. Vizitează un site acceptat și acordă permisiunea de rețea locală cerută de browser pentru acel flux dorit. Verifică site-ul și identitatea selectată în eSemnBun înainte de a aproba o cerere.
3. Dacă MoldSign ocupă porturile, finalizează operațiunea sa și închide-l. Ediția independentă poate oferi o acțiune de închidere/reconectare; în ediția Mac App Store, închide tu aplicația care ocupă porturile, apoi reîncearcă conexiunea. Pentru un deținător necunoscut, rezolvă conflictul înainte de reîncercare. Nu ocoli avertismentele browserului privind certificatele.
4. În **Browser → meniul de marcaje → Șterge datele de navigare**, selectează memoria cache, cookie-urile și/sau istoricul și confirmă. Ștergerea cookie-urilor poate închide sesiunile. Documentele și PIN-urile salvate rămân.

În **Setări → Ștampilă**, activează **Arată ștampila la semnarea pe site-uri** pentru a alege poziția ștampilei când un site cere semnarea unui PDF compatibil. Semnarea pe site-uri folosește întotdeauna motivul standard. Ediția independentă oferă și acces pentru clienți desktop vechi; activează-l numai pentru software-ul pe care vrei să-l folosești. Ediția Mac App Store nu acceptă cereri din browser care conțin căi arbitrare către fișiere locale. Vezi [ghidul browserului](/docs/browser).

<GuideScreenshot src="/img/guide/macos/ro/bridge-settings.png" alt="Conexiunea pentru browser" caption="Conexiunea pentru browser" steps={[{"text": "Activează conexiunea înainte să deschizi un site în alt browser.", "x": 82, "y": 30}]} />

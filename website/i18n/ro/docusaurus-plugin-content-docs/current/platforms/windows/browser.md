---
title: "Semnează pe site-uri — Windows"
sidebar_label: "Semnează pe site-uri"
description: "Conectează un serviciu, verifică cererile și gestionează sesiunile web."
pagination_prev: "platforms/windows/preferences"
pagination_next: "platforms/windows/approval"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Semnează pe site-uri — Windows

[Ghidurile platformei](../windows.md) · [Instalare și conectarea cititorului](./setup.md)

Conectează un serviciu, verifică cererile și gestionează sesiunile web.

## Folosește conexiunea cu browserul

Deschide **Browser** și alege o dală salvată (inclusiv MPass) sau introdu adresa site-ului. Alege **În aplicație** sau **Browser extern**. Dacă serviciul este oprit, alege **Pornește și deschide** pentru a continua către site. Pe pagina deschisă, **Marcaje → Salvează această pagină** completează titlul și adresa. Verifică pictograma și salvează. Dacă pagina este deja salvată, alege **Editează acest marcaj**. Din browserul extern, copiază adresa și adaug-o în eSemnBun. **Gestionează marcajele** deschide lista. **Adaugă marcaj** deschide un formular gol. Alege o intrare existentă pentru a o edita. Confirmă ștergerea pentru a o elimina. Bara de adrese rămâne în bara de instrumente de sus, atât pe pagina de pornire, cât și pe site. Apasă **Ctrl+L** pentru a selecta adresa și **Enter** pentru a o deschide.

Activează **Browser connection (Conexiune cu browserul)** în Configurări. Deschide un serviciu acceptat într-un browser pe același calculator Windows. Când sosește o cerere, verifică site-ul, fișierele și cardul selectat înainte de autorizare.

Dacă alt server MoldSign ocupă porturile, finalizează operațiunile active ale aplicației furnizorului și folosește acțiunea oferită pentru rezolvarea conflictului, dacă există. Un singur bridge poate folosi porturile 18480/18443 la un moment dat. Dacă browserul cere acces la rețeaua locală, acordă-l pentru serviciul dorit, ca să poată contacta bridge-ul local. Consultă [serviciile în browser](/docs/browser).

<GuideScreenshot src="/img/guide/windows/ro/lower.png" alt="Browser connection" steps={[{"x": 25.138, "y": 18, "text": "Activează Conexiunea browser doar când folosești un site compatibil."}, {"text": "Pentru o ștampilă pe documentele semnate online, deschide Ștampilă din Setări și activează opțiunea pentru site-uri."}]} />

### Salvarea PIN-urilor tokenurilor USB

În aplicațiile candidate de pe platformele acceptate, solicitarea de PIN din aplicație pentru cererile web ePass2003 native oferă salvare opțională când este disponibilă stocarea protejată, ca la semnarea PDF. Fiecare cerere web USB necesită în continuare consimțământ nou și acces protejat la PIN-ul salvat. Aplicația stochează un PIN nou introdus în browser doar după reușita operației corespunzătoare și verificarea semnăturii. Acceptanța dedicată pentru acest flux extins rămâne în așteptare.

Calea desktop SafeNet MPass rămâne o integrare candidată, încă indisponibilă într-o versiune lansată. Când este disponibilă stocarea protejată, salvarea opțională folosește o înregistrare separată de PIN-urile și rolurile PDF native, doar după o operație reușită a cărei semnătură este verificată de eSemnBun. Fiecare autentificare necesită în continuare consimțământ nou și acces protejat. SAC compatibil rămâne o instalare separată, cu activare explicită. iOS și Android nu pot folosi această integrare desktop.

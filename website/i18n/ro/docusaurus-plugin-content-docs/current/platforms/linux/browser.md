---
title: "Semnează pe site-uri — Linux"
sidebar_label: "Semnează pe site-uri"
description: "Conectează un serviciu, verifică cererile și gestionează sesiunile web."
pagination_prev: "platforms/linux/documents"
pagination_next: "platforms/linux/preferences"
---



# Semnează pe site-uri — Linux

[Ghidurile platformei](../linux.md) · [Instalare și conectarea cititorului](./setup.md)

Conectează un serviciu, verifică cererile și gestionează sesiunile web.

## Folosește site-urile în browserul tău

Deschide **Browser** și alege o dală salvată (inclusiv MPass) sau introdu adresa site-ului. Site-ul se deschide în browserul implicit. Pentru a salva un site în eSemnBun, copiază adresa, revino în aplicație și alege **Marcaje → Adaugă marcaj**. Din **Gestionează marcajele** poți edita sau elimina site-urile salvate. În Preferințe activează conexiunea și deschide serviciul acceptat pe același calculator. Păstrează aplicația pornită. Verifică adresa solicitantului, documentele, cardul și operația în dialogul de consimțământ/PIN. Ștampilele pentru site-uri sunt opționale. Permite accesul MoldSign Desktop numai pentru clientul dorit. Identitatea HTTPS inclusă este folosită automat; Import înlocuiește deliberat identitatea. Nu ignora avertismentele certificatului browserului. Dacă altă aplicație ocupă porturile, finalizează operația ei și rezolvă conflictul. Consimțământul site-ului, citirea seifului și finalizarea pe portal nu sunt demonstrate de capturile izolate.

### Salvarea PIN-urilor tokenurilor USB

În aplicațiile candidate de pe platformele acceptate, solicitarea de PIN din aplicație pentru cererile web ePass2003 native oferă salvare opțională când este disponibilă stocarea protejată, ca la semnarea PDF. Fiecare cerere web USB necesită în continuare consimțământ nou și acces protejat la PIN-ul salvat. Aplicația stochează un PIN nou introdus în browser doar după reușita operației corespunzătoare și verificarea semnăturii. Acceptanța dedicată pentru acest flux extins rămâne în așteptare.

Calea desktop SafeNet MPass rămâne o integrare candidată, încă indisponibilă într-o versiune lansată. Când este disponibilă stocarea protejată, salvarea opțională folosește o înregistrare separată de PIN-urile și rolurile PDF native, doar după o operație reușită a cărei semnătură este verificată de eSemnBun. Fiecare autentificare necesită în continuare consimțământ nou și acces protejat. SAC compatibil rămâne o instalare separată, cu activare explicită. iOS și Android nu pot folosi această integrare desktop.

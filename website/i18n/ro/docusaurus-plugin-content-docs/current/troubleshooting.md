---
title: Depanare
---
# Dacă ceva nu funcționează

## Semnează prin NFC

Dacă se întrerupe conexiunea NFC, verifică întâi dacă există deja un fișier semnat. Ține cardul lângă antenă pe durata întregului lot. Pe Android verifică dacă NFC este activ. Poți folosi și un cititor USB compatibil.

## Cititorul sau cardul nu apare

Reconectează cititorul, verifică adaptorul și reintrodu cardul. Încearcă o conexiune directă, fără hub. Verifică dacă sistemul recunoaște cititorul. Pe desktop poate fi disponibil un utilitar configurabil pentru detectarea introducerii.

În **Diagnosticare**, deschide raportul dispozitivului și verifică dacă cititorul sau tokenul răspunde. Pentru ePass2003 nativ sau SafeNet IDPrime compatibil, verifică **Setări → Carduri și dispozitive → Tokenuri USB**, profilul exact și certificatul de semnare selectat. Alte profiluri pot fi recunoscute fără suport pentru semnare. SafeNet nativ refuză cererile web care necesită SHA-1, inclusiv fluxul MPass testat; semnarea unui PDF nu confirmă acel flux web.

## Fotografia lipsește

Deschide **Carduri și dispozitive** în setări și alege un card salvat pentru a vedea certificatul de semnare, a salva PIN-ul existent sau a adăuga fotografia. Pentru fotografie scanează cele trei rânduri de pe verso, compară valorile cu cele de pe fața cardului, citește cipul și salvează rezultatul. Folosește data expirării înscrisă pe card. Nu ai nevoie de PIN pentru citire.

Verifică numărul documentului inclusiv literele, data nașterii și data expirării de pe card. Dacă fotografia salvată nu are certificat asociat, citește din nou același card pentru asociere. Eliminarea unui card șterge PIN-ul și fotografia salvate, dar păstrează documentele semnate.

## PIN greșit

Oprește-te și verifică ce card este selectat. Nu încerca repetat coduri la întâmplare: cardul se poate bloca. Pentru deblocare, contactează furnizorul oficial al cardului.

## Conexiunea cu browserul

O altă aplicație de semnare poate ocupa portul local. Închide aplicația concurentă și reconectează din setările eSemnBun. Verifică atent cererile browserului privind accesul la rețeaua locală.

## Raportează o problemă

Include versiunile aplicației și sistemului, modelul cititorului și pașii de reproducere. Folosește documente fictive. Nu atașa PIN-uri, fotografii ale cardului, chei private sau fișiere confidențiale. Vezi [Suport](/support).

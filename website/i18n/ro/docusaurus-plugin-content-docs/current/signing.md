---
title: Semnare și verificare
---
# Semnează și verifică

Poți semna fără să salvezi PIN-ul, să fotografiezi cardul sau să citești datele personale. Pentru a verifica un PDF ori XML semnat deschide **Verifică**, fără a conecta cardul.

## Alege cum semnezi

Pe iPhone ori Android compatibil, selectează **NFC** și apropie cardul de antenă când ți se cere: în [Semnează prin NFC](./nfc.md) găsești pașii, unde ții cardul și ce faci când citirea se întrerupe. Pe iPad, folosește un cititor USB compatibil. Poți folosi un [cititor USB și un adaptor](/devices/) și pe telefon.

Pe Mac, Windows sau Linux alege **Cititor de carduri sau token USB** pentru un card sau token conectat ori **Telefon** pentru un dispozitiv asociat. Verifică numele computerului și aprobă cererea pe telefon. PIN-ul de semnare rămâne pe telefon.

### Tokenuri USB

Un ePass2003 sau un SafeNet eToken (IDPrime) compatibil funcționează ca un card: alege **Cititor de carduri sau token USB**, conectează tokenul și verifică numele afișat. Vezi [dispozitivele acceptate](/devices/). Două tokenuri cu același nume pot funcționa diferit.

## Pregătește documentele

În **Semnează**, adaugă fișiere de pe dispozitiv sau partajează-le din altă aplicație. Elimină ce nu vrei să semnezi și verifică formatul de lângă fiecare nume. Verifică titularul și valabilitatea certificatului de semnare. Certificatul poate expira înaintea cardului.

## Alege formatul semnăturii

Pentru PDF, **PAdES-T** include semnătura și marca temporală în fișier. Pentru alte documente, sau dacă destinatarul cere XML, alege **XAdES**. Varianta **BES** nu include marcă temporală. **T** adaugă marca temporală, iar **C** include și referințe la certificate și la datele de revocare.

Semnătura XML detașată necesită originalul nemodificat. Dacă alegi includerea documentului în XML, conținutul se păstrează în fișierul XML. Confirmă cerințele destinatarului.

Pentru o ștampilă vizibilă în PDF, alege imaginea și motivul în secțiunea **Ștampilă** din setări. Deschide editorul ștampilei pentru document, alege paginile și mută ștampila într-un spațiu liber. Dezactivează **Același loc pe fiecare pagină** pentru a poziționa fiecare ștampilă separat. Verifică separat paginile verticale și orizontale. Imaginea își păstrează proporțiile. Semnătura se poate verifica și fără ștampilă.

## Aprobă un document sau un lot

Verifică lista și introdu PIN-ul ori deblochează PIN-ul salvat. Aprobarea se aplică doar documentelor afișate și cardului ales. Cheia privată rămâne pe card. La NFC ține cardul nemișcat până la finalul citirii. Cu un cititor lasă cardul introdus. Semnarea cu marcă temporală necesită internet.

Poți salva pe dispozitiv PIN-ul unui token, la fel ca pentru un card. Aplicația îl păstrează numai după o semnare reușită. Salvarea sau ștergerea lui aici nu schimbă PIN-ul de pe token. Ca să-l schimbi pe acela, conectează tokenul și alege schimbarea PIN-ului din meniul **⋯**. Unele tokenuri SafeNet au un PIN separat pentru semnare: cu el semnezi câte un document pe rând și nu poate fi schimbat în eSemnBun.

Tokenurile ePass2003 și SafeNet compatibile funcționează și pentru autentificarea prin MPass și pentru semnarea pe site-uri. Aprobi fiecare cerere, chiar dacă PIN-ul este salvat. Pentru SafeNet, în aplicațiile desktop verifică în setări, la **Tokenuri USB**, dacă autentificarea MPass cu SafeNet este activată.

## Găsește și distribuie fișierele semnate

Deschide rezultatul în **Documente** și folosește partajarea sau exportul. De obicei numele conține `-semnat`. Pentru PAdES trimite PDF-ul semnat. Pentru XAdES detașat trimite XML-ul și originalul nemodificat.

## Ce faci dacă semnarea nu reușește

Verifică ce documente au deja o copie semnată. După ce rezolvi problema, selectează din nou doar fișierele rămase.

| Problemă | Ce poți face |
| --- | --- |
| PDF deteriorat | Deschide originalul într-un cititor PDF și exportă o copie validă. Adaugă noul fișier. |
| Fișier inaccesibil | Descarcă fișierul din cloud și selectează-l din nou. |
| Marca temporală nu se obține | Verifică rețeaua și disponibilitatea serviciului. |
| Card schimbat sau scos | Introdu cardul dorit, verifică titularul și confirmă o cerere nouă. |
| PIN incorect | Oprește-te și verifică titularul și PIN-ul. Nu încerca să-l ghicești. |
| PIN blocat | Contactează emitentul cardului. |

## Înțelege rezultatele verificării

Deschide **Verifică** și selectează PDF-ul sau XML-ul. Pentru o semnătură detașată, indică originalul. Verifică fiecare semnătură, integritatea documentului, lanțul de certificate și marca temporală. Lipsa originalului face verificarea incompletă. Încrederea neconfirmată nu dovedește modificarea fișierului. Verificarea offline nu stabilește starea actuală a revocării.

## Carduri salvate și modul demonstrativ

Deschide **Carduri și dispozitive** în setări și alege un card salvat pentru a vedea certificatul de semnare, a salva PIN-ul existent sau a adăuga fotografia. Pentru fotografie scanează cele trei rânduri de pe verso, compară valorile cu cele de pe fața cardului, citește cipul și salvează rezultatul. Folosește data expirării înscrisă pe card. Nu ai nevoie de PIN pentru citire.

În setările aplicației, activează **Mod demonstrativ** și confirmă pentru a încerca aplicația cu carduri fictive și exemple de documente. Rezultatele simulării nu sunt semnături valide. Ieși din modul demonstrativ pentru a semna cu propriul card. [Alege dispozitivul pentru instrucțiuni detaliate](./platforms.md).

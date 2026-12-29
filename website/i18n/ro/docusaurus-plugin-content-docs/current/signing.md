---
title: Semnare și verificare
---
# Semnează și verifică

Poți semna fără să salvezi PIN-ul, să fotografiezi cardul sau să citești datele personale. Pentru a verifica un PDF ori XML semnat deschide **Verifică**, fără a conecta cardul.

## Alege cum semnezi

Pe iPhone ori Android compatibil, selectează **NFC** și apropie cardul de antenă când ți se cere. Pe iPad, folosește un cititor USB compatibil. Poți folosi un [cititor USB și un adaptor](/devices/) și pe telefon.

Pe Mac, Windows sau Linux alege **Cititor de carduri sau token USB** pentru un card sau token conectat ori **Telefon** pentru un dispozitiv asociat. Verifică numele computerului și aprobă cererea pe telefon. PIN-ul de semnare rămâne pe telefon.

### Tokenuri USB în 0.2.28

Pentru un profil nativ ePass2003 sau SafeNet eToken IDPrime compatibil, alege **Cititor de carduri sau token USB**, conectează tokenul și selectează certificatul exact. Variantele Fusion și 5110 IDPrime compatibile folosesc această cale. Verifică [profilurile și limitele dispozitivelor](/devices/). Gestionează suportul nativ în **Setări → Carduri și dispozitive → Tokenuri USB**; căile opționale cu client instalat rămân experimentale și se activează separat. Pe iPhone și Android, tokenurile USB folosesc opțiunea pentru cititor; NFC rămâne disponibil pentru un eID compatibil.

## Pregătește documentele

În **Semnează**, adaugă fișiere de pe dispozitiv sau partajează-le din altă aplicație. Elimină ce nu vrei să semnezi și verifică formatul de lângă fiecare nume. Verifică titularul și valabilitatea certificatului de semnare. Certificatul poate expira înaintea cardului.

## Alege formatul semnăturii

Pentru PDF, **PAdES-T** include semnătura și marca temporală în fișier. Pentru alte documente, sau dacă destinatarul cere XML, alege **XAdES**. Varianta **BES** nu include marcă temporală. **T** adaugă marca temporală, iar **C** include și referințe la certificate și la datele de revocare.

Semnătura XML detașată necesită originalul nemodificat. Dacă alegi includerea documentului în XML, conținutul se păstrează în fișierul XML. Confirmă cerințele destinatarului.

Pentru o ștampilă vizibilă în PDF, alege imaginea și motivul în secțiunea **Ștampilă** din setări. Deschide editorul ștampilei pentru document, alege paginile și mută ștampila într-un spațiu liber. Dezactivează **Același loc pe fiecare pagină** pentru a poziționa fiecare ștampilă separat. Verifică separat paginile verticale și orizontale. Imaginea își păstrează proporțiile. Semnătura se poate verifica și fără ștampilă.

## Aprobă un document sau un lot

Verifică lista și introdu PIN-ul ori deblochează PIN-ul salvat. Aprobarea se aplică doar documentelor afișate și cardului ales. Cheia privată rămâne pe card. La NFC ține cardul nemișcat până la finalul citirii. Cu un cititor lasă cardul introdus. Semnarea cu marcă temporală necesită internet.

Salvarea PIN-ului unui token nativ este opțională, locală acestui dispozitiv, pentru tokenul, certificatul și rolul PIN exact. PIN-ul utilizatorului și cel de semnare rămân separate. Un PIN separat de semnare permite un document per operație. Când este disponibilă stocarea protejată, solicitările clienților instalați oferă salvarea opțională a PIN-ului. Acesta se stochează doar după succes verificat, separat de PIN-urile și rolurile tokenurilor native. Gestionează PIN-urile salvate în **Tokenuri USB**. Salvarea sau ștergerea unui PIN salvat nu schimbă PIN-ul tokenului; schimbarea PIN-ului tokenurilor nu este disponibilă în eSemnBun. SafeNet nativ acceptă SHA-256 și refuză cererile web SHA-1, inclusiv fluxul MPass testat.

În aplicațiile candidate de pe platformele acceptate, solicitarea de PIN din aplicație pentru cererile web ePass2003 native oferă salvare opțională când este disponibilă stocarea protejată, ca la semnarea PDF. Fiecare cerere web USB necesită în continuare consimțământ nou și acces protejat la PIN-ul salvat. Aplicația stochează un PIN nou introdus în browser doar după reușita operației corespunzătoare și verificarea semnăturii. Acceptanța dedicată pentru acest flux extins rămâne în așteptare.

Pentru dispozitive Fusion IDPrime MD 940 selectate, cu PIN utilizator, **integrarea desktop MPass candidată, încă indisponibilă într-o versiune lansată**, necesită **SafeNet Authentication Client compatibil instalat separat**, suport USB nativ activat și activarea explicită a MPass din **Tokenuri USB**. Când este disponibilă stocarea protejată, salvarea opțională folosește o înregistrare PIN separată doar după o operație reușită cu semnătură verificată. Fiecare autentificare necesită consimțământ nou și acces protejat. eSemnBun nu include, nu descarcă și nu instalează SAC; folosește [descărcările oficiale STISC](https://semnatura.md/productsdownloads), secțiunea SafeNet, pentru software compatibil aprobat de emitent. iOS și Android nu pot folosi această integrare desktop. Semnarea PDF nativă și ePass2003 nu necesită SAC. Acceptanța candidatului rămâne în așteptare.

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

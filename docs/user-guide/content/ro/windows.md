---
title: Windows — aplicația desktop
sidebar_position: 6
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Aplicația desktop pentru Windows

Folosește Windows 10 versiunea 1809 sau mai recentă ori Windows 11. Pentru semnare ai nevoie de cartea de identitate și de PIN-ul de semnare. Salvarea fotografiei este opțională. Poți verifica documente fără card.

## Instalează ediția potrivită

Pentru instalare independentă folosește **MSI** din [GitHub Releases](https://github.com/xfreebird/smartcard/releases/latest) sau instalează [eSemnBun din Microsoft Store](https://apps.microsoft.com/detail/9pdpr6rnt42s?hl=en-US&gl=MD). Alege arhitectura corespunzătoare calculatorului tău din fișierele versiunii. Un MSIX de dezvoltare nesemnat poate necesita un certificat de semnare și nu înlocuiește MSI-ul public.

1. Rulează MSI-ul și finalizează instalarea sau instalează din magazin.
2. Deschide **eSemnBun** din Start. Fereastra principală apare la prima pornire.
3. Conectează cititorul. miniLector folosește driverul CCID și serviciul Smart Card din Windows.
4. Introdu cardul și așteaptă încărcarea certificatului. Verifică titularul și expirarea înainte de semnare.

Dacă ai conectat mai multe carduri, alege titularul corect din carusel. Verifică valabilitatea certificatului de semnare. Fotografia apare după ce o citești sau o deblochezi. Poți semna și fără fotografie.

### Alege și examinează cardul

<GuideScreenshot src="/img/guide/windows/ro/cards-current.png" alt="Deschide Setări și alege Carduri și cititoare pentru a consulta titularul, certificatul și cititorul conectat." steps={[{"text": "Deschide Setări și alege Carduri și cititoare pentru a consulta titularul, certificatul și cititorul conectat.", "x": 49, "y": 40}, {"text": "Alege titularul dorit din carusel înainte de a semna.", "x": 30, "y": 56}]} />

### Tokenuri USB în 0.2.28

Profilurile native ePass2003 și SafeNet eToken IDPrime compatibile, inclusiv dispozitivele Fusion compatibile, pot semna direct. Verifică [profilurile și limitele](/devices/); numele modelului nu confirmă suportul. În **Semnează**, alege **Cititor de carduri sau token USB**, conectează tokenul și selectează certificatul de semnare exact înainte de a continua.

Dacă este ales **Telefon**, treci la **Cititor de carduri sau token USB** pentru un token conectat la acest calculator. Lasă tokenul conectat până la finalizarea semnării.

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

Alege o pagină, toate paginile sau un interval. Dacă PDF-ul conține pagini verticale și orizontale, verifică fiecare pagină selectată în previzualizare. Mută ștampila de pe text și redimensioneaz-o din colț. Imaginea își păstrează proporțiile. [Alege o imagine proprie](./windows/preferences.md) în setări. Ștampila vizibilă singură nu dovedește cine a semnat.

Ca să muți ștampila pe o singură pagină din cele selectate, dezactivează **Același loc pe fiecare pagină**. Deschide pagina și mută ștampila. Lasă opțiunea activată dacă vrei să muți toate ștampilele împreună.

## Verifică și consultă activitatea

Deschide **Verify (Verifică)** și alege sau plasează un PDF/XML semnat. O semnătură XML detașată necesită și documentul original. Consultă semnatarul, integritatea, lanțul de certificate și verificările disponibile ale mărcii temporale. Un nume de fișier sau o stare verde a cardului nu demonstrează validitatea semnăturii documentului.

**Documente → Istoric** înregistrează operațiunile recente și oferă acțiuni pentru fișierele disponibile. Ștergerea istoricului nu elimină documentele semnate propriu-zise.

### Alege documentul de verificat

<GuideScreenshot src="/img/guide/windows/ro/verify.png" alt="Alege documentul de verificat" steps={[{"x": 5.351, "y": 16, "text": "Deschide Verifică. Verificarea nu necesită card sau PIN."}, {"x": 60.148, "y": 28, "text": "Alege sau trage PDF-ul ori XML-ul semnat. Pentru XML detașat, furnizează originalele nemodificate la solicitare."}]} />

### Citește rezultatul verificării

<GuideScreenshot src="/img/guide/windows/ro/summary.png" alt="Citește rezultatul verificării" steps={[{"x": 36.808, "y": 40, "text": "Verifică rezultatul general, apoi autorul și momentul fiecărei semnături."}, {"x": 42.897, "y": 85, "text": "Citește separat integritatea, semnătura și încrederea. Derulează pentru limitele offline și detaliile certificatului."}]} />

### Examinează detaliile verificării

<GuideScreenshot src="/img/guide/windows/ro/results.png" alt="Examinează detaliile verificării" steps={[{"text": "Extinde detaliile tehnice pentru a vedea formatul și identificatorul semnăturii.", "x": 44, "y": 48}, {"text": "Consultă câmpurile semnăturii. Selectează din nou titlul pentru a restrânge detaliile.", "x": 49, "y": 65}]} />

## Configurări, PIN-uri și pictograma din zona de notificare

Alege un card în [**Setări → Carduri și dispozitive**](./windows/saved-cards.md) pentru a verifica certificatul, a adăuga fotografia sau a gestiona PIN-ul salvat. Poți sări peste fotografie și să semnezi imediat.

Pictograma din zona de notificare oferă acces la aplicație și la acțiunile ei. Închiderea ferestrei principale poate lăsa eSemnBun pornit; folosește **Quit (Ieșire)** când vrei să îl oprești. În Configurări stabilește dacă se deschide la autentificare sau la introducerea unui cititor/card. Activează mai întâi opțiunea relevantă, apoi reconectează cititorul pentru a verifica comportamentul.

În **Setări**, activează **Mod demonstrativ** și confirmă pentru a încerca aplicația cu carduri fictive și documente de exemplu. Rezultatele sunt simulări și nu reprezintă semnături valide. Dezactivează-l înainte de a semna cu propriul card. În **Despre** găsești versiunea instalată și site-ul aplicației.

### Schimbă limba și aspectul

<GuideScreenshot src="/img/guide/windows/ro/settings-current.png" alt="Setări de semnare" caption="Setări de semnare" steps={[{"text": "Deschide Carduri salvate din Setări pentru a gestiona cardurile.", "x": 24, "y": 28}]} />

### Conexiune browser și cereri locale

<GuideScreenshot src="/img/guide/windows/ro/lower.png" alt="Conexiune browser și cereri locale" steps={[{"x": 24.631, "y": 18, "text": "Activează Conexiune browser pentru site-ul dorit pe acest computer."}, {"text": "Pentru o ștampilă pe documentele semnate online, deschide Ștampilă din Setări și activează opțiunea pentru site-uri."}]} />

### Găsește versiunea instalată

<GuideScreenshot src="/img/guide/windows/ro/about.png" alt="Găsește versiunea instalată" steps={[{"x": 61.162, "y": 32, "text": "Deschide Despre în Setări și notează versiunea instalată când raportezi o problemă."}]} />

### Personalizează ștampila

Deschide secțiunea **Ștampilă** din setări. Alege stema, opțiunea fără imagine sau o imagine personalizată. Selectează un fișier PNG, JPEG ori SVG simplu și verifică previzualizarea. Alege motivul semnării și dacă apare numele aplicației. Cererile de pe site-uri folosesc motivul standard.

<GuideScreenshot src="/img/guide/windows/ro/stamp-settings.png" alt="Setările ștampilei" caption="Setările ștampilei" steps={[{"text": "Alege imaginea de lângă textul ștampilei.", "x": 74, "y": 36}]} />

### Verifică cititorul

În **Diagnosticare**, folosește raportul dispozitivului ca să verifici un cititor sau token fără PIN. Raportul identifică dispozitivele; semnarea necesită un profil acceptat și un certificat eligibil. Verifică raportul înainte de a-l trimite.

Dacă problema apare doar uneori, activează **Jurnal de diagnosticare** în aceeași secțiune, reproduce problema o dată și oprește înregistrarea. Verifică jurnalul înainte să îl trimiți. Îl poți șterge tot aici.

### Tokenuri USB în 0.2.28

Deschide **Setări → Carduri și dispozitive → Tokenuri USB**. Opțiunea stabilă **Tokenuri USB** controlează profilurile native separat de clienții instalați opționali. Este activă la o instalare nouă și păstrează o dezactivare explicită anterioară după actualizare. ePass2003 și IDPrime native nu necesită opțiunea experimentală.

Pe edițiile desktop compatibile, **Software client instalat** conține activări experimentale separate pentru profilul original SafeNet Java și ACS CryptoMate64. Software-ul compatibil trebuie să fie deja instalat. Când este disponibilă stocarea protejată, aceste căi oferă alegerea de a salva PIN-ul. Acesta se stochează doar după o operație reușită cu semnătură verificată. PIN-urile clienților salvate rămân separate de PIN-urile și rolurile tokenurilor native.

## Folosește conexiunea cu browserul

Deschide **Browser** și alege o dală salvată (inclusiv MPass) sau introdu adresa site-ului. Alege **În aplicație** sau **Browser extern**. Dacă serviciul este oprit, alege **Pornește și deschide** pentru a continua către site. Pe pagina deschisă, **Marcaje → Salvează această pagină** completează titlul și adresa. Verifică pictograma și salvează. Dacă pagina este deja salvată, alege **Editează acest marcaj**. Din browserul extern, copiază adresa și adaug-o în eSemnBun. **Gestionează marcajele** deschide lista. **Adaugă marcaj** deschide un formular gol. Alege o intrare existentă pentru a o edita. Confirmă ștergerea pentru a o elimina. Bara de adrese rămâne în bara de instrumente de sus, atât pe pagina de pornire, cât și pe site. Apasă **Ctrl+L** pentru a selecta adresa și **Enter** pentru a o deschide.

Activează **Browser connection (Conexiune cu browserul)** în Configurări. Deschide un serviciu acceptat într-un browser pe același calculator Windows. Când sosește o cerere, verifică site-ul, fișierele și cardul selectat înainte de autorizare.

Dacă alt server MoldSign ocupă porturile, finalizează operațiunile active ale aplicației furnizorului și folosește acțiunea oferită pentru rezolvarea conflictului, dacă există. Un singur bridge poate folosi porturile 18480/18443 la un moment dat. Dacă browserul cere acces la rețeaua locală, acordă-l pentru serviciul dorit, ca să poată contacta bridge-ul local. Consultă [serviciile în browser](/docs/browser).

<GuideScreenshot src="/img/guide/windows/ro/lower.png" alt="Browser connection" steps={[{"x": 25.138, "y": 18, "text": "Activează Conexiunea browser doar când folosești un site compatibil."}, {"text": "Pentru o ștampilă pe documentele semnate online, deschide Ștampilă din Setări și activează opțiunea pentru site-uri."}]} />

### Salvarea PIN-urilor tokenurilor USB

În aplicațiile candidate de pe platformele acceptate, solicitarea de PIN din aplicație pentru cererile web ePass2003 native oferă salvare opțională când este disponibilă stocarea protejată, ca la semnarea PDF. Fiecare cerere web USB necesită în continuare consimțământ nou și acces protejat la PIN-ul salvat. Aplicația stochează un PIN nou introdus în browser doar după reușita operației corespunzătoare și verificarea semnăturii. Acceptanța dedicată pentru acest flux extins rămâne în așteptare.

Calea desktop SafeNet MPass rămâne o integrare candidată, încă indisponibilă într-o versiune lansată. Când este disponibilă stocarea protejată, salvarea opțională folosește o înregistrare separată de PIN-urile și rolurile PDF native, doar după o operație reușită a cărei semnătură este verificată de eSemnBun. Fiecare autentificare necesită în continuare consimțământ nou și acces protejat. SAC compatibil rămâne o instalare separată, cu activare explicită. iOS și Android nu pot folosi această integrare desktop.

## Actualizează sau rezolvă o problemă

Instalările Microsoft Store se actualizează prin magazin. Versiunile independente oferă verificări de actualizare care deschid pagina de descărcare; instalează MSI-ul nou al versiunii.

| Simptom | Pasul următor |
| --- | --- |
| Cititorul lipsește | Verifică cititorul de carduri inteligente în Device Manager; reconectează-l și verifică serviciul Smart Card. |
| Certificatul nu se încarcă | Reintrodu cardul și lasă citirea să se încheie. |
| Identitate greșită | Selectează cardul dorit înainte de a introduce PIN-ul lui. |
| Portul browserului este ocupat | Oprește serverul concurent recunoscut, apoi reconectează. |
| PIN-ul salvat nu este disponibil | Introdu PIN-ul manual și verifică autentificarea/configurările Windows. |
| Documentul eșuează | Citește eroarea, păstrează sursa și corectează cauza înainte de a reîncerca. |

Oprește-te după un rezultat de PIN incorect și verifică PIN-ul, în loc să îl ghicești. Raportează versiunile aplicației și Windows, ediția MSI sau Store, arhitectura, modelul cititorului și pașii de reproducere. Consultă [depanarea](/docs/troubleshooting).

### Acționează când cititorul nu este detectat

<GuideScreenshot src="/img/guide/windows/ro/none.png" alt="Acționează când cititorul nu este detectat" steps={[{"x": 60.148, "y": 32, "text": "Citește îndrumările de conectare, reconectează cititorul USB și introdu cardul."}, {"x": 88.561, "y": 13, "text": "Recitește cardul după corectarea conexiunii. La o eroare PIN oprește-te; nu încerca să ghicești."}]} />

## Găsește și deschide documentele salvate

În **Documente semnate** găsești și fișiere criptate sau decriptate. Selectează un fișier semnat pentru detaliile semnăturii. Un fișier criptat oferă decriptarea; conținutul criptat nu este trimis la verificarea semnăturii. Fișierele decriptate își păstrează tipul rezultatului și pot fi deschise sau exportate.

Selectează numele unui fișier pentru detaliile semnării. Butoanele de pe rând deschid fișierul sau afișează dosarul său. Meniul rândului oferă verificarea și protejarea fișierului. Istoricul afișează operațiile recente. Golirea istoricului păstrează fișierele salvate.

### Găsește documentele semnate

<GuideScreenshot src="/img/guide/windows/ro/documents.png" alt="Găsește documentele semnate" steps={[{"text": "Selectează numele fișierului pentru a-i examina semnăturile.", "x": 38, "y": 23}, {"text": "Deschide fișierul direct din rândul său.", "x": 85, "y": 23}, {"text": "Folosește butonul cu dosar pentru a localiza fișierul salvat.", "x": 91, "y": 23}]} />

### Examinează un document salvat

<GuideScreenshot src="/img/guide/windows/ro/details.png" alt="Examinează un document salvat" steps={[{"text": "Citește rezultatul verificării și verifică semnatarul.", "x": 42, "y": 28}, {"text": "Alege Arată documentul pentru a localiza fișierul.", "x": 47, "y": 87}]} />

## Aprobă cereri locale de semnare (MCP)

Folosește aplicația desktop cu modul demonstrativ oprit. Las-o deschisă cât timp clientul este conectat.

1. Deschide **Setări → Automatizare locală**. Alege un dosar dedicat. Clienții autorizați pot afla calea absolută a dosarului prin `get_pdf_folder` și pot verifica un PDF după nume prin `verify_pdf` fără altă confirmare. MCP nu listează fișierele.
2. Pune `Contract.pdf` direct în dosar. Folosește un PDF de cel mult 32 MiB. Activează MCP și așteaptă să pornească serverul.
3. Adaugă un client. Alege aplicația și dă-i un nume pe care îl vei recunoaște. Lista include Google Antigravity CLI, Claude Code, Cline CLI, Codex, Cursor, Gemini CLI, GitHub Copilot CLI, Kiro, OpenCode și Zed.
4. Creează și copiază configurarea. Adaugă intrarea eSemnBun în setările private ale clientului. Pentru alt client Streamable HTTP, folosește `http://127.0.0.1:18481/mcp` și lipește valoarea copiată, inclusiv `Bearer`, în antetul `Authorization`.
5. Lipește configurarea imediat. Aplicația șterge copia din clipboard după 60 de secunde. Nu trimite secretul prin chat. Dacă l-ai pierdut, revocă accesul clientului și adaugă-l din nou.

<GuideScreenshot src="/img/guide/windows/ro/mcp.png" alt="MCP" caption="MCP" steps={[{"text": "Verifică lista de clienți și retrage accesul celor pe care nu îi mai folosești.", "x": 19, "y": 48}]} />

### Verifică o cerere de semnare prin MCP

1. Încearcă mai întâi `verify_pdf` cu `Contract.pdf`. Pentru semnare, alege în eSemnBun un cititor de carduri sau un telefon asociat. Cere clientului să pregătească semnarea prin `prepare_signing`. Indică numele exact al fișierului, fără calea dosarului.
   Pentru 2–10 PDF-uri de cel mult 32 MiB în total, cere clientului să apeleze `prepare_signing_batch` o singură dată. Verifică fiecare PDF și ajustează ștampila separat. O singură aprobare acoperă întreaga listă.
2. Ai cinci minute să verifici numele clientului, documentul, paginile și semnatarul. Dacă a fost propusă o ștampilă, îi poți schimba paginile, dimensiunea sau poziția. Refuză orice cerere neașteptată.
3. Aprobă în eSemnBun. Dacă folosești telefonul, confirmă pe telefon. Nu da PIN-ul clientului.
4. Verifică în `get_job` numele fiecărei copii salvate (`output_filename`). Dacă primește `output_path`, agentul trebuie să verifice amprenta fișierului folosind `output_sha256` înainte să ți-l ofere. Chiar dacă semnarea a eșuat sau a fost anulată, unele copii pot fi deja semnate. Verifică dosarul și nu retrimite automat cererea.

Poți revoca accesul fiecărui client în parte. Dacă schimbi sau elimini dosarul din setări, toți clienții pierd accesul. Fișierele rămân în dosar.

## Criptează un fișier cu parolă

Deschide **Protejează fișiere** în partea de jos a barei de navigare și alege **Criptează**, **Decriptează** sau **Elimină fișierul**. Alege un fișier accesibil; derulează formularul la nevoie.

Nu ai nevoie de card. Creează o parolă pentru fișier și transmite-o destinatarului printr-un canal de încredere separat. Nu este PIN-ul cardului. Criptarea creează un rezultat separat; păstrează originalul până verifici rezultatul.

Alege **Parolă** și selectează AES-128, AES-192 sau AES-256. Opțiunea implicită este AES-256. Pentru a cripta pentru un destinatar, alege **Certificat RSA** și selectează certificatul său public de criptare (.cer sau .der). Implicit, folosește un certificat destinat criptării. **Compatibilitate cu cheia publică a cardului** permite explicit cheia RSA publică a cardului. Exportul sau criptarea reușită nu dovedesc că acel card poate decripta; cardul corespunzător trebuie să permită operația necesară cu cheia privată.

<GuideScreenshot src="/img/guide/windows/ro/protect-password-light.png" alt="Criptează un fișier cu parolă" steps={[{"text": "Alege fișierul de criptat.", "x": 36, "y": 29}, {"text": "Selectează AES-128, AES-192 sau AES-256. Opțiunea implicită este AES-256.", "x": 59, "y": 50}, {"text": "Introdu și confirmă o parolă nouă pentru fișier.", "x": 41, "y": 63}, {"text": "Alege Criptează, apoi salvează copia criptată.", "x": 41, "y": 88}]} />

<GuideScreenshot src="/img/guide/windows/ro/protect-certificate-light.png" alt="Criptează pentru un destinatar RSA" steps={[{"text": "Alege Certificat RSA.", "x": 46.7, "y": 41}, {"text": "Alege certificatul public de criptare al destinatarului.", "x": 40.0, "y": 60}, {"text": "Pentru a cripta pentru propriul card, conectează cititorul și citește certificatul său de criptare.", "x": 36.6, "y": 66}, {"text": "Folosește Compatibilitate cu cheia publică a cardului doar când fluxul cere cheia RSA publică a cardului.", "x": 42.3, "y": 50}]} />

Alege **Criptează** sau **Decriptează**, apoi **Salvează o copie** și alege un loc nou pentru rezultat. După salvare, fișierul apare în **Documente → Documente semnate**. Alege **Închide** pentru a închide operațiunea finalizată. Originalul este păstrat.

Lista **Documente semnate** include și fișiere criptate sau decriptate. Identifică rezultatul după numele fișierului și eticheta operațiunii. Criptarea nu creează o semnătură digitală; fișierele criptate trebuie decriptate înainte de deschiderea sau verificarea conținutului.

## Decriptează un fișier primit

Deschide **Protejează fișiere** în partea de jos a barei de navigare și alege **Criptează**, **Decriptează** sau **Elimină fișierul**. Alege un fișier accesibil; derulează formularul la nevoie.

Pentru un fișier criptat cu parolă, cere parola expeditorului printr-un canal de încredere separat. Fișierul specifică dimensiunea cheii AES. Pentru fișierele RSA, conectează cardul care conține cheia de criptare a destinatarului, citește cardul și autorizează decriptarea cu PIN-ul său.

<GuideScreenshot src="/img/guide/windows/ro/protect-decrypt-light.png" alt="Decriptează un fișier primit" steps={[{"text": "Alege fișierul criptat. Conținutul său determină metoda de decriptare.", "x": 33, "y": 33}, {"text": "Pentru un fișier criptat cu parolă, introdu parola primită de la expeditor.", "x": 40, "y": 60}, {"text": "Alege Decriptează și salvează rezultatul într-un fișier nou.", "x": 39, "y": 84}]} />

<GuideScreenshot src="/img/guide/windows/ro/protect-rsa-decrypt-light.png" alt="Pentru un fișier RSA, conectează cititorul și cardul destinatarului, apoi alege Citește cardul meu. Autorizează cu PIN-ul cardului." steps={[{"text": "Pentru un fișier RSA, conectează cititorul și cardul destinatarului, apoi alege Citește cardul meu. Autorizează cu PIN-ul cardului.", "x": 38.0, "y": 61}]} />

Deschide și verifică rezultatul salvat înainte de utilizare. Criptarea compatibilă MoldSign nu autentifică conținutul: decriptarea reușită nu dovedește singură integritatea sau parola corectă.

Alege **Criptează** sau **Decriptează**, apoi **Salvează o copie** și alege un loc nou pentru rezultat. După salvare, fișierul apare în **Documente → Documente semnate**. Alege **Închide** pentru a închide operațiunea finalizată. Originalul este păstrat.

Lista **Documente semnate** include și fișiere criptate sau decriptate. Identifică rezultatul după numele fișierului și eticheta operațiunii. Criptarea nu creează o semnătură digitală; fișierele criptate trebuie decriptate înainte de deschiderea sau verificarea conținutului.

## Elimină un fișier local

Deschide **Protejează fișiere** în partea de jos a barei de navigare și alege **Criptează**, **Decriptează** sau **Elimină fișierul**. Alege un fișier accesibil; derulează formularul la nevoie.

Doar pe desktop. Operațiunea elimină definitiv un fișier local obișnuit acceptat, după confirmare. Nu garantează ștergerea de pe SSD, din instantanee, copii de rezervă sau alte copii. Locațiile neacceptate și legăturile sunt refuzate. Furnizorii de documente mobili nu acceptă operațiunea.

<GuideScreenshot src="/img/guide/windows/ro/protect-remove-light.png" alt="Elimină un fișier local" steps={[{"text": "Alege fișierul și citește numele acestuia și avertismentul de ștergere.", "x": 33, "y": 43}, {"text": "Confirmă ștergerea doar după ce ai verificat fișierul selectat.", "x": 38, "y": 61}, {"text": "Alege Elimină fișierul pentru a finaliza operația.", "x": 39, "y": 74}]} />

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

## Cardul, fotografia și PIN-ul

Poți semna fără a scana versoul cardului. Pentru citirea fotografiei și a datelor personale nu ai nevoie de PIN-ul de semnare.

Deschide **Setări → Carduri și dispozitive**. Alege un card cu care ai semnat sau selectează **Adaugă un card** cu cardul introdus în cititor. Verifică numele și certificatul înainte să continui.

<GuideScreenshot src="/img/guide/windows/ro/saved-cards.png" alt="Carduri salvate" caption="Carduri salvate" steps={[{"text": "Alege Previzualizare pentru a deschide copia salvată.", "x": 84, "y": 31}]} />

### Adaugă fotografia și datele

Deschide fotografia și datele cardului. Alege cititorul pentru a citi cipul.

Scanează toate cele trei rânduri din partea de jos a versoului. Poți alege și o fotografie sau introduce manual cele trei valori de pe fața cardului. Verifică numărul documentului, data nașterii și **data expirării documentului**. Certificatul de semnare poate expira la altă dată.

Pune același card înapoi în cititor. Pornește citirea, verifică fotografia și decide dacă salvezi copia. Pentru a folosi telefonul asociat, alege cardul pe telefon, solicită datele salvate și aprobă transferul pe telefon.

<GuideScreenshot src="/img/guide/windows/ro/identity.png" alt="Fotografia și datele documentului" caption="Fotografia și datele documentului" steps={[{"text": "Compară data expirării documentului cu data de pe card.", "x": 79, "y": 43}]} />

### Salvează PIN-ul de semnare

Alege **Salvează PIN-ul** pentru card și introdu de două ori PIN-ul de semnare actual. Windows Hello protejează PIN-ul salvat pe acest computer. Salvarea nu modifică PIN-ul de pe card. Cardul îl verifică la semnare.

După actualizare, caută mai întâi cardul în listă. Dacă vezi doar un PIN salvat sau o copie mai veche, introdu același card în cititor pentru ca aplicația să-i poată identifica certificatul de semnare. Verifică titularul înainte de a face modificări.

### Vezi sau elimină un card

Poți debloca o copie fără card. Copiază valorile pe rând sau exportă fotografia într-un fișier. Sub listă alege durata deblocării ori blochează datele imediat după consultare. PIN-ul de semnare este protejat separat. Pentru a-l salva pe computer, introdu cardul corespunzător, alege opțiunea PIN și introdu PIN-ul existent.

Dacă ștergi PIN-ul salvat, păstrezi cardul și fotografia. Ștergerea copiei salvate elimină fotografia și datele personale. Dacă elimini cardul, ștergi și PIN-ul salvat și toate datele asociate de pe dispozitiv. Documentele semnate și fotografiile exportate rămân unde le-ai salvat.

### PIN-uri de token USB salvate

Când este disponibilă stocarea protejată, salvarea PIN-ului unui token nativ este opțională și rămâne dezactivată până o alegi. Datele salvate aparțin tokenului, certificatului și rolului PIN exact: **PIN utilizator** și **PIN de semnare** rămân separate chiar dacă valorile coincid. Verifică rolul și certificatul înainte de aprobare. Un PIN separat de semnare permite un document per operație. Gestionează sau șterge PIN-urile tokenurilor din pagina **Tokenuri USB** a setărilor, inclusiv cu tokenul deconectat. Ștergerea unui PIN salvat nu schimbă PIN-ul tokenului.

PIN-ul se salvează doar după o semnătură reușită. Reutilizarea necesită autentificarea pe dispozitiv când este disponibilă.

### PIN-uri pentru clienți instalați

Când este disponibilă stocarea protejată, solicitările clienților desktop instalați oferă și ele alegerea de a salva PIN-ul. Acesta se stochează doar după o operație reușită cu semnătură verificată. Înregistrările rămân separate de PIN-urile și rolurile tokenurilor native. Reutilizarea nu omite aprobarea cererii sau accesul protejat. Integrarea SAC MPass candidată nu este încă disponibilă într-o versiune lansată și are propria înregistrare; fiecare autentificare necesită consimțământ nou și acces protejat.

### Schimbă PIN-ul eID

Pentru un eID eligibil aflat într-un cititor conectat la acest dispozitiv, deschide **Opțiuni card → Schimbă PIN-ul** pentru cardul selectat. Acțiunea este disponibilă și din setările sau detaliile sale. Schimbarea PIN-ului tokenurilor nu este disponibilă în eSemnBun.

---
title: "Linux — ghid desktop ilustrat"
sidebar_position: 7
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Linux — ghid desktop ilustrat

Pentru semnare ai nevoie de cartea de identitate și de PIN-ul de semnare. Salvarea fotografiei este opțională. Poți verifica documente fără card.

Instalează pachetul desktop x86-64 pentru distribuția ta din [Descărcări](/downloads/), apoi deschide eSemnBun din meniul de aplicații. Pachetele desktop DEB/RPM/Flatpak deschid aplicația grafică; depozitele și arhivele CLI instalează instrumentele de terminal. Consultă [ghidul CLI Linux](./linux-cli.md) pentru comenzile din terminal. Folosește un cititor USB compatibil sau un [telefon asociat](./linux/signing.md) cu NFC. Cheia privată rămâne pe card.

Sistemul necesită PC/SC și un driver CCID. Ubuntu: `sudo apt install pcscd libccid`. Fedora: `sudo dnf install pcsc-lite pcsc-lite-ccid`. Activează socketul cu `sudo systemctl enable --now pcscd.socket`. Rulează aplicația în sesiunea grafică; politica de acces prin SSH poate fi diferită.

**Cerințe minime pentru descărcările 0.2.26 x86-64**

| Ediție | Sistem sau mediu de execuție minim |
| --- | --- |
| Aplicație desktop DEB nativă | Ubuntu 24.04+ / Debian 13+; GTK 4.14+, libadwaita 1.5+ și WebKitGTK 6.0 |
| Aplicație desktop RPM nativă | Fedora 40+ |
| CLI DEB / RPM | Ubuntu 24.04+ / Debian 13+ (DEB); Fedora 39+ (RPM) |
| CLI TAR.GZ | glibc 2.38+, libstdc++ cu GLIBCXX 3.4.30+, OpenSSL 3, libxml2, zlib și pcsc-lite (`libpcsclite.so.1`); nu este pentru Alpine/musl |
| Depozitul Arch pentru CLI al proiectului | glibc 2.39+ |
| Aplicație desktop Flatpak | Flatpak și mediul de execuție GNOME 51, plus PC/SC pe gazdă. Versiunea minimă a distribuției gazdă nu a fost verificată. |

Toate descărcările Linux publicate sunt doar x86-64. Acestea sunt cerințele pachetelor și bibliotecilor verificate în descărcările publicate 0.2.26, nu o listă de teste pentru fiecare versiune de distribuție. Compilarea din surse poate avea alte cerințe.

## 1. Conectează cititorul

Conectează cititorul direct sau prin adaptorul USB potrivit. Detectarea cititorului și citirea certificatului nu cer PIN. O eroare a serviciului PC/SC diferă de un cititor deconectat.

<GuideScreenshot src="/img/guide/linux/ro/connect.png" alt="Conectează cititorul" steps={[{"text": "Deschide Semnează.", "x": 41, "y": 4}, {"text": "Conectează cititorul USB și citește mesajul.", "x": 50, "y": 27}]} />

### Tokenuri USB în 0.2.28

Profilurile native ePass2003 și SafeNet eToken IDPrime compatibile, inclusiv dispozitivele Fusion compatibile, pot semna direct. Verifică [profilurile și limitele](/devices/); numele modelului nu confirmă suportul. În **Semnează**, alege **Cititor de carduri sau token USB**, conectează tokenul și selectează certificatul de semnare exact înainte de a continua.

Dacă este ales **Telefon**, treci la **Cititor de carduri sau token USB** pentru un token conectat la acest calculator. Lasă tokenul conectat până la finalizarea semnării.

## 2. Introdu cardul

Introdu actul electronic și așteaptă citirea certificatului. Verifică titularul și expirarea înainte de semnare. Nu reconecta repetat în timpul unei operații.

<GuideScreenshot src="/img/guide/linux/ro/empty.png" alt="Introdu cardul" steps={[{"text": "Introdu cardul și așteaptă titularul și expirarea.", "x": 50, "y": 27}]} />

## 3. Alege identitatea corectă

Dacă ai conectat mai multe carduri, alege titularul corect din carusel. Verifică valabilitatea certificatului de semnare. Fotografia apare după ce o citești sau o deblochezi. Poți semna și fără fotografie.

<GuideScreenshot src="/img/guide/linux/ro/cards-current.png" alt="Deschide Preferințe din meniul aplicației, apoi Carduri și cititoare." steps={[{"text": "Alege Cititor de carduri pentru a folosi cardul conectat.", "x": 50, "y": 18}, {"text": "Alege cardul dorit din carusel.", "x": 50, "y": 34}, {"text": "Derulează pentru a vedea certificatul și cititorul conectat.", "x": 47, "y": 74}]} />

## 4. Adaugă documentele lotului

Alege sau trage toate documentele în Semnează. Poți selecta mai multe fișiere. Verifică numele și elimină intrările nedorite înainte de autorizare. Tragerea depinde de managerul de fișiere; selectorul rămâne disponibil.

<GuideScreenshot src="/img/guide/linux/ro/sign.png" alt="Adaugă documentele lotului" steps={[{"text": "Deschide Semnează.", "x": 41, "y": 4}, {"text": "Alege fișierele sau trage-le în zona punctată.", "x": 50, "y": 68}, {"text": "Elimină un fișier nedorit din meniul rândului.", "x": 73, "y": 44}, {"text": "Alege Semnează după verificarea întregului lot.", "x": 91, "y": 96}]} />

## 5. Alege formatul semnăturii

Semnătura PDF este PAdES-T și rămâne în PDF. Semnătura XML este XAdES-BES; XML cu marcă temporală este XAdES-T; XML cu date de validare este XAdES-C. Formatele cu marcă temporală/date de stare necesită serviciile de rețea corespunzătoare. Păstrează XML-ul detașat cu originalul nemodificat.

<GuideScreenshot src="/img/guide/linux/ro/format.png" alt="Alege formatul semnăturii" steps={[{"text": "Deschide meniul cu trei puncte.", "x": 70, "y": 44}, {"text": "Alege formatul cerut de destinatar.", "x": 70, "y": 60}, {"text": "Elimină un fișier nedorit din același meniu.", "x": 73, "y": 76}]} />

## 6. Plasează o ștampilă PDF opțională

Deschide meniul fișierului și alege Adaugă ștampilă. Ștampila vizibilă este opțională și nu înlocuiește semnătura criptografică. Nu acoperi conținutul important. PDF-ul exemplu este marcat explicit ca nesemnat.

<GuideScreenshot src="/img/guide/linux/ro/stamp.png" alt="Plasează o ștampilă PDF opțională" steps={[{"text": "Activează ștampila și alege paginile.", "x": 79, "y": 19}, {"text": "Trage/redimensionează ștampila în previzualizare.", "x": 22, "y": 44}, {"text": "Aplică plasarea sau anulează modificarea.", "x": 80, "y": 85}]} />

### Pagini de dimensiuni diferite

Alege o pagină, toate paginile sau un interval. Dacă PDF-ul conține pagini verticale și orizontale, verifică fiecare pagină selectată în previzualizare. Mută ștampila de pe text și redimensioneaz-o din colț. Imaginea își păstrează proporțiile. [Alege o imagine proprie](./linux/preferences.md) în setări. Ștampila vizibilă singură nu dovedește cine a semnat.

Ca să muți ștampila pe o singură pagină din cele selectate, dezactivează **Același loc pe fiecare pagină**. Deschide pagina și mută ștampila. Lasă opțiunea activată dacă vrei să muți toate ștampilele împreună.

## 7. Verifică și autorizează lotul

Folosește PIN-ul de semnare al cardului selectat, nu parola Linux. Verifică titularul și întregul lot. Un lot nou cere altă aprobare. Oprește-te după un PIN incorect și confirmă-l; încercările repetate pot bloca cardul. Dialogul de exemplu nu accesează seiful real și dezactivează memorarea.

<GuideScreenshot src="/img/guide/linux/ro/pin.png" alt="Verifică și autorizează lotul" steps={[{"text": "Verifică titularul și numele documentelor.", "x": 50, "y": 38}, {"text": "Introdu PIN-ul în câmpul protejat.", "x": 50, "y": 53}, {"text": "Alege Semnează; anulează o cerere neașteptată.", "x": 59, "y": 64}]} />

## 8. Așteaptă semnarea și marca temporală

Lasă cititorul conectat până la rezultat. Marca temporală necesită rețea. Eroarea de rețea diferă de PIN incorect; citește mesajul înaintea altei cereri deliberate.

<GuideScreenshot src="/img/guide/linux/ro/progress.png" alt="Așteaptă semnarea și marca temporală" steps={[{"text": "Așteaptă etapele curente și rezultatul final.", "x": 50, "y": 75}]} />

## 9. Găsește fișierul rezultat

Aplicația creează un rezultat separat, păstrând intrarea. Folosește rândul finalizat pentru deschidere/localizare. Păstrează originalul cu XML-ul detașat.

<GuideScreenshot src="/img/guide/linux/ro/success.png" alt="Găsește fișierul rezultat" steps={[{"text": "Deschide fișierul direct din rândul său.", "x": 72, "y": 40}, {"text": "Folosește butonul cu dosar pentru a localiza fișierul salvat.", "x": 80, "y": 40}]} />

## 10. Rezolvă eroarea unui document

Un lot poate conține rezultate și erori. Păstrează rezultatele finalizate, citește eroarea și corectează cauza înaintea unei noi cereri. PIN-ul nu este reîncercat automat, iar un fișier defect nu este reparat automat.

<GuideScreenshot src="/img/guide/linux/ro/failure.png" alt="Rezolvă eroarea unui document" steps={[{"text": "Citește eroarea fișierului înaintea altei cereri.", "x": 36, "y": 48}]} />

## 11. Verifică un PDF

Verificarea nu cere card sau PIN. Deschide Verifică și alege/trage PDF-ul sau XML-ul semnat. Sunt acceptate selecții multiple. Citește fiecare semnătură; numele și ștampila nu sunt dovezi. Verificarea offline nu stabilește revocarea curentă a certificatului.

<GuideScreenshot src="/img/guide/linux/ro/verify.png" alt="Verifică un PDF" steps={[{"text": "Deschide Verifică și alege fișierul semnat.", "x": 50, "y": 3}, {"text": "Citește verdictul și numărul semnăturilor.", "x": 50, "y": 24}, {"text": "Inspectează autorul, integritatea și încrederea.", "x": 27, "y": 68}]} />

## 12. Inspectează certificatul și detaliile tehnice

Derulează rezultatul și extinde Detalii certificat și Detalii tehnice. Integritatea, semnătura criptografică, încrederea și marca temporală sunt verificări distincte. Datele organizației emitente nu sunt identificatorul personal al semnatarului.

<GuideScreenshot src="/img/guide/linux/ro/certificate.png" alt="Inspectează certificatul și detaliile tehnice" steps={[{"text": "Deschide detaliile certificatului și verifică emitentul și valabilitatea.", "x": 29, "y": 37}, {"text": "Consultă câmpurile semnăturii. Selectează din nou titlul pentru a restrânge detaliile.", "x": 29, "y": 55}]} />

## 13. Recunoaște un document modificat

Un rezultat invalid poate însemna că documentul nu mai corespunde conținutului semnat. Cere expeditorului copia intactă și verific-o. Redenumirea sau o ștampilă nouă nu repară semnătura.

<GuideScreenshot src="/img/guide/linux/ro/invalid.png" alt="Recunoaște un document modificat" steps={[{"text": "Citește verdictul invalid.", "x": 49, "y": 22}, {"text": "Inspectează verificarea nereușită.", "x": 47, "y": 63}]} />

## 14. Deosebește încrederea neconfirmată

Un lanț necunoscut/neconfirmat diferă de modificarea dovedită. Verifică separat integritatea și semnătura și aplică politica destinatarului pentru certificate.

<GuideScreenshot src="/img/guide/linux/ro/untrusted.png" alt="Deosebește încrederea neconfirmată" steps={[{"text": "Citește verdictul neconfirmat.", "x": 48, "y": 22}, {"text": "Inspectează separat lanțul de încredere.", "x": 70, "y": 75}]} />

## 15. Recunoaște un fișier nesemnat

Lipsa unei semnături recunoscute înseamnă că acest fișier nu are o semnătură verificabilă de aplicație. O imagine scanată sau o ștampilă nu o înlocuiește. Cere rezultatul electronic semnat.

<GuideScreenshot src="/img/guide/linux/ro/unsigned.png" alt="Recunoaște un fișier nesemnat" steps={[{"text": "Citește lipsa semnăturii înainte de a trimite fișierul ca semnat.", "x": 49, "y": 22}]} />

## 16. Verifică XML detașat cu originalul

Pentru XAdES detașat, pune originalul exact și nemodificat lângă XML, cu numele referit de semnătură, apoi alege XML-ul din nou în Verifică. Această versiune Linux nu are selector integrat pentru originale: relația este rezolvată din dosarul XML-ului. Lipsa originalului împiedică o concluzie completă asupra integrității.

<GuideScreenshot src="/img/guide/linux/ro/verify.png" alt="Verifică XML detașat cu originalul" steps={[{"text": "Păstrează XML-ul și originalul împreună, apoi verifică XML-ul din nou.", "x": 50, "y": 3}]} />

## 17. Găsește documentele semnate

În **Documente semnate** găsești și fișiere criptate sau decriptate. Selectează un fișier semnat pentru detaliile semnăturii. Un fișier criptat oferă decriptarea; conținutul criptat nu este trimis la verificarea semnăturii. Fișierele decriptate își păstrează tipul rezultatului și pot fi deschise sau exportate.

Documente conține colecția rezultatelor semnate și un Istoric separat al operațiilor. Intrările trimit la fișiere și nu înlocuiesc o copie de rezervă. Un fișier mutat trebuie selectat din nou la noua locație.

<GuideScreenshot src="/img/guide/linux/ro/documents.png" alt="Găsește documentele semnate" steps={[{"text": "Selectează numele fișierului pentru a-i examina semnăturile.", "x": 28, "y": 23}, {"text": "Deschide fișierul direct din rândul său.", "x": 67, "y": 23}, {"text": "Folosește butonul cu dosar pentru a localiza fișierul salvat.", "x": 76, "y": 23}]} />

## 18. Deschide detaliile semnării

Selectează numele unui fișier salvat pentru a-i verifica conținutul actual în fereastra de detalii. Exemplul folosește un semnatar fictiv și un certificat autosemnat, astfel că lanțul de încredere nu este confirmat. Poți deschide documentul sau dosarul său din partea de jos a ferestrei.

<GuideScreenshot src="/img/guide/linux/ro/details.png" alt="Deschide detaliile semnării" steps={[{"text": "Citește rezultatul verificării și verifică semnatarul.", "x": 37, "y": 36}, {"text": "Deschide documentul sau afișează-l în dosarul său.", "x": 65, "y": 72}]} />

## 19. Golește istoricul păstrând documentele

Treci la Istoric, alege Golește lista și citește confirmarea. Eliminarea istoricului nu șterge fișierele sau colecția separată de documente semnate. Revino apoi la colecție.

<GuideScreenshot src="/img/guide/linux/ro/history.png" alt="Golește istoricul păstrând documentele" steps={[{"text": "Alege Istoric pentru a vedea operațiunile recente.", "x": 14, "y": 10}, {"text": "Golește lista și confirmă eliminarea doar a istoricului.", "x": 73, "y": 18}]} />

<GuideScreenshot src="/img/guide/linux/ro/history-confirm.png" alt="Golește istoricul păstrând documentele" start={3} steps={[{"x": 57, "y": 55, "text": "Citește confirmarea pentru istoric, apoi alege Golește lista sau Anulează. Documentele semnate rămân disponibile."}]} />

## 20. Alege limba și aspectul

Alege un card în [**Preferințe → Carduri și dispozitive**](./linux/saved-cards.md) pentru a verifica certificatul, a adăuga fotografia sau a gestiona PIN-ul salvat. Poți sări peste fotografie și să semnezi imediat.

În **Preferințe → General**, activează **Mod demonstrativ** și confirmă pentru a încerca aplicația cu carduri fictive și documente de exemplu. Rezultatele sunt simulări și nu reprezintă semnături valide. Revino la fereastra inițială pentru a semna cu propriul card.

<GuideScreenshot src="/img/guide/linux/ro/settings-current.png" alt="Setări de semnare" caption="Setări de semnare" steps={[{"text": "Alege metoda de semnare și deschide Carduri salvate.", "x": 24, "y": 47}]} />

### Personalizează ștampila

Deschide secțiunea **Ștampilă** din setări. Alege stema, opțiunea fără imagine sau o imagine personalizată. Selectează un fișier PNG, JPEG ori SVG simplu și verifică previzualizarea. Alege motivul semnării și dacă apare numele aplicației. Cererile de pe site-uri folosesc motivul standard.

<GuideScreenshot src="/img/guide/linux/ro/stamp-settings.png" alt="Setările ștampilei" caption="Setările ștampilei" steps={[{"text": "Selectează imaginea pentru ștampilă.", "x": 74, "y": 40}]} />

### Verifică cititorul

În **Diagnosticare**, folosește raportul dispozitivului ca să verifici un cititor sau token fără PIN. Raportul identifică dispozitivele; semnarea necesită un profil acceptat și un certificat eligibil. Verifică raportul înainte de a-l trimite.

Dacă problema apare doar uneori, activează **Jurnal de diagnosticare** în aceeași secțiune, reproduce problema o dată și oprește înregistrarea. Verifică jurnalul înainte să îl trimiți. Îl poți șterge tot aici.

## 21. Gestionează PIN-urile și accesul site-urilor

Deblochează portcheiul sistemului când ți se cere. Salvează PIN-ul doar în contul propriu. Pentru semnarea pe site-uri verifică conexiunea pentru browser în Preferințe și lasă aplicația deschisă.

<GuideScreenshot src="/img/guide/linux/ro/settings.png" alt="Preferințe" caption="Preferințe" steps={[{"text": "Deschide raportul dispozitivului din Diagnosticare.", "x": 16, "y": 46}]} />

### Tokenuri USB în 0.2.28

Deschide **Preferințe → Carduri și dispozitive → Tokenuri USB**. Opțiunea stabilă **Tokenuri USB** controlează profilurile native separat de clienții instalați opționali. Este activă la o instalare nouă și păstrează o dezactivare explicită anterioară după actualizare. ePass2003 și IDPrime native nu necesită opțiunea experimentală.

Pe edițiile desktop compatibile, **Software client instalat** conține activări experimentale separate pentru profilul original SafeNet Java și ACS CryptoMate64. Software-ul compatibil trebuie să fie deja instalat. Când este disponibilă stocarea protejată, aceste căi oferă alegerea de a salva PIN-ul. Acesta se stochează doar după o operație reușită cu semnătură verificată. PIN-urile clienților salvate rămân separate de PIN-urile și rolurile tokenurilor native.

## 22. Păstrează aplicația disponibilă în fundal

Derulează în Preferințe la opțiunile de fundal și pornire. Rularea în fundal păstrează conexiunea browser după închiderea ferestrei. Pornirea la autentificare activează detectarea în fundal. Afișarea la introducerea cardului funcționează cât aplicația rulează; nu este un serviciu separat permanent.

<GuideScreenshot src="/img/guide/linux/ro/background.png" alt="Păstrează aplicația disponibilă în fundal" steps={[{"text": "Alege rularea în fundal și pornirea dacă sunt necesare.", "x": 68, "y": 42}, {"text": "Alege dacă introducerea cardului deschide aplicația pornită.", "x": 68, "y": 61}]} />

## 23. Găsește versiunea și actualizează sigur

Deschide meniul aplicației → Despre eSemnBun pentru versiune și site. Folosește verificarea actualizărilor când este disponibilă ori canalul original al pachetului. Instalează un pachet compatibil; verificarea nu înlocuiește aplicația automat. Pentru suport oferă versiunile și cititorul, niciodată PIN-ul.

<GuideScreenshot src="/img/guide/linux/ro/about.png" alt="Găsește versiunea și actualizează sigur" steps={[{"text": "Deschide Despre eSemnBun.", "x": 58, "y": 49}, {"text": "Citește versiunea și site-ul înainte de suport.", "x": 50, "y": 56}]} />

## 24. Deschide ajutorul și comenzile aplicației

Meniul aplicației oferă Preferințe, Despre, Verifică actualizările și Ieșire. Pentru ajutor online deschide [depanarea](/docs/troubleshooting). Închiderea ferestrei poate lăsa aplicația în fundal; alege Ieșire pentru oprire. Pentru automatizare continuă cu ghidul CLI Linux.

<GuideScreenshot src="/img/guide/linux/ro/menu.png" alt="Deschide ajutorul și comenzile aplicației" steps={[{"text": "Deschide meniul aplicației.", "x": 89, "y": 3}, {"text": "Alege Preferințe, Ajutor, actualizare sau Ieșire.", "x": 89, "y": 14}]} />

## 25. Aprobă o cerere locală de semnare MCP

Folosește aplicația desktop cu modul demonstrativ oprit. Las-o deschisă cât timp clientul este conectat.

1. Deschide **Preferințe → General → Automatizare locală → Server MCP local**. Alege un dosar dedicat. Clienții autorizați pot afla calea absolută a dosarului prin `get_pdf_folder` și pot verifica un PDF după nume prin `verify_pdf` fără altă confirmare. MCP nu listează fișierele.
2. Pune `Contract.pdf` direct în dosar. Folosește un PDF de cel mult 32 MiB. Activează MCP și așteaptă să pornească serverul.
3. Adaugă un client. Alege aplicația și dă-i un nume pe care îl vei recunoaște. Lista include Google Antigravity CLI, Claude Code, Cline CLI, Codex, Cursor, Gemini CLI, GitHub Copilot CLI, Kiro, OpenCode și Zed.
4. Creează și copiază configurarea. Adaugă intrarea eSemnBun în setările private ale clientului. Pentru alt client Streamable HTTP, folosește `http://127.0.0.1:18481/mcp` și lipește valoarea copiată, inclusiv `Bearer`, în antetul `Authorization`.
5. Lipește configurarea imediat. Aplicația șterge copia din clipboard după 60 de secunde. Nu trimite secretul prin chat. Dacă l-ai pierdut, revocă accesul clientului și adaugă-l din nou.

<GuideScreenshot src="/img/guide/linux/ro/mcp.png" alt="MCP" caption="MCP" steps={[{"text": "Alege un dosar dedicat înainte să activezi MCP.", "x": 19, "y": 46}]} />

### Verifică o cerere de semnare prin MCP

1. Încearcă mai întâi `verify_pdf` cu `Contract.pdf`. Pentru semnare, alege în eSemnBun un cititor de carduri sau un telefon asociat. Cere clientului să pregătească semnarea prin `prepare_signing`. Indică numele exact al fișierului, fără calea dosarului.
   Pentru 2–10 PDF-uri de cel mult 32 MiB în total, cere clientului să apeleze `prepare_signing_batch` o singură dată. Verifică fiecare PDF și ajustează ștampila separat. O singură aprobare acoperă întreaga listă.
2. Ai cinci minute să verifici numele clientului, documentul, paginile și semnatarul. Dacă a fost propusă o ștampilă, îi poți schimba paginile, dimensiunea sau poziția. Refuză orice cerere neașteptată.
3. Aprobă în eSemnBun. Dacă folosești telefonul, confirmă pe telefon. Nu da PIN-ul clientului.
4. Verifică în `get_job` numele fiecărei copii salvate (`output_filename`). Dacă primește `output_path`, agentul trebuie să verifice amprenta fișierului folosind `output_sha256` înainte să ți-l ofere. Chiar dacă semnarea a eșuat sau a fost anulată, unele copii pot fi deja semnate. Verifică dosarul și nu retrimite automat cererea.

Poți revoca accesul fiecărui client în parte. Dacă schimbi sau elimini dosarul din setări, toți clienții pierd accesul. Fișierele rămân în dosar.

## Folosește site-urile în browserul tău

Deschide **Browser** și alege o dală salvată (inclusiv MPass) sau introdu adresa site-ului. Site-ul se deschide în browserul implicit. Pentru a salva un site în eSemnBun, copiază adresa, revino în aplicație și alege **Marcaje → Adaugă marcaj**. Din **Gestionează marcajele** poți edita sau elimina site-urile salvate. În Preferințe activează conexiunea și deschide serviciul acceptat pe același calculator. Păstrează aplicația pornită. Verifică adresa solicitantului, documentele, cardul și operația în dialogul de consimțământ/PIN. Ștampilele pentru site-uri sunt opționale. Permite accesul MoldSign Desktop numai pentru clientul dorit. Identitatea HTTPS inclusă este folosită automat; Import înlocuiește deliberat identitatea. Nu ignora avertismentele certificatului browserului. Dacă altă aplicație ocupă porturile, finalizează operația ei și rezolvă conflictul. Consimțământul site-ului, citirea seifului și finalizarea pe portal nu sunt demonstrate de capturile izolate.

### Salvarea PIN-urilor tokenurilor USB

În aplicațiile candidate de pe platformele acceptate, solicitarea de PIN din aplicație pentru cererile web ePass2003 native oferă salvare opțională când este disponibilă stocarea protejată, ca la semnarea PDF. Fiecare cerere web USB necesită în continuare consimțământ nou și acces protejat la PIN-ul salvat. Aplicația stochează un PIN nou introdus în browser doar după reușita operației corespunzătoare și verificarea semnăturii. Acceptanța dedicată pentru acest flux extins rămâne în așteptare.

Calea desktop SafeNet MPass rămâne o integrare candidată, încă indisponibilă într-o versiune lansată. Când este disponibilă stocarea protejată, salvarea opțională folosește o înregistrare separată de PIN-urile și rolurile PDF native, doar după o operație reușită a cărei semnătură este verificată de eSemnBun. Fiecare autentificare necesită în continuare consimțământ nou și acces protejat. SAC compatibil rămâne o instalare separată, cu activare explicită. iOS și Android nu pot folosi această integrare desktop.

## Rezolvă problemele în siguranță

Fără cititor: verifică PC/SC, CCID, cablul și adaptorul. Cititor gol: introdu cardul și așteaptă. Titular greșit: alege cardul înainte de PIN. PIN incorect/blocat: oprește-te și contactează furnizorul când este necesar; aplicația nu îl poate debloca. Fișier indisponibil: selectează fișierul curent. Original lipsă: restabilește originalul nemodificat lângă XML. Pentru suport folosește exemple fictive și nu trimite PIN, documente confidențiale sau datele complete ale actului.

<!-- file-protection-guides -->

## Criptează un fișier cu parolă

Deschide meniul principal din antetul ferestrei, apoi **Protejează fișiere → Criptează**, **Decriptează** sau **Elimină fișierul**. Alege un fișier accesibil; derulează formularul la nevoie.

Nu ai nevoie de card. Creează o parolă pentru fișier și transmite-o destinatarului printr-un canal de încredere separat. Nu este PIN-ul cardului. Criptarea creează un rezultat separat; păstrează originalul până verifici rezultatul.

Alege **Parolă** și selectează AES-128, AES-192 sau AES-256. Opțiunea implicită este AES-256. Pentru a cripta pentru un destinatar, alege **Certificat RSA** și selectează certificatul său public de criptare (.cer sau .der). Implicit, folosește un certificat destinat criptării. **Compatibilitate cu cheia publică a cardului** permite explicit cheia RSA publică a cardului. Exportul sau criptarea reușită nu dovedesc că acel card poate decripta; cardul corespunzător trebuie să permită operația necesară cu cheia privată.

<GuideScreenshot src="/img/guide/linux/ro/protect-password-light.png" alt="Criptează un fișier cu parolă" steps={[{"text": "Alege fișierul de criptat.", "x": 50, "y": 31}, {"text": "Selectează AES-128, AES-192 sau AES-256. Opțiunea implicită este AES-256.", "x": 45, "y": 52}, {"text": "Introdu și confirmă o parolă nouă pentru fișier.", "x": 31, "y": 64}, {"text": "Alege Criptează, apoi salvează copia criptată.", "x": 50, "y": 85}]} />

<GuideScreenshot src="/img/guide/linux/ro/protect-certificate-light.png" alt="Criptează pentru un destinatar RSA" steps={[{"text": "Alege Certificat RSA.", "x": 40.1, "y": 44}, {"text": "Alege certificatul public de criptare al destinatarului.", "x": 50.0, "y": 58}, {"text": "Pentru a cripta pentru propriul card, conectează cititorul și citește certificatul său de criptare.", "x": 50.0, "y": 63}, {"text": "Folosește Compatibilitate cu cheia publică a cardului doar când fluxul cere cheia RSA publică a cardului.", "x": 40.6, "y": 53}]} />

Alege **Criptează** sau **Decriptează**, apoi **Salvează o copie** și alege un loc nou pentru rezultat. După salvare, fișierul apare în **Documente → Documente semnate**. Folosește butonul de închidere din antetul ferestrei la final. Originalul este păstrat.

Lista **Documente semnate** include și fișiere criptate sau decriptate. Identifică rezultatul după numele fișierului și eticheta operațiunii. Criptarea nu creează o semnătură digitală; fișierele criptate trebuie decriptate înainte de deschiderea sau verificarea conținutului.

## Decriptează un fișier primit

Deschide meniul principal din antetul ferestrei, apoi **Protejează fișiere → Criptează**, **Decriptează** sau **Elimină fișierul**. Alege un fișier accesibil; derulează formularul la nevoie.

Pentru un fișier criptat cu parolă, cere parola expeditorului printr-un canal de încredere separat. Fișierul specifică dimensiunea cheii AES. Pentru fișierele RSA, conectează cardul care conține cheia de criptare a destinatarului, citește cardul și autorizează decriptarea cu PIN-ul său.

<GuideScreenshot src="/img/guide/linux/ro/protect-decrypt-light.png" alt="Decriptează un fișier primit" steps={[{"text": "Alege fișierul criptat. Conținutul său determină metoda de decriptare.", "x": 50, "y": 31}, {"text": "Pentru un fișier criptat cu parolă, introdu parola primită de la expeditor.", "x": 30, "y": 55}, {"text": "Alege Decriptează și salvează rezultatul într-un fișier nou.", "x": 50, "y": 85}]} />

<GuideScreenshot src="/img/guide/linux/ro/protect-rsa-decrypt-light.png" alt="Pentru un fișier RSA, conectează cititorul și cardul destinatarului, apoi alege Citește cardul meu. Autorizează cu PIN-ul cardului." steps={[{"text": "Pentru un fișier RSA, conectează cititorul și cardul destinatarului, apoi alege Citește cardul meu. Autorizează cu PIN-ul cardului.", "x": 50.0, "y": 60}]} />

Deschide și verifică rezultatul salvat înainte de utilizare. Criptarea compatibilă MoldSign nu autentifică conținutul: decriptarea reușită nu dovedește singură integritatea sau parola corectă.

Alege **Criptează** sau **Decriptează**, apoi **Salvează o copie** și alege un loc nou pentru rezultat. După salvare, fișierul apare în **Documente → Documente semnate**. Folosește butonul de închidere din antetul ferestrei la final. Originalul este păstrat.

Lista **Documente semnate** include și fișiere criptate sau decriptate. Identifică rezultatul după numele fișierului și eticheta operațiunii. Criptarea nu creează o semnătură digitală; fișierele criptate trebuie decriptate înainte de deschiderea sau verificarea conținutului.

## Elimină un fișier local

Deschide meniul principal din antetul ferestrei, apoi **Protejează fișiere → Criptează**, **Decriptează** sau **Elimină fișierul**. Alege un fișier accesibil; derulează formularul la nevoie.

Doar pe desktop. Operațiunea elimină definitiv un fișier local obișnuit acceptat, după confirmare. Nu garantează ștergerea de pe SSD, din instantanee, copii de rezervă sau alte copii. Locațiile neacceptate și legăturile sunt refuzate. Furnizorii de documente mobili nu acceptă operațiunea.

<GuideScreenshot src="/img/guide/linux/ro/protect-remove-light.png" alt="Elimină un fișier local" steps={[{"text": "Alege fișierul și citește numele acestuia și avertismentul de ștergere.", "x": 50, "y": 31}, {"text": "Confirmă ștergerea doar după ce ai verificat fișierul selectat.", "x": 36, "y": 80}, {"text": "Alege Elimină fișierul pentru a finaliza operația.", "x": 50, "y": 85}]} />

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

## Cardul, fotografia și PIN-ul

Poți semna fără a scana versoul cardului. Pentru citirea fotografiei și a datelor personale nu ai nevoie de PIN-ul de semnare.

Deschide **Preferințe → Carduri și dispozitive**. Alege un card cu care ai semnat sau selectează **Adaugă un card** cu cardul introdus în cititor. Verifică numele și certificatul înainte să continui.

<GuideScreenshot src="/img/guide/linux/ro/saved-pins.png" alt="Carduri salvate" caption="Carduri salvate" steps={[{"text": "Alege Vezi detaliile pentru a debloca fotografia salvată.", "x": 18, "y": 28}]} />

### Adaugă fotografia și datele

Deschide fotografia și datele cardului. Alege cititorul pentru a citi cipul.

Scanează toate cele trei rânduri din partea de jos a versoului. Poți alege și o fotografie sau introduce manual cele trei valori de pe fața cardului. Verifică numărul documentului, data nașterii și **data expirării documentului**. Certificatul de semnare poate expira la altă dată.

Dacă aplicația solicită recunoașterea textului, instalează Tesseract 5 cu datele pentru limba engleză. Poți introduce valorile manual și fără Tesseract.

Pune același card înapoi în cititor. Pornește citirea, verifică fotografia și decide dacă salvezi copia. Pentru a folosi telefonul asociat, alege cardul pe telefon, solicită datele salvate și aprobă transferul pe telefon.

<GuideScreenshot src="/img/guide/linux/ro/identity.png" alt="Fotografia și datele documentului" caption="Fotografia și datele documentului" steps={[{"text": "Compară data expirării documentului cu data de pe card.", "x": 79, "y": 74}]} />

### Salvează PIN-ul de semnare

Lasă cardul în cititor și alege **Setează PIN-ul**. Introdu PIN-ul de semnare existent și deblochează portcheiul sistemului dacă ți se cere. Salvarea nu modifică PIN-ul de pe card. Cardul îl verifică la semnare.

După actualizare, caută mai întâi cardul în listă. Dacă vezi doar un PIN salvat sau o copie mai veche, introdu același card în cititor pentru ca aplicația să-i poată identifica certificatul de semnare. Verifică titularul înainte de a face modificări.

### Vezi sau elimină un card

Poți debloca o copie fără card. Copiază valorile pe rând sau exportă fotografia într-un fișier. Sub listă alege durata deblocării ori blochează datele imediat după consultare. PIN-ul de semnare este protejat separat. Pentru a-l salva pe computer, introdu cardul corespunzător, alege opțiunea PIN și introdu PIN-ul existent.

Dacă ștergi PIN-ul salvat, păstrezi cardul și fotografia. Ștergerea copiei salvate elimină fotografia și datele personale. Dacă elimini cardul, ștergi și PIN-ul salvat și toate datele asociate de pe dispozitiv. Documentele semnate și fotografiile exportate rămân unde le-ai salvat.

Deschide meniul cardului preferat și setează-l ca implicit. Dacă portcheiul sistemului este blocat, deblochează-l înainte să salvezi PIN-ul.

### PIN-uri de token USB salvate

Când este disponibilă stocarea protejată, salvarea PIN-ului unui token nativ este opțională și rămâne dezactivată până o alegi. Datele salvate aparțin tokenului, certificatului și rolului PIN exact: **PIN utilizator** și **PIN de semnare** rămân separate chiar dacă valorile coincid. Verifică rolul și certificatul înainte de aprobare. Un PIN separat de semnare permite un document per operație. Gestionează sau șterge PIN-urile tokenurilor din pagina **Tokenuri USB** a setărilor, inclusiv cu tokenul deconectat. Ștergerea unui PIN salvat nu schimbă PIN-ul tokenului.

PIN-ul se salvează în Secret Service doar după o semnătură reușită. Reutilizarea necesită confirmare locală explicită; nu promite o solicitare separată de deblocare a sistemului.

### PIN-uri pentru clienți instalați

Când este disponibilă stocarea protejată, solicitările clienților desktop instalați oferă și ele alegerea de a salva PIN-ul. Acesta se stochează doar după o operație reușită cu semnătură verificată. Înregistrările rămân separate de PIN-urile și rolurile tokenurilor native. Reutilizarea nu omite aprobarea cererii sau accesul protejat. Integrarea SAC MPass candidată nu este încă disponibilă într-o versiune lansată și are propria înregistrare; fiecare autentificare necesită consimțământ nou și acces protejat.

### Schimbă PIN-ul eID

Pentru un eID eligibil aflat într-un cititor conectat la acest dispozitiv, deschide **Opțiuni card → Schimbă PIN-ul** pentru cardul selectat. Acțiunea este disponibilă și din setările sau detaliile sale. Schimbarea PIN-ului tokenurilor nu este disponibilă în eSemnBun.

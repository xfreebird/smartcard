---
title: "macOS — ghid ilustrat pentru desktop"
sidebar_position: 2
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# macOS — ghid ilustrat pentru desktop

macOS 15+. Pentru semnare ai nevoie de cartea de identitate și de PIN-ul de semnare. Salvarea fotografiei este opțională. Poți verifica documente fără card.

## Instalează aplicația și conectează cititorul

Instalează eSemnBun din Mac App Store ori deschide [fișierul DMG](/downloads/), trage eSemnBun în Aplicații și deschide copia instalată. Ambele ediții includ MCP. Pentru comenzi în terminal, instalează [CLI separat](./macos-cli.md).

Pentru a semna, ai nevoie de macOS 15 sau mai nou, de un act de identitate electronic acceptat și de PIN-ul său de semnare. Pentru **Cititor de carduri sau token USB**, conectează la Mac un cititor USB compatibil, cu un adaptor USB-C dacă este necesar. Pentru **Telefon**, asociază un telefon care poate folosi cardul prin NFC sau printr-un cititor compatibil.

Atât ediția Mac App Store, cât și ediția independentă detectează cititoarele USB compatibile și cardurile introduse cât timp eSemnBun este pornit. Ediția Mac App Store permite și folosirea site-urilor compatibile într-un browser extern; Browser-ul integrat este opțional.

<GuideScreenshot src="/img/guide/macos/ro/connect.png" alt="Instalează aplicația și conectează cititorul" steps={[{"x": 5, "y": 12, "text": "Deschide Semnează în bara laterală."}, {"x": 59, "y": 26, "text": "Conectează cititorul USB. Ecranul se schimbă după detectarea lui."}]} />

### Tokenuri USB în 0.2.28

Profilurile native ePass2003 și SafeNet eToken IDPrime compatibile, inclusiv dispozitivele Fusion compatibile, pot semna direct. Verifică [profilurile și limitele](/devices/); numele modelului nu confirmă suportul. În **Semnează**, alege **Cititor de carduri sau token USB**, conectează tokenul și selectează certificatul de semnare exact înainte de a continua.

Dacă este ales **Telefon**, treci la **Cititor de carduri sau token USB** pentru un token conectat la acest calculator. Lasă tokenul conectat până la finalizarea semnării.

## Introdu cardul

Certificatul se citește fără PIN. Așteaptă afișarea titularului și a expirării înainte de semnare. Cheia privată de semnare rămâne pe card.

<GuideScreenshot src="/img/guide/macos/ro/empty-reader.png" alt="Introdu cardul" steps={[{"x": 59, "y": 26, "text": "Introdu cardul în cititorul detectat și lasă-l conectat."}]} />

## Alege identitatea și verifică certificatul

Verifică numele și certificatul cardului ales pentru semnare. Pe card apare o siluetă până când citești sau deblochezi fotografia. În **Setări → Carduri și tokenuri → Dispozitive conectate** poți consulta alt card sau token fără a schimba selecția pentru semnare. Pentru a reciti cardul, așteaptă încheierea operațiunii curente și folosește butonul din dreapta sus sau meniul contextual al cardului.

<GuideScreenshot src="/img/guide/macos/ro/cards-current.png" alt="Deschide Card în bara laterală pentru a verifica titularul și certificatul de semnare." steps={[{"text": "Deschide Card în bara laterală pentru a verifica titularul și certificatul de semnare.", "x": 10, "y": 31}, {"text": "Deschide Certificat de semnare pentru a verifica data expirării.", "x": 63, "y": 22}]} />

## Adaugă documentele și alege formatul

Un PDF folosește în mod normal PAdES-T: semnătura rămâne în PDF. Alte fișiere folosesc de obicei XAdES-T detașat: păstrează XML-ul împreună cu originalul nemodificat. Folosește controlul de format al fișierului dacă destinatarul cere un alt format acceptat. Meniul rândului permite eliminarea unui fișier adăugat din greșeală.

<GuideScreenshot src="/img/guide/macos/ro/sign.png" alt="Adaugă documentele și alege formatul" steps={[{"x": 5, "y": 12, "text": "Deschide Semnează."}, {"x": 67, "y": 61, "text": "Alege fișiere sau trage-le în zona punctată. Adaugă întregul lot înainte de semnare."}, {"x": 40, "y": 51, "text": "Verifică numele și formatul fiecărui fișier. Controlul ștampilei PDF este lângă format."}, {"x": 92, "y": 96, "text": "Verifică cardul selectat, apoi apasă butonul flotant Semnează din dreapta jos sau ⌘Return. Butonul arată numărul documentelor și rămâne vizibil în timpul derulării."}]} />

## Aplică o ștampilă vizibilă pe PDF

Deschide controlul Ștampilă oprită/Editează ștampila al unui PDF din listă. Ștampila vizibilă este opțională și nu înlocuiește semnătura criptografică. Pentru un PDF cu mai multe pagini, selectează pagina în previzualizare.

Textul ștampilei urmează limba aleasă în aplicație (română, engleză sau rusă).

Deschide fila **Ștampilă** din **Setări** pentru a alege motivul semnării PDF-urilor în aplicație și dacă vrei să apară rândul „Semnat cu eSemnBun”. Poți folosi stema Republicii Moldova, alege **Fără imagine** sau selecta un fișier SVG, PNG ori JPEG de pe Mac.

<GuideScreenshot src="/img/guide/macos/ro/stamp.png" alt="Aplică o ștampilă vizibilă pe PDF" steps={[{"x": 95, "y": 11, "text": "Activează Ștampilă vizibilă."}, {"x": 12, "y": 52, "text": "Trage ștampila pentru poziționare și un colț pentru redimensionare."}, {"x": 94, "y": 31, "text": "Alege pagina selectată sau toate paginile; opțional, aplică setarea tuturor PDF-urilor din lot."}, {"x": 92, "y": 95, "text": "Alege Aplică pentru a reveni la lista de semnare."}]} />

### Pagini de dimensiuni diferite

Alege o pagină, toate paginile sau un interval. Dacă PDF-ul conține pagini verticale și orizontale, verifică fiecare pagină selectată în previzualizare. Mută ștampila de pe text și redimensioneaz-o din colț. Imaginea își păstrează proporțiile. [Alege o imagine proprie](./macos/preferences.md) în setări. Ștampila vizibilă singură nu dovedește cine a semnat.

Ca să muți ștampila pe o singură pagină din cele selectate, dezactivează **Același loc pe fiecare pagină**. Deschide pagina și mută ștampila. Lasă opțiunea activată dacă vrei să muți toate ștampilele împreună.

## Autorizează lotul afișat

Folosește PIN-ul de semnare al cardului fizic selectat, nu parola de autentificare a Mac-ului. Oprește-te după un PIN incorect și verifică identitatea/PIN-ul înainte de o nouă încercare. Contorul încercărilor rămase protejează cardul. Un lot nou cere o nouă autorizare.

<GuideScreenshot src="/img/guide/macos/ro/pin.png" alt="Autorizează lotul afișat" steps={[{"x": 50, "y": 33, "text": "Verifică titularul și toate documentele afișate. Anulează dacă ceva nu corespunde."}, {"x": 50, "y": 49, "text": "Introdu PIN-ul cardului în câmpurile protejate."}, {"x": 78, "y": 60, "text": "Bifează Reține PIN-ul numai dacă dorești păstrarea lui în Portchei, cu deblocare prin autentificarea dispozitivului."}, {"x": 85, "y": 75, "text": "Alege Semnează după completarea PIN-ului; păstrează cititorul conectat până la final."}]} />

## Așteaptă semnarea și marca temporală

Lasă cititorul conectat în timpul semnării și obținerii mărcii temporale. Erorile de rețea/marcă temporală și fișierele nevalide diferă de un PIN incorect. Citește eroarea înainte de următorul pas.

<GuideScreenshot src="/img/guide/macos/ro/progress.png" alt="Așteaptă semnarea și marca temporală" steps={[{"x": 59, "y": 46, "text": "Așteaptă încheierea etapei curente."}]} />

## Găsește, previzualizează și partajează rezultatul

În **Semnează**, găsești fișierele finalizate la **Documente semnate**. Aici și în **Documente**, apasă **Semnături** lângă un fișier semnat pentru a vedea detaliile semnăturilor. Apasă **Previzualizare** pentru a vedea conținutul fișierului.

Ediția macOS independentă scrie de obicei un fișier nou lângă sursă, cu sufix de semnare, fără a suprascrie originalul. Ediția App Store folosește stocarea permisă și acțiunile explicite de export/partajare. Păstrează XML-ul detașat împreună cu originalul.

În ediția din Mac App Store poți alege un dosar în **Configurări → General → Documente** pentru copiile automate ale documentelor semnate. Alege dosarul în dialogul sistemului pentru a acorda acces.

<GuideScreenshot src="/img/guide/macos/ro/export-folder.png" alt="Alege un dosar pentru copiile automate ale documentelor semnate în ediția Mac App Store." steps={[{"text": "Alege un dosar pentru copiile automate ale documentelor semnate în ediția Mac App Store.", "x": 15, "y": 53}]} />

<GuideScreenshot src="/img/guide/macos/ro/success.png" alt="Alege Previzualizare lângă numele fișierului semnat. Comenzile alăturate salvează o copie, partajează documentul sau îl afișează în Finder." steps={[{"text": "Alege Previzualizare lângă numele fișierului semnat. Comenzile alăturate salvează o copie, partajează documentul sau îl afișează în Finder.", "x": 69, "y": 50}]} />

## Rezolvă o eroare de document

Un lot poate conține elemente reușite și eșuate. Păstrează rezultatele finalizate. Corectează fișierul sau conexiunea înainte de o nouă operațiune deliberată; PIN-ul nu se reîncearcă automat. Un PDF nevalid și nemodificat va eșua din nou.

<GuideScreenshot src="/img/guide/macos/ro/file-error.png" alt="Rezolvă o eroare de document" steps={[{"x": 42, "y": 56, "text": "Citește eroarea fișierului afectat; elimină-l din meniul rândului dacă este necesar."}]} />

## Verifică un PDF și fiecare semnătură

Verificarea nu cere cititor sau PIN. Ea verifică fișierul selectat, nu ștampila vizuală sau numele lui. Verificările offline nu stabilesc starea curentă de revocare a certificatului.

<GuideScreenshot src="/img/guide/macos/ro/verify.png" alt="Consultă întâi rezultatul pentru document. Deschide fiecare semnatar pentru a-i examina semnătura." steps={[{"text": "Consultă întâi rezultatul pentru document. Deschide fiecare semnatar pentru a-i examina semnătura.", "x": 37, "y": 30}]} />

## Citește integritatea, încrederea și detaliile certificatului

Semnătura criptografică validă, documentul intact, lanțul de încredere și marca temporală sunt verificări distincte. Derulează pentru toate câmpurile certificatului și detaliile tehnice. Numărul de înregistrare al emitentului nu este identificatorul personal al semnatarului.

<GuideScreenshot src="/img/guide/macos/ro/certificate.png" alt="Deschide Detaliile certificatului pentru a consulta certificatul public al semnatarului, emitentul și amprenta." steps={[{"text": "Deschide Detaliile certificatului pentru a consulta certificatul public al semnatarului, emitentul și amprenta.", "x": 40, "y": 70}]} />

<GuideScreenshot src="/img/guide/macos/ro/technical.png" alt="Deschide Detalii tehnice sub o semnătură pentru a citi raportul de verificare. Apasă din nou pe rând pentru a-l restrânge." steps={[{"text": "Deschide Detalii tehnice sub o semnătură pentru a citi raportul de verificare. Apasă din nou pe rând pentru a-l restrânge.", "x": 38, "y": 76}]} />

## Verifică XML-ul detașat cu originalul

Adaugă XML-ul în Verifică. Dacă amprenta documentului nu poate fi verificată, folosește acțiunea Alege originalele din rezultat. Selectează originalul exact și nemodificat, nu XML-ul semnat. Citește din nou rezultatul integrității. XML-ul singur poate fi insuficient pentru destinatar.

<GuideScreenshot src="/img/guide/macos/ro/verify-original.png" alt="Verifică XML-ul detașat cu originalul" steps={[{"x": 38, "y": 13, "text": "Adaugă semnătura XML detașată."}, {"x": 41, "y": 42, "text": "Citește rezultatul incomplet/original lipsă și furnizează originalul cerut."}]} />

## Recunoaște o semnătură nevalidă sau un document modificat

Un rezultat nevalid nu se repară prin redenumire sau adăugarea unei ștampile. Cere expeditorului o copie semnată intactă și verific-o.

<GuideScreenshot src="/img/guide/macos/ro/verify-invalid.png" alt="Recunoaște o semnătură nevalidă sau un document modificat" steps={[{"x": 39, "y": 30, "text": "Citește starea nevalidă a documentului și extinde autorul pentru verificarea eșuată."}]} />

## Deosebește încrederea neconfirmată

Încrederea neconfirmată diferă de modificarea dovedită a documentului. Citește semnătura și lanțul de încredere și urmează politica destinatarului privind certificatele.

<GuideScreenshot src="/img/guide/macos/ro/verify-untrusted.png" alt="Deosebește încrederea neconfirmată" steps={[{"x": 54, "y": 30, "text": "Citește starea de încredere neconfirmată și extinde detaliile."}]} />

## Recunoaște un document nesemnat

Imaginea unei semnături sau ștampile nu dovedește o semnătură electronică. Dacă nu este recunoscută nicio semnătură, cere rezultatul semnat efectiv, nu o captură sau copie scanată.

<GuideScreenshot src="/img/guide/macos/ro/verify-unsigned.png" alt="Recunoaște un document nesemnat" steps={[{"x": 45, "y": 30, "text": "Verifică rezultatul fără semnătură înainte de a prezenta fișierul ca semnat."}]} />

## Găsește un document semnat salvat

În **Documente → Documente semnate** găsești fișiere semnate, criptate și decriptate. Apasă **Semnături** lângă un fișier semnat pentru a vedea detaliile semnăturilor. Decriptează fișierul înainte de a verifica semnăturile. Poți deschide sau exporta copia decriptată.

Documentele și Istoricul operațiunilor sunt colecții separate. Intrările indică fișiere; dacă un fișier a fost mutat sau eliminat, selectează-l din nou din noua locație pentru verificare.

<GuideScreenshot src="/img/guide/macos/ro/documents.png" alt="Selectează numele unui fișier pentru a-i examina semnăturile. Folosește acțiunile de lângă nume pentru a-l previzualiza sau partaja." steps={[{"text": "Selectează numele unui fișier pentru a-i examina semnăturile. Folosește acțiunile de lângă nume pentru a-l previzualiza sau partaja.", "x": 86, "y": 18}]} />

În **Documente semnate** din Semnează sau Documente, alege **Semnături** lângă fișier pentru a consulta semnăturile fără să ieși din listă.

## Inspectează și transmite un document salvat

Fereastra cu detalii folosește aceeași prezentare ca Verifică. Inspectarea unui document salvat nu înlocuiește fișierele din spațiul Verifică. Previzualizarea arată fișierul, fără a fi o validare de securitate separată.

<GuideScreenshot src="/img/guide/macos/ro/details.png" alt="Deschide rândul unui semnatar pentru a vedea verificările. Sub raport poți alege Previzualizare sau Partajează." steps={[{"text": "Deschide rândul unui semnatar pentru a vedea verificările. Sub raport poți alege Previzualizare sau Partajează.", "x": 16, "y": 50}]} />

## Curăță istoricul păstrând documentele

În **Istoric**, apasă coșul și confirmă pentru a șterge doar lista de operațiuni. Fișierele rămân în **Documente semnate**.

<GuideScreenshot src="/img/guide/macos/ro/history.png" alt="În Istoric găsești numele fișierului, rezultatul și data. Deschide Documente semnate pentru a folosi fișierul rezultat." steps={[{"text": "În Istoric găsești numele fișierului, rezultatul și data. Deschide Documente semnate pentru a folosi fișierul rezultat.", "x": 42, "y": 10}]} />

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

## Configurează limba, aspectul și descoperirea în sistem

În **Setări → General**, activează **Mod demonstrativ** și confirmă pentru a încerca aplicația cu carduri fictive și documente de exemplu. Rezultatele sunt simulări și nu reprezintă semnături valide. Dezactivează-l înainte de a semna cu propriul card. Tot aici poți schimba limba și aspectul aplicației.

Deschide **Setări → Carduri și tokenuri**. Alege **Dispozitive conectate** ca să vezi un card sau un token, să salvezi PIN-ul ori să asociezi un telefon. În **Tokenuri USB** gestionezi suportul și PIN-urile tokenurilor salvate. **Cărți de identitate salvate** conține actele păstrate pe acest Mac; folosește **Adaugă o carte de identitate** pentru a înregistra unul.

În **Setări → Ștampilă** poți activa și **Arată ștampila la semnarea pe site-uri**. Semnarea pe site-uri folosește motivul standard.

Pentru descoperirea Spotlight/Siri activează Găsește documentele semnate în Siri și Spotlight. Sunt expuse numai numele și datele PDF/XML-urilor semnate, lizibile și deținute de aplicație. Conținutul, identitatea din certificat și PIN-ul nu sunt indexate. În ediția independentă, fișierele arbitrare de lângă originale nu sunt eligibile; sunt eligibile numai importurile deținute de aplicație. Dezactivează opțiunea pentru eliminarea indexului.

<GuideScreenshot src="/img/guide/macos/ro/settings.png" alt="Configurări generale" caption="Aspectul anterior al configurărilor generale" steps={[{"text": "Alege limba și aspectul în General.", "x": 92, "y": 34.6}]} />

Alege un card în [**Setări → Carduri și tokenuri → Cărți de identitate salvate**](./macos/saved-cards.md) pentru a verifica certificatul, a adăuga fotografia sau a gestiona datele salvate. Pentru a vedea un card sau token conectat, a salva PIN-ul ori a asocia un telefon, deschide **Dispozitive conectate** în aceeași filă.

### Personalizează ștampila

Deschide secțiunea **Ștampilă** din setări. Alege stema, opțiunea fără imagine sau o imagine personalizată. Selectează un fișier PNG, JPEG ori SVG simplu și verifică previzualizarea. Alege motivul semnării și dacă apare numele aplicației. Cererile de pe site-uri folosesc motivul standard.

<GuideScreenshot src="/img/guide/macos/ro/stamp-settings.png" alt="Setările ștampilei" caption="Setările ștampilei" steps={[{"text": "Verifică imaginea în previzualizare.", "x": 74, "y": 48}]} />

### Verifică cititorul

În **Diagnosticare**, folosește raportul dispozitivului ca să verifici un cititor sau token fără PIN. Raportul identifică dispozitivele; semnarea necesită un profil acceptat și un certificat eligibil. Verifică raportul înainte de a-l trimite.

Dacă problema apare doar uneori, activează **Jurnal de diagnosticare** în aceeași secțiune, reproduce problema o dată și oprește înregistrarea. Verifică jurnalul înainte să îl trimiți. Îl poți șterge tot aici.

<GuideScreenshot src="/img/guide/macos/ro/diagnostics.png" alt="Diagnosticare în setările generale" caption="Diagnosticare în setările generale" steps={[{"text": "Verifică cititorul cu ajutorul raportului dispozitivului.", "x": 23, "y": 87}]} />

### Tokenuri USB în 0.2.28

Deschide **Setări → Carduri și tokenuri → Tokenuri USB**. Opțiunea stabilă **Tokenuri USB** controlează profilurile native separat de clienții instalați opționali. Este activă la o instalare nouă și păstrează o dezactivare explicită anterioară după actualizare. ePass2003 și IDPrime native nu necesită opțiunea experimentală.

Pe edițiile desktop compatibile, **Software client instalat** conține activări experimentale separate pentru profilul original SafeNet Java și ACS CryptoMate64. Software-ul compatibil trebuie să fie deja instalat. Când este disponibilă stocarea protejată, aceste căi oferă alegerea de a salva PIN-ul. Acesta se stochează doar după o operație reușită cu semnătură verificată. PIN-urile clienților salvate rămân separate de PIN-urile și rolurile tokenurilor native.

## Folosește Scurtături și Siri

1. Deschide aplicația Apple **Scurtături** și creează o scurtătură. Caută acțiunile **eSemnBun**.
2. Adaugă **Deschide documentele**, **Pregătește PDF pentru semnare** sau **Verifică PDF-ul**. Acțiunile de fișier acceptă PDF-uri de maximum 32 MiB.
3. Rulează scurtătura și verifică ecranul eSemnBun deschis în prim-plan. Pregătirea nu semnează: conectează cardul potrivit și finalizează personal aprobarea Semnează/PIN.
4. Alege un nume ușor de reținut și invocă scurtătura prin Siri dacă limba și configurarea sistemului permit. Citește rezultatul complet al verificării în aplicație, inclusiv limitele de încredere.

Sugestiile sistemului, prezentarea nouă Siri pentru căutare/deschidere și limbile disponibile depind de macOS/SDK și de configurarea Siri. Invocarea live Siri nu este ilustrată și nu este declarată validată aici. Nicio scurtătură nu semnează în tăcere, nu schimbă PIN-ul și nu aprobă cereri de site.

## Găsește documente cu Spotlight și continuă cu Handoff

1. Activează descoperirea în General, ca mai sus. Semnează un PDF/XML eligibil, deținut de aplicație, și păstrează-l lizibil.
2. Deschide Spotlight cu **⌘Spațiu**, caută numele fișierului și selectează rezultatul eSemnBun. Aplicația deschide detaliile documentului salvat, dacă intrarea rămâne eligibilă.
3. Pentru continuare pe alt dispozitiv Apple, folosește același Cont Apple și activează Bluetooth, Wi-Fi și Handoff pe ambele. Deschide Documente în eSemnBun și folosește intrarea Handoff a sistemului pe celălalt dispozitiv.
4. Handoff reia **numai navigarea către Documente**. Nu copiază fișierul, nu transferă PIN-ul și nu continuă o semnătură în așteptare. Transferă fișierul separat prin metoda aleasă, dacă este necesar.

Indexarea Spotlight este opțională și limitată; un fișier scris lângă sursă de ediția independentă nu este automat eligibil.

## Aprobă o cerere locală de automatizare

### Conectează un client la serverul MCP integrat

Opțiunea este disponibilă în ediția independentă și în cea din Mac App Store. Este dezactivată implicit și funcționează doar cât timp eSemnBun rulează cu modul demonstrativ oprit. Nu ai nevoie de CLI.

1. Deschide **Setări → General → Automatizare locală → Gestionează MCP…**. Apasă **Alege un dosar…** și selectează un dosar separat. Pune PDF-ul direct în dosar (cel mult 32 MiB). Clienții autorizați pot afla calea absolută a dosarului prin `get_pdf_folder` și pot verifica un PDF după nume prin `verify_pdf` fără altă confirmare. MCP nu listează fișierele.
2. Selectează **Activează MCP pe acest Mac**. Așteaptă să apară **Pornit** înainte de a conecta un client.
3. Apasă **Adaugă un client…** și alege aplicația din meniul **Aplicație client**. În câmpul **Numele clientului**, introdu un nume unic pe care îl vei recunoaște în cererile de semnare sau păstrează numele sugerat, dacă apare.
4. Urmează instrucțiunile de mai jos pentru aplicația ta. eSemnBun copiază tokenul secret o singură dată și îl șterge din clipboard după 60 de secunde. Nu îl trimite în conversații și nu îl salva în fișiere partajate.
   - Pentru Google Antigravity CLI (agy), Claude Code, Cline CLI, Codex, Cursor, Gemini CLI, GitHub Copilot CLI, Kiro, OpenCode (2.x) sau Zed, deschide fișierul privat de configurare la calea indicată. Apasă **Creează și copiază** și adaugă configurația copiată în fișier, păstrând setările existente.
   - Dacă ai ales **Altă aplicație (Streamable HTTP)**, copiază mai întâi `http://127.0.0.1:18481/mcp`. În aplicația client, selectează Streamable HTTP, lipește adresa serverului și adaugă antetul `Authorization`. În eSemnBun, apasă **Creează și copiază**. Lipește în antet întreaga valoare copiată. Aceasta include deja prefixul `Bearer`.
5. Pentru semnare, alege în eSemnBun cititorul de carduri sau telefonul asociat și pregătește cardul. Cere clientului să verifice un PDF offline sau să-l pregătească pentru semnare. Indică numele exact, de exemplu `Contract.pdf`, fără calea către dosar.

Implicit, semnătura nu are ștampilă vizibilă. Dacă ceri una, clientul poate propune doar paginile, poziția și lățimea ștampilei.

> Pregătește `Contract.pdf` pentru semnare. Pune ștampila în stânga jos pe ultima pagină, astfel încât să ocupe 40% din lățimea paginii.

Pentru 2–10 PDF-uri de cel mult 32 MiB în total, cere clientului să apeleze `prepare_signing_batch` o singură dată. Verifică fiecare PDF și ajustează ștampila separat. O singură aprobare acoperă întreaga listă.

### Verifică o cerere de semnare prin MCP

1. În fereastra **Verifică cererea de semnare** de pe Mac, verifică numele clientului, fiecare pagină a PDF-ului și identitatea semnatarului. Apasă **Vezi detaliile** pentru a consulta amprentele SHA-256 ale PDF-ului și certificatului de semnare. Ai cinci minute pentru aprobare.
2. Dacă clientul a propus o ștampilă, o poți modifica direct în previzualizare. Schimbă paginile, trage ștampila pentru a o muta sau trage de un colț pentru a o redimensiona. Aplicația folosește imaginea aleasă pe Mac și motivul standard de semnare, dacă nu alegi alt motiv. Dezactivează **Arată ștampila în PDF** pentru a semna fără ea.
3. Apasă **Respinge** dacă nu aștepți cererea. Pentru a semna, apasă **Aprobă semnarea** și urmează instrucțiunile din eSemnBun. Dacă ai ales **Telefon**, confirmă și introdu PIN-ul pe telefon.
4. Verifică în `get_job` numele fiecărei copii salvate (`output_filename`). Dacă primește `output_path`, agentul trebuie să verifice amprenta fișierului folosind `output_sha256` înainte să ți-l ofere. Chiar dacă semnarea a eșuat sau a fost anulată, unele copii pot fi deja semnate. Verifică dosarul și nu retrimite automat cererea.

Doar clientul care a trimis cererea îi poate verifica starea sau poate solicita anularea. Starea rămâne `pending` până la rezultatul final. Anularea nu poate opri o semnare deja începută.

Metoda de semnare, starea dispozitivului și cea a PIN-ului rămân în eSemnBun. MCP nu transmite clientului PIN-ul sau conținutul PDF-ului. Clientul poate transmite furnizorului său căile locale, numele fișierelor, valorile hash și rezultatele.

Deconectează clientul când termini. Dacă pierzi tokenul, apasă **Revocă…** și adaugă din nou clientul. Dacă schimbi dosarul sau alegi **Uită dosarul…**, MCP se oprește și toți clienții pierd accesul.

<GuideScreenshot src="/img/guide/macos/ro/mcp.png" alt="MCP" caption="MCP" steps={[{"text": "Alege un dosar dedicat înainte să activezi MCP.", "x": 19, "y": 62}]} />

<GuideScreenshot src="/img/guide/macos/ro/mcp-client.png" alt="Configurarea clientului" caption="Configurarea clientului" steps={[{"text": "Alege aplicația care va cere acces.", "x": 76, "y": 24}]} />

<GuideScreenshot src="/img/guide/macos/ro/mcp-review.png" alt="Aprobarea PDF-ului" caption="Aprobarea PDF-ului" steps={[{"text": "Verifică documentul înainte de semnare.", "x": 23, "y": 28}]} />

## Configurările browserului și curățarea datelor

1. Deschide **Configurări → Conexiune cu browserul** și activează răspunsurile când ai nevoie de conexiunea locală. Atât ediția Mac App Store, cât și ediția independentă permit Browser-ul integrat și browserele externe compatibile.
2. Pentru un browser extern, lasă eSemnBun pornit pe același Mac, conectează cititorul USB, introdu cardul și așteaptă afișarea identității. Vizitează un site acceptat și acordă permisiunea de rețea locală cerută de browser pentru acel flux dorit. Verifică site-ul și identitatea selectată în eSemnBun înainte de a aproba o cerere.
3. Dacă MoldSign ocupă porturile, finalizează operațiunea sa și închide-l. Ediția independentă poate oferi o acțiune de închidere/reconectare; în ediția Mac App Store, închide tu aplicația care ocupă porturile, apoi reîncearcă conexiunea. Pentru un deținător necunoscut, rezolvă conflictul înainte de reîncercare. Nu ocoli avertismentele browserului privind certificatele.
4. În **Browser → meniul de marcaje → Șterge datele de navigare**, selectează memoria cache, cookie-urile și/sau istoricul și confirmă. Ștergerea cookie-urilor poate închide sesiunile. Documentele și PIN-urile salvate rămân.

În **Setări → Ștampilă**, activează **Arată ștampila la semnarea pe site-uri** pentru a alege poziția ștampilei când un site cere semnarea unui PDF compatibil. Semnarea pe site-uri folosește întotdeauna motivul standard. Ediția independentă oferă și acces pentru clienți desktop vechi; activează-l numai pentru software-ul pe care vrei să-l folosești. Ediția Mac App Store nu acceptă cereri din browser care conțin căi arbitrare către fișiere locale. Vezi [ghidul browserului](/docs/browser).

<GuideScreenshot src="/img/guide/macos/ro/bridge-settings.png" alt="Conexiunea pentru browser" caption="Conexiunea pentru browser" steps={[{"text": "Activează conexiunea înainte să deschizi un site în alt browser.", "x": 82, "y": 30}]} />

## Bara de meniu, pornirea, actualizările și ajutorul

1. Apasă pictograma eSemnBun din bara de meniu pentru fereastra principală, Configurări sau Despre. Închiderea ferestrei poate lăsa aplicația activă; alege **Ieșire** pentru oprire.
2. În **Configurări → General**, derulează la opțiunile de pornire. Activează **Pornește la autentificare** dacă dorești. Aprobările macOS sunt în **Configurări sistem → General → Elemente de autentificare**.
3. Activează **Deschide aplicația la conectarea cititorului sau introducerea cardului** la prima lansare sau în **Configurări → General** și aprobă elementul de fundal în configurările sistemului dacă macOS o cere. Un utilitar separat deschide apoi eSemnBun la introducerea cardului, chiar și după ieșire. Funcția este disponibilă atât în ediția Mac App Store, cât și în ediția independentă.
4. Pentru ediția independentă, folosește **Caută actualizări** și instalează DMG-ul nou. Copiile App Store se actualizează prin magazin. Păstrează același canal de distribuție.
5. În **Despre eSemnBun** găsești versiunea instalată; folosește Ajutor sau [Suport](/support), indicând versiunile aplicației/macOS, cititorul/adaptorul și pașii de reproducere. Nu trimite PIN-ul.

<GuideScreenshot src="/img/guide/macos/ro/onboarding.png" alt="Alege dacă aplicația pornește la autentificare sau se deschide la conectarea cititorului ori introducerea cardului. Poți schimba opțiunile mai târziu." steps={[{"text": "Alege dacă aplicația pornește la autentificare sau se deschide la conectarea cititorului ori introducerea cardului. Poți schimba opțiunile mai târziu.", "x": 36, "y": 51}]} />

<GuideScreenshot src="/img/guide/macos/ro/menu-bar.png" alt="Deschide eSemnBun din bara de meniu pentru a verifica starea cardului și a accesa documentele recente." steps={[{"text": "Verifică în bara de meniu ce card este activ și alege Semnează sau Verifică.", "x": 23, "y": 56}]} />

## Rezolvă problemele în siguranță

| Ce vezi | Acțiunea următoare |
| --- | --- |
| Niciun cititor | Reconectează cititorul/adaptorul compatibil; încearcă USB direct. |
| Cititor detectat, fără card | Introdu/reintrodu cardul și așteaptă certificatul. |
| Eroare de citire | Reintrodu cardul și citește eroarea înaintea altei operațiuni. |
| Titular greșit | Selectează cardul corect înainte de PIN. |
| PIN incorect / puține încercări | Oprește-te și confirmă PIN-ul; încercările repetate pot bloca cardul. |
| Fișier mutat / indisponibil | Selectează noua locație; lipsa fișierului nu este semnătură nevalidă. |
| Ediția Store nu scrie lângă sursă | Folosește destinația Export/Partajare. |
| Niciun rezultat Spotlight | Verifică activarea, apartenența la aplicație, accesul și timpul de indexare. |

Pentru semnare cu cititorul și verificare din terminal, consultă [ghidul CLI macOS](./macos-cli.md).

<!-- file-protection-guides -->

## Criptează un fișier cu parolă

În **Documente**, alege **Protejează fișiere** din bara de instrumente. În formular, alege **Criptează** sau **Decriptează**, apoi un fișier accesibil.

Nu ai nevoie de card. Creează o parolă pentru fișier și transmite-o destinatarului printr-un canal de încredere separat. Nu este PIN-ul cardului. Criptarea creează un rezultat separat; păstrează originalul până verifici rezultatul.

Alege **Parolă** și selectează AES-128, AES-192 sau AES-256. Opțiunea implicită este AES-256. Pentru a cripta pentru un destinatar, alege **Certificat RSA** și selectează certificatul său public de criptare (.cer sau .der). Implicit, folosește un certificat destinat criptării. **Compatibilitate cu cheia publică a cardului** permite explicit cheia RSA publică a cardului. Exportul sau criptarea reușită nu dovedesc că acel card poate decripta; cardul corespunzător trebuie să permită operația necesară cu cheia privată.

<GuideScreenshot src="/img/guide/macos/ro/documents-protection-light.png" alt="În Documente, deschide Protejează fișiere din bara de instrumente apăsând scutul." steps={[{"text": "Deschide Protejează fișiere în bara de instrumente din Documente.", "x": 89, "y": 11}]} />

<GuideScreenshot src="/img/guide/macos/ro/protect-password-light.png" alt="Selectează fișierul sursă și Parolă. Alege dimensiunea cheii AES, introdu și confirmă parola, apoi apasă Criptează." steps={[{"text": "Selectează fișierul sursă și Parolă. Alege dimensiunea cheii AES, introdu și confirmă parola, apoi apasă Criptează.", "x": 83, "y": 57}]} />

<GuideScreenshot src="/img/guide/macos/ro/protect-certificate-light.png" alt="Alege Certificat RSA, apoi selectează certificatul public de criptare al destinatarului. Criptarea nu cere PIN-ul destinatarului." steps={[{"text": "Alege Certificat RSA, apoi selectează certificatul public de criptare al destinatarului. Criptarea nu cere PIN-ul destinatarului.", "x": 29.2, "y": 60.7}, {"text": "Folosește Compatibilitate cu cheia publică a cardului doar când fluxul cere cheia RSA publică a cardului.", "x": 30.8, "y": 49.1}]} />

<GuideScreenshot src="/img/guide/macos/ro/protect-complete-light.png" alt="Rezultatul este salvat în Documente. Alege Salvează o copie pentru export sau Gata pentru a reveni." steps={[{"text": "Rezultatul este salvat în Documente. Alege Salvează o copie pentru export sau Gata pentru a reveni.", "x": 52, "y": 66}]} />

Alege **Criptează** sau **Decriptează**. Rezultatul nou este salvat automat în **Documente → Documente semnate**. Alege **Gata** pentru a reveni sau **Salvează o copie** pentru a-l exporta în Fișiere ori în alt loc. Originalul este păstrat.

Lista **Documente semnate** include și fișiere criptate și decriptate. Identifică rezultatul după numele fișierului și eticheta operațiunii. Criptarea nu semnează fișierul. Decriptează-l înainte de a deschide sau verifica documentul.

## Decriptează un fișier primit

În **Documente**, alege **Protejează fișiere** din bara de instrumente. În formular, alege **Criptează** sau **Decriptează**, apoi un fișier accesibil.

Pentru un fișier criptat cu parolă, cere parola expeditorului printr-un canal de încredere separat. Fișierul specifică dimensiunea cheii AES. Pentru fișierele RSA, conectează cardul care conține cheia de criptare a destinatarului, citește cardul și autorizează decriptarea cu PIN-ul său.

<GuideScreenshot src="/img/guide/macos/ro/documents-protection-light.png" alt="În Documente, deschide Protejează fișiere din bara de instrumente apăsând scutul." steps={[{"text": "Deschide Protejează fișiere în bara de instrumente din Documente.", "x": 89, "y": 11}]} />

<GuideScreenshot src="/img/guide/macos/ro/protect-decrypt-light.png" alt="Selectează fișierul criptat. Când apare Parolă, introdu parola primită separat de la expeditor și apasă Decriptează." steps={[{"text": "Selectează fișierul criptat. Când apare Parolă, introdu parola primită separat de la expeditor și apasă Decriptează.", "x": 92, "y": 50}]} />

<GuideScreenshot src="/img/guide/macos/ro/protect-rsa-decrypt.png" alt="Pentru un fișier RSA, conectează cititorul și cardul destinatarului, apoi alege Citește cardul meu. Autorizează cu PIN-ul cardului." steps={[{"text": "Pentru un fișier RSA, conectează cititorul și cardul destinatarului, apoi alege Citește cardul meu. Autorizează cu PIN-ul cardului.", "x": 21.2, "y": 57}]} />

<GuideScreenshot src="/img/guide/macos/ro/protect-decrypt-complete-light.png" alt="Rezultatul este salvat în Documente. Alege Salvează o copie pentru export sau Gata pentru a reveni." steps={[{"text": "Rezultatul este salvat în Documente. Alege Salvează o copie pentru export sau Gata pentru a reveni.", "x": 50, "y": 66}]} />

Deschide și verifică rezultatul salvat înainte de utilizare. Criptarea compatibilă MoldSign nu autentifică conținutul: decriptarea reușită nu dovedește singură integritatea sau parola corectă.

Alege **Criptează** sau **Decriptează**. Rezultatul nou este salvat automat în **Documente → Documente semnate**. Alege **Gata** pentru a reveni sau **Salvează o copie** pentru a-l exporta în Fișiere ori în alt loc. Originalul este păstrat.

Lista **Documente semnate** include și fișiere criptate și decriptate. Identifică rezultatul după numele fișierului și eticheta operațiunii. Criptarea nu semnează fișierul. Decriptează-l înainte de a deschide sau verifica documentul.

## Elimină un fișier local

În **Documente**, alege **Protejează fișiere** din bara de instrumente. Alege **Elimină fișierul** și selectează fișierul de eliminat.

Doar pe desktop. Operațiunea elimină definitiv un fișier local obișnuit acceptat, după confirmare. Nu garantează ștergerea de pe SSD, din instantanee, copii de rezervă sau alte copii. Locațiile neacceptate și legăturile sunt refuzate. Furnizorii de documente mobili nu acceptă operațiunea.

<GuideScreenshot src="/img/guide/macos/ro/protect-remove-light.png" alt="Verifică numele exact înainte să alegi Elimină fișierul. Aplicația îți cere confirmarea înainte de eliminare." steps={[{"text": "Verifică numele exact înainte să alegi Elimină fișierul. Aplicația îți cere confirmarea înainte de eliminare.", "x": 50, "y": 95}]} />

## Semnează cu cardul de la telefon

Telefonul asociat folosește cardul tău și transmite semnătura prin Bluetooth. Documentele rămân pe Mac. Introduci PIN-ul de semnare doar pe telefon.

Activează Bluetooth pe ambele dispozitive. Pe iPhone sau pe telefonul Android ai nevoie de eSemnBun și de NFC sau de un cititor compatibil.

1. Alege **Telefon** în bara de instrumente din **Semnează** sau deschide **Setări → Carduri și tokenuri → Dispozitive conectate** și alege **Telefon**. Apasă **Conectează un telefon…** și permite accesul la Bluetooth dacă ți se cere.
2. Computerul afișează un cod de conectare. Pe iPhone, deschide Camera, îndreapt-o spre cod și deschide legătura eSemnBun. Pe Android, deschide eSemnBun, apoi **Setări → Semnează pe un computer → Conectează un computer** și scanează codul acolo. Codul este valabil cinci minute și poate fi folosit o singură dată.
3. Confirmă pe telefon, apoi tastează pe telefon cele șase cifre pe care computerul le afișează acum. Conectează doar un telefon pe care îl ții în mână.
4. Ține eSemnBun deschis pe telefon cât semnezi. Linia de stare de sub card trece de la **Deschide eSemnBun pe ‹telefon›** la **‹telefon› este conectat**. Cardul afișat este cel ales pe telefon.
5. Adaugă documente și semnează ca de obicei. Urmărește linia de stare: **Confirmă pe telefon**, **Apropie cardul de telefon**, apoi **Se semnează…**. Pentru mai multe documente, telefonul cere PIN-ul o singură dată și cardul o dată pentru fiecare document.

Telefonul răspunde doar cât eSemnBun este deschis pe ecranul lui. Dacă este blocat sau altă aplicație este în față, legătura se încheie și computerul anunță acest lucru; deschide aplicația pe telefon și încearcă din nou. Un PIN greșit nu este reîncercat automat niciodată.

Cât timp este ales **Telefon**, site-urile care semnează prin eSemnBun primesc cardul de pe telefon, și numai pe acesta: în **Browser** și în alt browser de pe acest computer. Cererea apare pe telefon cu site-ul lângă numele computerului. Aprob-o și tastează PIN-ul acolo; pe computer nu se cere nimic. Pentru mai multe documente de pe același site telefonul întreabă o singură dată, apoi cere cardul o dată pentru fiecare document. O cerere locală de automatizare (MCP) urmează aceeași alegere: verifică și aprobă PDF-ul pe computer, apoi confirmă pe telefon și tastează PIN-ul acolo. Decriptarea fișierelor are nevoie în continuare de un cititor de carduri la acest computer.

Pentru a elimina un telefon, deschide **Opțiuni pentru telefon** și alege **Uită ‹telefon›**. Pe telefon, deschide **Setări → Semnează pe un computer** și alege **Uită** în dreptul acestui computer. Când uiți ultimul telefon, se șterge și cheia de conectare a acestui computer.

<GuideScreenshot src="/img/guide/macos/ro/phone.png" alt="Conectarea telefonului" caption="Conectarea telefonului" steps={[{"text": "Apasă Conectează un telefon pentru a începe asocierea.", "x": 59, "y": 71}]} />

## Cardul, fotografia și PIN-ul

Poți semna fără a scana versoul cardului. Pentru citirea fotografiei și a datelor personale nu ai nevoie de PIN-ul de semnare.

<GuideScreenshot src="/img/guide/macos/ro/saved-cards.png" alt="Carduri salvate" caption="Carduri salvate" steps={[{"text": "Apasă Previzualizare pentru a debloca fotografia și datele salvate.", "x": 77, "y": 35}]} />

### Adaugă un card sau fotografia și datele sale

După ce semnezi cu succes folosind un cititor conectat la acest Mac, cardul apare în **Setări → Carduri și tokenuri → Cărți de identitate salvate**, chiar dacă nu salvezi PIN-ul. Semnarea prin telefon nu adaugă automat cardul pe Mac.

Pentru a înregistra un card fără să semnezi, apasă **Adaugă o carte de identitate**. Dacă apare deja în listă și nu are fotografie, extinde-l și apasă **Adaugă date**. În ambele cazuri poți alege **Cititor de carduri** sau **Telefon**. Alegerea schimbă metoda de semnare în toată aplicația. Nu ai nevoie de PIN-ul de semnare.

**Cititor de carduri**

1. Introdu cardul, alege cititorul dacă sunt conectate mai multe și apasă **Citește cardul** pentru a deschide scanerul.
2. Arată camerei spatele cardului, alege o fotografie a acestuia sau introdu numărul documentului, data nașterii și data expirării. Verifică cele trei valori.
3. Dacă ai scos cardul, introdu același card în cititor. Apasă din nou **Citește cardul** și lasă cardul în cititor până apare fotografia.

**Telefon**

1. Ține eSemnBun deschis pe telefonul asociat. Așteaptă stabilirea conexiunii și verifică ce card este selectat pe telefon. Mac-ul folosește certificatul de semnare transmis de telefon prin conexiunea activă.
2. Pentru a înregistra un card nou, apasă **Adaugă o carte de identitate**. Mac-ul salvează doar certificatul de semnare și închide fereastra. Fotografia și PIN-ul rămân pe telefon.
3. Pentru a vedea apoi fotografia, extinde acel card în **Cărți de identitate salvate**. Dacă ai deja o copie pe Mac, alege **Previzualizare** și deblocheaz-o. În caz contrar, apasă **Adaugă date** și alege **Telefon**.
4. Pentru a solicita copia salvată pe iPhone, alege **Preia datele de pe iPhone**. Pe iPhone, verifică numele Mac-ului, aprobă transferul și autentifică-te.

Dacă ai citit cipul sau ai primit o copie de pe iPhone, verifică rezultatul. Alege **Salvează fotografia și datele** doar dacă vrei o copie protejată în Portchei pe acest Mac.

### Gestionează un card salvat

În **Pe acest Mac**, extinde un card. Verifică identificatorul cardului. Dacă apare **Certificat de semnătură**, extinde această secțiune pentru a verifica data expirării. Cardul ales pentru semnare rămâne același.

- La **Fotografie și date**, apasă **Previzualizare** pentru a deschide copia salvată fără a citi cipul. Folosește Touch ID sau parola Mac-ului când ți se cere. Poți deschide copia fără cardul fizic, chiar dacă aplicația afișează doar identificatorul cardului.
- Pentru o nouă citire, introdu același card, deschide detaliile din fila **Card** și alege **Citește de pe cip**. Aplicația poate folosi numărul documentului, data nașterii și data expirării din copia deblocată, fără să mai scanezi spatele cardului.
- Pentru a salva un **PIN pentru semnare** pe acest Mac, deschide **Setări → Carduri și tokenuri → Dispozitive conectate**, selectează cardul corespunzător și apasă **Salvează PIN-ul**. Introdu PIN-ul de două ori. Când semnezi prin **Telefon**, PIN-ul rămâne pe telefon.

Apasă **…** lângă numele cardului pentru a deschide **Opțiuni pentru card**. Alege ce vrei să ștergi și confirmă.

- **Șterge PIN-ul salvat** păstrează cardul și celelalte date.
- **Șterge copia salvată** elimină fotografia și datele documentului, inclusiv valorile salvate anterior separat pentru citirea cipului.
- **Șterge datele salvate** apare dacă ai salvat doar cele trei valori pentru citirea cipului. Le poți folosi în continuare pentru a citi același card până când le ștergi.
- **Uită cardul** elimină cardul și toate datele sale salvate pe acest Mac. **Documentele semnate și fișierele exportate rămân acolo unde le-ai salvat.**

Dacă ai salvat mai multe PIN-uri, sub listă apare **Șterge toate PIN-urile**.

### Alege cât timp rămân deblocate datele

În partea de jos a paginii **Setări → Carduri și tokenuri → Cărți de identitate salvate**, la **Păstrează datele deblocate**, alege **Cere de fiecare dată**, 1, 5, 15, 30 sau 60 de minute ori **Până la blocarea Mac-ului**. Intervalul implicit este de 15 minute de la prima deblocare a fiecărui card. Redeschiderea copiei nu prelungește intervalul. **Blochează acum** blochează toate copiile salvate. Setarea nu deblochează PIN-ul de semnare.

<GuideScreenshot src="/img/guide/macos/ro/identity.png" alt="Fotografia și datele documentului" caption="Fotografia și datele documentului" steps={[{"text": "Compară data expirării documentului cu data de pe card.", "x": 79, "y": 51}]} />

### PIN-uri de token USB salvate

Când este disponibilă stocarea protejată, salvarea PIN-ului unui token nativ este opțională și rămâne dezactivată până o alegi. Datele salvate aparțin tokenului, certificatului și rolului PIN exact: **PIN utilizator** și **PIN de semnare** rămân separate chiar dacă valorile coincid. Verifică rolul și certificatul înainte de aprobare. Un PIN separat de semnare permite un document per operație. Gestionează sau șterge PIN-urile tokenurilor din pagina **Tokenuri USB** a setărilor, inclusiv cu tokenul deconectat. Ștergerea unui PIN salvat nu schimbă PIN-ul tokenului.

Deschide **Setări → Carduri și tokenuri → Dispozitive conectate** pentru a salva PIN-ul din detaliile tokenului conectat sau salvează-l după o semnare reușită. Un PIN salvat manual este marcat neverificat până este acceptat de token într-o semnătură reușită. Reutilizarea necesită autentificarea pe dispozitiv.

### PIN-uri pentru clienți instalați

Când este disponibilă stocarea protejată, solicitările clienților desktop instalați oferă și ele alegerea de a salva PIN-ul. Acesta se stochează doar după o operație reușită cu semnătură verificată. Înregistrările rămân separate de PIN-urile și rolurile tokenurilor native. Reutilizarea nu omite aprobarea cererii sau accesul protejat. Integrarea SAC MPass candidată nu este încă disponibilă într-o versiune lansată și are propria înregistrare; fiecare autentificare necesită consimțământ nou și acces protejat.

### Schimbă PIN-ul eID

Pentru un eID eligibil aflat într-un cititor conectat la acest dispozitiv, deschide **Opțiuni card → Schimbă PIN-ul** pentru cardul selectat. Acțiunea este disponibilă și din setările sau detaliile sale. Schimbarea PIN-ului tokenurilor nu este disponibilă în eSemnBun.

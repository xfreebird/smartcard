---
title: Politica de confidențialitate
---
# Politica de confidențialitate

În vigoare: 1 noiembrie 2026. Dezvoltator: Nicolae Ghimbovschi, Republica Moldova. Contact: nicolae.ghimbovschi@gmail.com.

eSemnBun permite semnarea și verificarea documentelor cu certificatul de pe cartea de identitate electronică. Nu are conturi proprii, publicitate sau urmărire între aplicații.

## Date prelucrate pe dispozitiv

Aplicația citește certificatul (nume, număr, emitent, valabilitate) pentru afișare și semnare. Îl citește prin cititor sau prin NFC pe dispozitivele mobile compatibile și nu îl trimite dezvoltatorului. Semnarea prin NFC nu citește fotografia, amprentele sau datele de călătorie din pașaport. Documentele sunt prelucrate local pentru calcularea și verificarea semnăturilor. Copiile semnate sunt salvate lângă original, unde este permis, sau în spațiul aplicației; exportarea și distribuirea folosesc destinațiile alese de tine.

Pe iOS și macOS, după o semnare reușită, eSemnBun păstrează pe dispozitiv certificatul public de semnare, chiar dacă nu salvezi PIN-ul. Aplicația păstrează certificatul corespunzător și când citești fotografia și datele de pe card sau identifici cardul pentru semnarea prin NFC. În Setări → Carduri salvate poți vedea fără PIN numele din certificat. Când semnezi, aplicația nu citește fotografia sau câmpurile documentului și nu deschide o copie salvată.

Pe un iPhone compatibil, deschide Setări → Carduri salvate → Citește cardul și alege NFC sau un cititor compatibil. Scanează spatele cardului, alege o fotografie a acestuia sau introdu numărul documentului, data nașterii și data expirării documentului. Aplicația citește fotografia și datele de identitate de pe cip doar la cererea ta. Pentru această citire nu ai nevoie de PIN-ul de semnare. Dacă alegi NFC, aplicația încearcă apoi să citească certificatul public de pe același card. Poți vedea fotografia și datele chiar dacă aplicația nu obține un certificat corespunzător.

Poți alege să salvezi fotografia și datele fiecărui card în Portchei, doar pe acest iPhone. Aplicația nu salvează automat o copie și nu păstrează separat cele trei date de acces. Pentru a previzualiza un card salvat pe ecranul principal al aplicației, autentifică-te pe iPhone, de exemplu prin Face ID. Fotografia și datele salvate rămân ascunse până la autentificare. Un buton separat deschide detaliile. Nu ai nevoie de cardul fizic.

Pe iPhone și iPad, cardurile pentru care ai salvat fotografia și datele apar în „Carduri salvate” chiar și fără un certificat de semnătură. Pentru a păstra asocierile confirmate după actualizare, aplicația folosește amprenta certificatului, stocată în Portchei doar pe acest dispozitiv. Poate asocia certificatul cu o copie când recunoaște același document. Simpla potrivire a numelui nu este suficientă. Dacă numele provine din copia protejată, aplicația îl poate afișa cât timp copia este deblocată.

Pe ecranul cu detalii, poți copia câte o valoare în clipboardul local al iPhone-ului, de unde o pot citi și alte aplicații. Poți exporta fotografia la rezoluție completă ca fișier PNG în Fișiere sau în Poze. Aplicația cere permisiunea de a adăuga o fotografie doar dacă alegi Poze. Tu controlezi copia exportată.

Pe macOS poți folosi un cititor cu contact pentru a vedea fotografia și datele din cartea de identitate. Această opțiune este separată de semnare și nu folosește PIN-ul de semnare. Poți introduce manual numărul documentului, data nașterii și data expirării documentului. Alternativ, poți arăta spatele cardului unei camere conectate la Mac sau să alegi o fotografie a acestuia. Tehnologia Vision de la Apple citește din imagine aceste date și codul personal (IDNP) direct pe Mac. Aplicația compară IDNP-ul cu cel din certificatul de pe card.

Fotografia de pe cip apare pe cardul afișat în aplicație. Apasă pe „Vezi detaliile” pentru a vedea date precum numele, cetățenia, IDNP-ul, locul nașterii și domiciliul, dacă sunt disponibile. Aplicația prelucrează local imaginea și datele, fără a le încărca pe servere sau a le transmite prin conexiunea cu browserul. Nu salvează fotografia cu spatele cardului.

De pe Mac poți cere unui iPhone asociat fotografia și datele salvate pentru cardul selectat. La fiecare cerere, verifică numele Mac-ului în eSemnBun pe iPhone, aprobă transferul și autentifică-te pe iPhone. Abia atunci iPhone-ul trimite copia aleasă direct către acel Mac prin conexiunea Bluetooth autentificată și criptată. Titularul documentului trebuie să fie cel din certificatul de semnare. Asocierea dispozitivelor și semnarea nu declanșează transferul.

Mac-ul primește fotografia integrală și câmpurile documentului, printre care numele, IDNP-ul, numărul documentului, data nașterii, data expirării și adresa, dacă este disponibilă. iPhone-ul nu trimite PIN-ul de semnare sau imaginea scanată a spatelui cardului. Dezvoltatorul nu primește niciuna dintre aceste date.

După citirea cipului sau după transfer, poți alege „Salvează fotografia și datele” pentru a păstra o copie în Portchei pe acest Mac. Aplicația nu salvează copia automat. În Setări → Carduri salvate, alege „Previzualizare” pentru a deschide copia fără card, chiar dacă aplicația nu mai are certificatul acestuia. Dacă ai introdus același card în cititor, poți alege și „Deblochează datele”. Aplicația îți poate cere să deblochezi copia de pe Mac și când telefonul conectat transmite același certificat de semnare. Când ți se cere, autentifică-te cu Touch ID sau cu parola Mac-ului. Aplicația deschide copia locală fără să citească cipul sau să ceară un transfer.

În mod implicit, poți redeschide fotografia și datele salvate ale aceluiași card timp de 15 minute de la deblocare. În Setări → Carduri salvate → Păstrează datele deblocate, alege „Cere de fiecare dată”, 1, 5, 15, 30 sau 60 de minute ori „Până la blocarea Mac-ului”. Autorizezi fiecare card separat. Redeschiderea copiei nu prelungește intervalul. Setarea nu afectează PIN-ul de semnare, transferurile sau autentificarea pe iPhone.

Pe macOS, cu „Exportă fotografia…” poți exporta fotografia de pe cip ca fișier PNG. Fișierul rămâne în locul ales până când îl ștergi separat. Poți copia fiecare valoare în clipboardul macOS, de unde o pot citi și alte aplicații. Ștergerea previzualizării nu șterge fișierele exportate și nu golește clipboardul.

Dacă alegi „Citește de pe cip” cu același card în cititor, aplicația poate folosi numărul documentului, data nașterii și data expirării din copia deblocată. Salvează aceste valori doar ca parte a copiei. Simpla introducere a cardului în cititor nu declanșează citirea fotografiei sau a datelor documentului.

Dacă ai salvat în trecut doar cele trei valori, le poți debloca în continuare pentru a citi același card. Când deblochezi sau salvezi o copie, aplicația șterge înregistrarea separată dacă poate confirma cele trei valori și certificatul aceluiași card.

Când semnezi, aplicația trimite PIN-ul doar cardului, prin canalul criptat. Dacă alegi memorarea, este păstrat în mecanismul securizat al platformei (Keychain, Android Keystore, stocarea de acreditări Windows sau GNOME Keyring), legat de card. Protecția și confirmările diferă între platforme. Dacă memorezi PIN-ul, aplicația păstrează local și detaliile certificatului, ca să recunoască ulterior cardul. Același PIN memorat poate fi folosit prin NFC sau cu cititorul pe dispozitivele compatibile. Îl poți șterge din Setări. Sistemul de operare efectuează verificările prin Face ID, Touch ID și Windows Hello. Aplicația nu primește datele biometrice folosite pentru aceste verificări.

Pe macOS poți salva PIN-ul înainte de semnare. În ecranul Card, alege „Salvează PIN-ul” și introdu-l de două ori. Aplicația verifică dacă cele două valori coincid. Cardul verifică PIN-ul doar când îl folosești pentru a semna.

Lista de activitate (nume de fișiere, date, rezultate) și setările rămân local. Browserul integrat păstrează cookie-uri, cache și date de site prin WebView. Poți șterge separat datele browserului și istoricul. Ștergerea cookie-urilor poate încheia sesiunile, dar nu șterge documentele sau PIN-urile salvate.

Dacă alegi să semnezi pe un computer folosind telefonul, dispozitivele schimbă între ele numele lor, certificatul cardului selectat, numele fișierelor, site-ul solicitant (dacă este cazul), un hash criptografic al datelor de semnat și semnătura rezultată. Dispozitivele criptează schimbul prin Bluetooth cu cheile create la asociere. Telefonul nu primește fișierele pe care le semnezi. Introduci PIN-ul pe telefon, iar acesta ajunge doar la card. Fiecare dispozitiv păstrează local numele și cheia publică a celuilalt până când îl uiți din Setări. Mac-ul păstrează și ultimul certificat transmis de telefon pentru a-l afișa în timpul reconectării. Acest certificat memorat nu este suficient pentru a deschide o copie salvată. Dezvoltatorul nu primește niciuna dintre aceste date.

Aplicația folosește Bluetooth (pe Android, permisiunea „Dispozitive din apropiere”) pentru a conecta un telefon la un computer pentru semnare. Cu acordul tău, un iPhone asociat poate trimite pe Mac fotografia și datele salvate de pe card. Doar computerele asociate se pot conecta la telefon și doar cât timp eSemnBun este deschis pe ecran. Computerul caută telefonul doar în timpul asocierii sau când alegi opțiunea Telefon. Aplicația nu folosește Bluetooth pentru localizare sau pentru a găsi alte dispozitive.

Accesul la cameră este opțional. Pe macOS, când alegi „Folosește camera”, aplicația caută automat în cadrele video cele trei rânduri de pe spatele cardului. Oprește camera când IDNP-ul citit corespunde celui din certificatul cardului selectat. Fără acces la cameră, poți alege o fotografie sau poți introduce datele manual. Pe iPhone, eSemnBun cere acces la cameră doar dacă alegi să scanezi spatele cardului. Poți introduce datele și manual. Pe Android, camera scanează codul de conectare al unui computer doar la cererea ta. Aplicația prelucrează imaginile de la cameră pe dispozitiv, în memorie, fără a le salva sau a le încărca pe servere. Pe iPhone și iPad, aplicația Cameră a sistemului scanează codul de conectare. Pentru această operație, eSemnBun nu cere acces la cameră. Aplicația nu cere acces la microfon.

## Conexiuni de rețea

Marcarea temporală trimite un hash criptografic al semnăturii către serviciul public de timp (tsp.pki.gov.md). Verificările OCSP/CRL folosesc identificatori de certificate și liste publice de revocare. Aceste solicitări nu trimit conținutul documentului. Operatorii de rețea pot vedea datele conexiunii, precum adresa IP.

Site-urile deschise în browser au propriile politici. Dacă încarci un document pe un site, site-ul îl primește. Semnarea din browser returnează rezultatul autorizat site-ului solicitant. Nu există garanția acceptării documentului pentru orice scop administrativ sau juridic.

Versiunea curentă nu include raportare Sentry, publicitate sau analiză de utilizare către dezvoltator. Rapoartele trimise de tine prin e-mail sau GitHub conțin datele pe care alegi să le comunici; serviciile respective au propriile politici. Rapoarte autorizate din versiuni anterioare pot rămâne la fostul furnizor de diagnosticare; contactează dezvoltatorul pentru acces sau ștergere.

## Păstrare și control

Pe iOS și macOS, la actualizare, PIN-urile și copiile protejate rămân la locul lor. Aplicația adaugă un certificat mai vechi în Carduri salvate doar dacă găsește PIN-ul sau alte date salvate pentru acel card. Dacă verificarea eșuează, înregistrarea inițială rămâne pe dispozitiv.

Pe iPhone, când treci aplicația în fundal sau blochezi telefonul, aplicația închide documentul deblocat. Dacă pe ecranul principal era afișat cardul în modul NFC, imaginea cardului cu fotografia ta poate rămâne vizibilă în comutatorul de aplicații. Poți șterge fiecare copie salvată din aplicație. Șterge separat fotografiile exportate în Fișiere sau în Poze.

Când scoți cardul sau deconectezi telefonul, aplicația șterge previzualizarea respectivă din memoria Mac-ului. Aplicația poate păstra autorizarea macOS pe durata rămasă din intervalul ales, în aceeași sesiune pe Mac. Dacă reintroduci cardul sau reconectezi un telefon asociat care transmite exact același certificat de semnare, aplicația poate redeschide copia din Portchei fără o nouă autentificare.

La expirarea intervalului, previzualizarea copiei salvate se închide. „Închide previzualizarea” și „Uită cardul” anulează autorizarea pentru acel card. Autorizarea de a vedea copiile tuturor cardurilor încetează când alegi „Blochează acum”, modifici intervalul, blochezi Mac-ul, schimbi utilizatorul, închizi aplicația sau când Mac-ul intră în repaus. Ștergerea unei copii de pe un dispozitiv nu afectează copia de pe celălalt.

- „Șterge copia salvată” elimină fotografia și datele documentului. Pe Mac șterge și orice înregistrare anterioară a celor trei valori folosite pentru citirea cipului acelui card.
- Dacă ai salvat doar aceste trei valori pe Mac, alege „Șterge datele salvate” în „Carduri salvate” pentru a le elimina.
- Pe iOS și macOS, „Șterge PIN-ul salvat” păstrează cardul în Carduri salvate și lasă celelalte date intacte.
- „Uită cardul” elimină de pe acest dispozitiv cardul ales și toate datele sale salvate, inclusiv PIN-ul, copiile asociate și eventualele date de acces păstrate anterior pe Mac. Documentele semnate și fișierele exportate rămân acolo unde le-ai salvat.

Aceste acțiuni nu modifică datele de pe card, fișierele foto selectate, fișierele PNG exportate sau conținutul clipboardului.

Șterge PIN-urile salvate, activitatea și datele browserului folosind controalele aplicației. Telefoanele și computerele conectate se uită din Setări; când îl uiți pe ultimul, se șterge și cheia de conectare a dispozitivului. Dezinstalarea și copiile de rezervă diferă între sisteme; nu presupune că dezinstalarea șterge acreditările sau documentele externe. Fișierele rămân unde le-ai salvat sau distribuit.

Aplicația se adresează adulților care dețin o carte de identitate electronică. Pentru întrebări sau solicitări privind datele, contactează dezvoltatorul; pentru serviciile publice sau site-uri, contactează operatorul lor. Drepturile aplicabile depind de locul și circumstanțele tale. Politica va fi actualizată dacă se modifică prelucrarea datelor.

## Acest site

Site-ul static este găzduit de GitHub Pages. GitHub prelucrează informații de conexiune conform propriei [politici de confidențialitate](https://docs.github.com/en/site-policy/privacy-policies/github-privacy-statement). Nu adăugăm cookie-uri de analiză sau publicitate. Fișierele de instalare din pagina de descărcări sunt fișierele versiunii de pe GitHub: browserul le descarcă de la GitHub, nu de pe acest site. Depozitele de pachete APT și RPM semnate sunt servite de acest site. Magazinele și legăturile externe au propriile politici.

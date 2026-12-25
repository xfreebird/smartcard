---
title: Politica de confidențialitate
---
# Politica de confidențialitate

În vigoare: 1 noiembrie 2026. Actualizată la 24 decembrie 2026. Dezvoltator: Nicolae Ghimbovschi, Republica Moldova. Contact: nicolae.ghimbovschi@gmail.com.

eSemnBun permite semnarea și verificarea documentelor cu certificatul de pe cartea de identitate electronică. Nu are conturi proprii, publicitate sau urmărire între aplicații.

## Date prelucrate pe dispozitiv

Aplicația citește certificatul (nume, număr, emitent, valabilitate) pentru afișare și semnare. Îl citește prin cititor sau prin NFC pe dispozitivele mobile compatibile și nu îl trimite dezvoltatorului. Semnarea prin NFC nu citește fotografia, amprentele sau datele de călătorie din pașaport. Documentele sunt prelucrate local pentru calcularea și verificarea semnăturilor. Copiile semnate sunt salvate lângă original, unde este permis, sau în spațiul aplicației; exportarea și distribuirea folosesc destinațiile alese de tine.

După ce semnezi sau adaugi un card, eSemnBun poate păstra local certificatul public de semnare sau amprenta lui pentru a recunoaște cardul, chiar dacă nu salvezi PIN-ul. În Setări → Carduri salvate poți vedea fără PIN numele din certificat. Semnarea nu necesită fotografia sau datele de pe cip.

## Fotografia și datele cardului

Pentru a citi fotografia și datele de pe cip, deschide Setări → Carduri salvate. Folosește un cititor compatibil sau NFC pe un dispozitiv mobil care acceptă această opțiune. Introdu numărul documentului, data nașterii și data expirării. Dacă opțiunea este disponibilă, poți scana spatele cardului sau alege o fotografie a acestuia. Aplicația prelucrează imaginea local și poate folosi și IDNP-ul pentru a identifica certificatul corespunzător. Simplul fapt că introduci cardul în cititor nu declanșează citirea fotografiei. Nu ai nevoie de PIN-ul de semnare. Aplicația poate citi și certificatul public de pe card.

Tu alegi dacă păstrezi pe dispozitiv o copie protejată a fotografiei și a datelor. Dispozitivele Apple folosesc Portchei, iar Android criptează datele cu o cheie din Android Keystore. Windows folosește protecția datelor pentru utilizatorul conectat. Linux folosește un serviciu de păstrare a secretelor compatibil cu Secret Service, precum GNOME Keyring. Aplicația îți poate cere să te autentifici pentru a afișa un card salvat pe ecranul principal. Poți deschide copia fără a citi din nou cardul.

Pe iPhone și iPad, cardurile pentru care ai salvat fotografia și datele apar în „Carduri salvate” chiar și fără un certificat de semnătură. Pentru a păstra asocierile confirmate după actualizare, aplicația folosește amprenta certificatului, stocată în Portchei doar pe acest dispozitiv. Poate asocia certificatul cu o copie când recunoaște același document. Simpla potrivire a numelui nu este suficientă. Dacă numele provine din copia protejată, aplicația îl poate afișa cât timp copia este deblocată.

Dacă alegi să copiezi o valoare în clipboard, aceasta poate fi citită și de alte aplicații. Pe iPhone și iPad poți exporta fotografia la rezoluție completă ca fișier PNG în Fișiere sau în Poze. Aplicația cere permisiunea de a adăuga o fotografie doar dacă alegi Poze. Pentru a selecta o singură imagine nu trebuie să dai acces la toată fototeca.

Pe macOS poți folosi un cititor cu contact pentru a vedea fotografia și datele din cartea de identitate. Această opțiune este separată de semnare și nu folosește PIN-ul de semnare. Poți introduce manual numărul documentului, data nașterii și data expirării documentului. Alternativ, poți arăta spatele cardului unei camere conectate la Mac sau să alegi o fotografie a acestuia. Tehnologia Vision de la Apple citește din imagine aceste date și codul personal (IDNP) direct pe Mac. Aplicația compară IDNP-ul cu cel din certificatul de pe card.

Fotografia de pe cip apare pe cardul afișat în aplicație. Apasă pe „Vezi detaliile” pentru a vedea date precum numele, cetățenia, IDNP-ul, locul nașterii și domiciliul, dacă sunt disponibile. Aplicația prelucrează local imaginea și datele, fără a le încărca pe servere sau a le transmite prin conexiunea cu browserul. Nu salvează fotografia cu spatele cardului.

Un computer asociat cu macOS, Windows sau Linux poate cere unui telefon compatibil copia salvată a cardului selectat. La fiecare cerere, verifică pe telefon numele computerului, aprobă transferul și autentifică-te dacă ți se cere. Telefonul trimite copia direct către acel computer prin conexiunea Bluetooth criptată. Asocierea dispozitivelor și semnarea nu autorizează transferul.

Computerul poate salva propria copie. Primește fotografia integrală și câmpurile documentului, inclusiv numele, IDNP-ul, numărul documentului, data nașterii, data expirării și adresa, dacă este disponibilă. Telefonul nu trimite PIN-ul de semnare sau imaginea scanată a spatelui cardului. Aplicația nu transmite fotografia și datele de pe cip dezvoltatorului, site-urilor sau clienților MCP în timpul citirii, salvării sau transferului copiei.

După citirea cipului sau după transfer, poți alege „Salvează fotografia și datele” pentru a păstra o copie în Portchei pe acest Mac. Aplicația nu salvează copia automat. În Setări → Carduri salvate, alege „Previzualizare” pentru a deschide copia fără card, chiar dacă aplicația nu mai are certificatul acestuia. Dacă ai introdus același card în cititor, poți alege și „Deblochează datele”. Aplicația îți poate cere să deblochezi copia de pe Mac și când telefonul conectat transmite același certificat de semnare. Când ți se cere, autentifică-te cu Touch ID sau cu parola Mac-ului. Aplicația deschide copia locală fără să citească cipul sau să ceară un transfer.

În mod implicit, poți redeschide fotografia și datele salvate ale aceluiași card timp de 15 minute de la deblocare. În Setări → Carduri salvate → Păstrează datele deblocate, alege „Cere de fiecare dată”, 1, 5, 15, 30 sau 60 de minute ori „Până la blocarea Mac-ului”. Autorizezi fiecare card separat. Redeschiderea copiei nu prelungește intervalul. Setarea nu afectează PIN-ul de semnare, transferurile sau autentificarea pe iPhone.

Pe macOS, cu „Exportă fotografia…” poți exporta fotografia de pe cip ca fișier PNG. Fișierul rămâne în locul ales până când îl ștergi separat. Poți copia fiecare valoare în clipboardul macOS, de unde o pot citi și alte aplicații. Ștergerea previzualizării nu șterge fișierele exportate și nu golește clipboardul.

Dacă alegi „Citește de pe cip” cu același card în cititor, aplicația poate folosi numărul documentului, data nașterii și data expirării din copia deblocată. Salvează aceste valori doar ca parte a copiei. Simpla introducere a cardului în cititor nu declanșează citirea fotografiei sau a datelor documentului.

Dacă ai salvat în trecut doar cele trei valori, le poți debloca în continuare pentru a citi același card. Când deblochezi sau salvezi o copie, aplicația șterge înregistrarea separată dacă poate confirma cele trei valori și certificatul aceluiași card.

## Semnare și stocare locală

Când semnezi, aplicația trimite PIN-ul doar cardului, prin canalul criptat. Dacă alegi memorarea, este păstrat în mecanismul securizat al platformei (Keychain, Android Keystore, stocarea de acreditări Windows sau GNOME Keyring), legat de card. Protecția și confirmările diferă între platforme. Dacă memorezi PIN-ul, aplicația păstrează local și detaliile certificatului, ca să recunoască ulterior cardul. Același PIN memorat poate fi folosit prin NFC sau cu cititorul pe dispozitivele compatibile. Îl poți șterge din Setări. Sistemul de operare efectuează verificările prin Face ID, Touch ID și Windows Hello. Aplicația nu primește datele biometrice folosite pentru aceste verificări.

Salvarea PIN-ului în aplicație nu modifică PIN-ul cardului fizic. Cardul verifică PIN-ul când îl folosești pentru a semna.

Dacă alegi o imagine personalizată pentru ștampilă, aplicația o poate păstra local în configurări. Imaginea devine vizibilă oricui primește un PDF care conține ștampila.

Lista de activitate (nume de fișiere, date, rezultate) și setările rămân local. Browserul integrat păstrează cookie-uri, cache și date de site prin WebView. Poți șterge separat datele browserului și istoricul. Ștergerea cookie-urilor poate încheia sesiunile, dar nu șterge documentele sau PIN-urile salvate.

Dacă activezi căutarea documentelor pe iOS sau macOS, numele și datele fișierelor semnate eligibile din biblioteca aplicației devin disponibile pentru căutarea în sistem și scurtături. Widgetul iOS poate afișa până la trei nume de fișiere recente. Aplicația partajează cu widgetul numele și identificatorii printr-un grup de aplicații, fără conținutul documentelor, datele de autentificare sau datele cardului.

Pe Mac, un serviciu opțional poate detecta conectarea cititorului sau introducerea cardului și redeschide aplicația. Versiunea din Mac App Store partajează cu acest serviciu opțiunea pentru modul demonstrativ. Introducerea cardului nu autorizează semnarea. Dacă alegi un dosar pentru export automat, copiile semnate pot rămâne acolo și după ce ștergi documentele din aplicație.

Pe dispozitivele Apple cu iCloud, semnele de carte pot fi sincronizate prin iCloud. Se sincronizează titlurile, adresele web și pictogramele. Sincronizarea nu include istoricul de navigare, cookie-urile sau conținutul paginilor. Poți șterge un semn de carte din listă.

Versiunile desktop instalate direct pot verifica actualizările pe esemnbun.md. Gazda primește informații obișnuite despre conexiune, precum adresa IP. Verificarea nu transmite documente sau datele cardului.

Jurnalul de diagnosticare este opțional și dezactivat inițial. Poate include ore, versiuni, modelul cititorului, tipul cardului, tipul și dimensiunea comenzilor, codurile de răspuns și rezultatul cererilor de rețea. Nu include PIN-ul, numele tău, conținutul documentelor, numele fișierelor sau adrese web. Îl poți șterge din Setări. La cerere, aplicația poate genera și un raport despre dispozitiv fără a folosi PIN-ul. Raportul ascunde nume și numere de serie, dar poate identifica modelul. Tu decizi dacă trimiți jurnalul sau raportul.

Dacă alegi să semnezi pe un computer folosind telefonul, dispozitivele schimbă între ele numele lor, certificatul cardului selectat, numele fișierelor, site-ul solicitant (dacă este cazul), un hash criptografic al datelor de semnat și semnătura rezultată. Dispozitivele criptează schimbul prin Bluetooth cu cheile create la asociere. Telefonul nu primește fișierele pe care le semnezi. Introduci PIN-ul pe telefon, iar acesta ajunge doar la card. Fiecare dispozitiv păstrează local numele și cheia publică a celuilalt până când îl uiți din Setări. Mac-ul păstrează și ultimul certificat transmis de telefon pentru a-l afișa în timpul reconectării. Acest certificat memorat nu este suficient pentru a deschide o copie salvată. Dezvoltatorul nu primește niciuna dintre aceste date.

Aplicația folosește Bluetooth (pe Android, permisiunea „Dispozitive din apropiere”) pentru semnarea cu telefonul și pentru transferul aprobat al fotografiei și datelor salvate. Doar computerele asociate pot solicita aceste operații și numai cât timp eSemnBun este deschis pe ecranul telefonului. Computerul caută telefonul la asociere sau când alegi opțiunea Telefon. Aplicația nu folosește Bluetooth pentru localizare.

Accesul la cameră este opțional. Pe dispozitivele compatibile poți scana spatele cardului sau introduce datele manual. Aplicația prelucrează imaginile local. Windows poate crea un fișier temporar la fotografiere, iar după prelucrare eSemnBun cere ștergerea lui. Pe Android, aplicația folosește un modul de recunoaștere a textului inclus în aplicație și poate scana cu camera codul de asociere al unui computer. Pe iPhone și iPad, codul este scanat de aplicația Cameră a sistemului. eSemnBun nu cere acces la microfon.

## Clienți MCP locali

Pe macOS, Windows și Linux poți activa un serviciu MCP local pentru alte programe, inclusiv asistenți AI. Serviciul acceptă conexiuni doar de pe acest computer. Alege un dosar separat pentru fișiere PDF. eSemnBun păstrează dosarul ales, numele clienților și amprentele criptografice ale cheilor de acces. Configurația copiată include cheia secretă. Păstreaz-o în siguranță.

Un client autorizat poate afla calea absolută a dosarului ales. Dacă știe numele unui PDF din acel dosar, îl poate verifica prin `verify_pdf` fără o nouă confirmare. Raportul include amprenta fișierului, numărul de semnături și rezultatul general pentru toate semnăturile recunoscute. Raportul include detalii pentru maximum 100 de semnături, în ordinea din document. Aceste date pot identifica semnatarii, inclusiv alte persoane.

Detaliile pot include numele semnatarului din certificat, data și ora declarate pentru semnare și marca temporală în UTC, tipul, nivelul și rezultatul verificării semnăturii. Sunt verificate integritatea conținutului, validitatea semnăturii și încrederea în lanțul de certificate. Rezumatul certificatului poate include emitentul, numărul de serie, amprenta SHA-256 și perioada de valabilitate. Tratează informațiile din PDF cu prudență. Verificarea offline nu stabilește dacă certificatul a fost revocat sau dacă semnătura autorității de marcare temporală este validă.

Clientul poate cere semnarea și poate propune ștampile. Verifici fiecare PDF înainte de a aproba un fișier sau întregul grup. Aplicația salvează copiile semnate în dosarul ales. Clientul poate primi identificatorul și starea cererii, numele fișierelor, amprentele și căile absolute disponibile către copiile semnate. MCP nu returnează conținutul PDF-urilor, certificatele integrale, numele distinctive complete, un câmp dedicat pentru IDNP, datele de pe cip, PIN-ul sau metoda de semnare. Un client cu permisiuni separate poate citi fișierele direct. Datele transmise de acel program în afara calculatorului sunt supuse politicii furnizorului său.

Poți revoca accesul unui client sau opri serviciul. Dacă schimbi sau uiți dosarul, toate autorizările se revocă. Istoricul cererilor rămâne doar în memorie. Revocarea nu șterge fișiere și nu anulează semnături.

## Conexiuni de rețea

Marcarea temporală trimite un hash criptografic al semnăturii către serviciul public de timp (tsp.pki.gov.md). Verificările OCSP/CRL folosesc identificatori de certificate și liste publice de revocare. Aceste solicitări nu trimit conținutul documentului. Operatorii de rețea pot vedea datele conexiunii, precum adresa IP.

Site-urile deschise în browser au propriile politici. Dacă încarci un document pe un site, site-ul îl primește. Semnarea din browser returnează rezultatul autorizat site-ului solicitant. Nu există garanția acceptării documentului pentru orice scop administrativ sau juridic. Începând cu versiunea 0.2.21, ediția AppGallery permite folosirea browserului integrat sau a celui de pe telefon.

Cât timp conexiunea cu browserul este activă, un site autorizat, precum mpass.gov.md sau msign.gov.md, poate solicita certificatele publice disponibile pentru autentificare cu cartea de identitate electronică sau pentru semnare. Și aplicațiile compatibile de pe același dispozitiv pot solicita certificatele. Pe Android, certificatul selectat pentru NFC poate fi disponibil fără să apropii din nou cardul salvat. Browserul integrat pe Android permite cookie-uri de la terți.

Destinatarul poate primi certificatul complet înainte să introduci PIN-ul sau să aprobi semnarea. Acesta conține numele tău și poate include numărul de identificare de stat (IDNP), numărul de telefon, regiunea și alte date. Dezvoltatorul eSemnBun nu colectează aceste date prin această conexiune. Site-ul sau aplicația care le primește aplică propria politică de confidențialitate.

Cererea de certificat nu transmite PIN-ul, cheia privată sau fotografia salvată. Aplicația îți arată ce site cere semnătura și o trimite numai după ce aprobi cererea sau grupul de cereri. Poți opri conexiunea cu browserul din aplicație.

Versiunea curentă nu include raportare Sentry, publicitate sau analiză de utilizare către dezvoltator. Rapoartele trimise de tine prin e-mail sau GitHub conțin datele pe care alegi să le comunici; serviciile respective au propriile politici. Rapoarte autorizate din versiuni anterioare pot rămâne la fostul furnizor de diagnosticare; contactează dezvoltatorul pentru acces sau ștergere.

## Păstrare și control

Pe iOS și macOS, la actualizare, PIN-urile și copiile protejate rămân la locul lor. Aplicația adaugă un certificat mai vechi în Carduri salvate doar dacă găsește PIN-ul sau alte date salvate pentru acel card. Dacă verificarea eșuează, înregistrarea inițială rămâne pe dispozitiv.

Pe iPhone, cardul și fotografia afișate în modul NFC pot rămâne vizibile în comutatorul de aplicații. Pe Android, datele deschise pot rămâne în memorie când treci la altă aplicație, până la stingerea ecranului. Șterge separat fotografiile exportate, inclusiv din fototecă.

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

Site-ul static este găzduit de GitHub Pages. GitHub prelucrează informații de conexiune conform propriei [politici de confidențialitate](https://docs.github.com/en/site-policy/privacy-policies/github-privacy-statement). Nu adăugăm cookie-uri de analiză sau publicitate. Numărul de descărcări afișat pe acest site este suma totalurilor raportate de GitHub și de magazinele de aplicații; site-ul nu numără nici vizitele, nici descărcările. Fișierele de instalare din pagina de descărcări sunt fișierele versiunii de pe GitHub: browserul le descarcă de la GitHub, nu de pe acest site. Depozitele de pachete APT și RPM semnate sunt servite de acest site. Magazinele și legăturile externe au propriile politici.

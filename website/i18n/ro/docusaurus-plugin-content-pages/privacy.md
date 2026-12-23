---
title: Politica de confidențialitate
---
# Politica de confidențialitate

În vigoare: 1 noiembrie 2026. Dezvoltator: Nicolae Ghimbovschi, Republica Moldova. Contact: nicolae.ghimbovschi@gmail.com.

eSemnBun permite semnarea și verificarea documentelor cu certificatul de pe cartea de identitate electronică. Nu are conturi proprii, publicitate sau urmărire între aplicații.

## Date prelucrate pe dispozitiv

Aplicația citește certificatul (nume, număr, emitent, valabilitate) pentru afișare și semnare. Îl citește prin cititor sau prin NFC pe dispozitivele mobile compatibile și nu îl trimite dezvoltatorului. Semnarea prin NFC nu citește fotografia, amprentele sau datele de călătorie din pașaport. Documentele sunt prelucrate local pentru calcularea și verificarea semnăturilor. Copiile semnate sunt salvate lângă original, unde este permis, sau în spațiul aplicației; exportarea și distribuirea folosesc destinațiile alese de tine.

Pe un iPhone compatibil, deschide „Fotografia și datele de pe card” și alege NFC sau un cititor compatibil. Scanează spatele cardului, alege o fotografie a acestuia sau introdu numărul documentului, data nașterii și data expirării documentului. Aplicația citește fotografia și datele de identitate de pe cip doar la cererea ta. Pentru această citire nu ai nevoie de PIN-ul de semnare. Când semnezi, aplicația nu citește aceste date și nu folosește copia salvată.

Poți alege să salvezi fotografia și datele fiecărui card în Portchei, doar pe acest iPhone. Aplicația nu salvează automat o copie și nu păstrează separat cele trei date de acces. Pentru a previzualiza un card salvat pe ecranul principal al aplicației, autentifică-te pe iPhone, de exemplu prin Face ID. Fotografia și datele salvate rămân ascunse până la autentificare. Un buton separat deschide detaliile. Nu ai nevoie de cardul fizic.

Pe ecranul cu detalii, poți copia câte o valoare în clipboardul local al iPhone-ului, de unde o pot citi și alte aplicații. Poți exporta fotografia la rezoluție completă ca fișier PNG în locul ales de tine în aplicația Fișiere. eSemnBun nu mai are control asupra fișierului exportat.

Pe macOS poți folosi un cititor cu contact pentru a vedea fotografia și datele din cartea de identitate. Această opțiune este separată de semnare și nu folosește PIN-ul de semnare. Poți introduce manual numărul documentului, data nașterii și data expirării documentului. Alternativ, poți arăta spatele cardului unei camere conectate la Mac sau să alegi o fotografie a acestuia. Tehnologia Vision de la Apple citește din imagine aceste date și codul personal (IDNP) direct pe Mac. Aplicația compară IDNP-ul cu cel din certificatul de pe card.

Fotografia de pe cip apare pe cardul afișat în aplicație. Apasă pe „Vezi detaliile” pentru a vedea date precum numele, cetățenia, IDNP-ul, locul nașterii și domiciliul, dacă sunt disponibile. Aplicația prelucrează local imaginea și datele, fără a le încărca pe servere sau a le transmite prin conexiunea cu browserul. Nu salvează fotografia cu spatele cardului.

Pe macOS, după ce aplicația citește cu succes cipul la cererea ta, poți alege „Salvează fotografia și datele”. Aplicația păstrează fotografia integrală și toate câmpurile afișate ale documentului într-o înregistrare separată pentru acest card, în Portchei (Keychain) pe acest Mac. Copia nu se salvează automat. Pentru a o vedea, introdu același card într-un cititor, alege „Deblochează datele” și autentifică-te cu Touch ID sau cu parola Mac-ului. Aplicația afișează copia fără a citi din nou fotografia și datele documentului de pe cip.

Pe macOS, cu „Exportă fotografia…” poți exporta fotografia de pe cip ca fișier PNG. Fișierul rămâne în locul ales până când îl ștergi separat. Poți copia fiecare valoare în clipboardul macOS, de unde o pot citi și alte aplicații. Ștergerea previzualizării nu șterge fișierele exportate și nu golește clipboardul.

Dacă alegi să salvezi datele de acces, aplicația păstrează trei valori în Portchei pe acest Mac, după o citire reușită. Numărul documentului, data nașterii și data expirării documentului sunt asociate certificatului de pe card. Le folosește doar când ceri o nouă citire și macOS te autentifică drept proprietarul dispozitivului. Simpla introducere a cardului în cititor nu declanșează citirea fotografiei sau a datelor documentului.

Când semnezi, aplicația trimite PIN-ul doar cardului, prin canalul criptat. Dacă alegi memorarea, este păstrat în mecanismul securizat al platformei (Keychain, Android Keystore, stocarea de acreditări Windows sau GNOME Keyring), legat de card. Protecția și confirmările diferă între platforme. Dacă memorezi PIN-ul, aplicația păstrează local și detaliile certificatului, ca să recunoască ulterior cardul. Același PIN memorat poate fi folosit prin NFC sau cu cititorul pe dispozitivele compatibile. Îl poți șterge din Setări, la PIN-uri salvate. Sistemul de operare efectuează verificările prin Face ID, Touch ID și Windows Hello. Aplicația nu primește datele biometrice folosite pentru aceste verificări.

Pe macOS poți salva PIN-ul înainte de semnare. În ecranul Card, alege „Salvează PIN-ul” și introdu-l de două ori. Aplicația verifică dacă cele două valori coincid. Cardul verifică PIN-ul doar când îl folosești pentru a semna.

Lista de activitate (nume de fișiere, date, rezultate) și setările rămân local. Browserul integrat păstrează cookie-uri, cache și date de site prin WebView. Poți șterge separat datele browserului și istoricul. Ștergerea cookie-urilor poate încheia sesiunile, dar nu șterge documentele sau PIN-urile salvate.

Semnarea pe un computer cu cardul de la telefon este opțională. Dacă conectezi un telefon la un computer, cele două dispozitive schimbă prin Bluetooth, criptat cu chei create la conectare: numele dispozitivelor, certificatul cardului ales pe telefon, numele documentelor și site-ul (dacă cererea vine de la unul), un hash criptografic a ceea ce se semnează și semnătura rezultată. Conținutul documentelor și PIN-ul nu sunt trimise: PIN-ul se tastează pe telefon și ajunge doar la card. Fiecare dispozitiv păstrează local numele și cheia publică a celuilalt până când îl uiți din Setări. Nimic din toate acestea nu ajunge la dezvoltator.

Bluetooth (pe Android, permisiunea „Dispozitive din apropiere”) este folosit doar pentru această funcție. Telefonul poate fi contactat doar de computerele conectate de tine și doar cât eSemnBun este deschis pe ecran; computerul caută telefonul doar cât este ales Telefon pentru semnare sau cât conectezi un telefon. Bluetooth nu este folosit pentru localizare sau pentru a descoperi alte dispozitive.

Accesul la cameră este opțional. Pe macOS, când alegi „Folosește camera”, aplicația caută automat în cadrele video cele trei rânduri de pe spatele cardului. Oprește camera când IDNP-ul citit corespunde celui din certificatul cardului selectat. Fără acces la cameră, poți alege o fotografie sau poți introduce datele manual. Pe iPhone, eSemnBun cere acces la cameră doar dacă alegi să scanezi spatele cardului. Poți introduce datele și manual. Pe Android, camera scanează codul de conectare al unui computer doar la cererea ta. Aplicația prelucrează imaginile de la cameră pe dispozitiv, în memorie, fără a le salva sau a le încărca pe servere. Pe iPhone și iPad, aplicația Cameră a sistemului scanează codul de conectare. Pentru această operație, eSemnBun nu cere acces la cameră. Aplicația nu cere acces la microfon.

## Conexiuni de rețea

Marcarea temporală trimite un hash criptografic al semnăturii către serviciul public de timp (tsp.pki.gov.md). Verificările OCSP/CRL folosesc identificatori de certificate și liste publice de revocare. Aceste solicitări nu trimit conținutul documentului. Operatorii de rețea pot vedea datele conexiunii, precum adresa IP.

Site-urile deschise în browser au propriile politici. Dacă încarci un document pe un site, site-ul îl primește. Semnarea din browser returnează rezultatul autorizat site-ului solicitant. Nu există garanția acceptării documentului pentru orice scop administrativ sau juridic.

Versiunea curentă nu include raportare Sentry, publicitate sau analiză de utilizare către dezvoltator. Rapoartele trimise de tine prin e-mail sau GitHub conțin datele pe care alegi să le comunici; serviciile respective au propriile politici. Rapoarte autorizate din versiuni anterioare pot rămâne la fostul furnizor de diagnosticare; contactează dezvoltatorul pentru acces sau ștergere.

## Păstrare și control

Pe iPhone, datele afișate se șterg când închizi previzualizarea, treci aplicația în fundal sau blochezi telefonul. Copiile pe care ai ales să le salvezi rămân în Portchei. Poți șterge fiecare copie separat din aplicație. Ștergerea unei copii salvate nu afectează fișierele PNG exportate. Le poți șterge separat din aplicația Fișiere.

Pe macOS, „Închide previzualizarea” elimină doar datele afișate. La fel se întâmplă când scoți cardul, blochezi Mac-ul sau închizi aplicația. Înregistrările pe care ai ales să le salvezi rămân în Portchei.

- „Șterge copia salvată” elimină doar copia fotografiei și a câmpurilor documentului.
- „Uită datele de acces” elimină doar înregistrarea separată folosită la o nouă citire a cipului. Cele trei valori rămân și în copia documentului, dacă ai salvat-o.
- Dacă ștergi doar PIN-ul, ambele înregistrări ale documentului rămân intacte.
- „Uită cardul” șterge de pe acest Mac copia salvată, datele de acces și PIN-ul aferente cardului.

Aceste acțiuni nu modifică datele de pe card, fișierele foto selectate, fișierele PNG exportate sau conținutul clipboardului.

Șterge PIN-urile salvate, activitatea și datele browserului folosind controalele aplicației. Telefoanele și computerele conectate se uită din Setări; când îl uiți pe ultimul, se șterge și cheia de conectare a dispozitivului. Dezinstalarea și copiile de rezervă diferă între sisteme; nu presupune că dezinstalarea șterge acreditările sau documentele externe. Fișierele rămân unde le-ai salvat sau distribuit.

Aplicația se adresează adulților care dețin o carte de identitate electronică. Pentru întrebări sau solicitări privind datele, contactează dezvoltatorul; pentru serviciile publice sau site-uri, contactează operatorul lor. Drepturile aplicabile depind de locul și circumstanțele tale. Politica va fi actualizată dacă se modifică prelucrarea datelor.

## Acest site

Site-ul static este găzduit de GitHub Pages. GitHub prelucrează informații de conexiune conform propriei [politici de confidențialitate](https://docs.github.com/en/site-policy/privacy-policies/github-privacy-statement). Nu adăugăm cookie-uri de analiză sau publicitate. Fișierele de instalare din pagina de descărcări sunt fișierele versiunii de pe GitHub: browserul le descarcă de la GitHub, nu de pe acest site. Depozitele de pachete APT și RPM semnate sunt servite de acest site. Magazinele și legăturile externe au propriile politici.

=== setup
title: Pregătește-te să semnezi
desc: Instalează eSemnBun, conectează cardul sau tokenul și verifică dacă este recunoscut.
need: Cartea de identitate electronică sau tokenul USB | PIN-ul de semnare | :desktop: Un cititor de carduri USB sau un telefon cu eSemnBun | :ios android: Nimic altceva, dacă telefonul are NFC | :ipad android-tablet: Un cititor de carduri USB și, dacă e nevoie, un adaptor USB-C
:::if macos
1. Instalează eSemnBun din **Mac App Store** sau descarcă fișierul DMG din [Descărcări](/downloads/) și trage aplicația în **Aplicații**. Ambele variante merg pe Mac-uri cu Intel și Apple silicon, cu macOS 15 sau mai nou.
:::
:::if windows
1. Instalează eSemnBun din **Microsoft Store** sau descarcă fișierul MSI din [Descărcări](/downloads/) și deschide-l. Ai nevoie de Windows 10 sau mai nou.
:::
:::if windows7
1. Deschide [Descărcări](/downloads/) și ia programul de instalare pentru **Windows 7**: **x64** pentru Windows pe 64 de biți, **x86** pentru 32 de biți. Merge și pe Windows 8 și 8.1.
2. Windows 7 are nevoie de Service Pack 1 și .NET Framework 4.6.1 sau mai nou. Dacă programul de instalare spune că lipsește ceva, rulează întâi Windows Update.
:::
:::if linux
1. Deschide [Descărcări](/downloads/) și ia pachetul potrivit: **DEB** pentru Ubuntu și Debian, **RPM** pentru Fedora sau **Flatpak** pentru alte distribuții.
2. Pachetele DEB și RPM instalează și serviciul pentru carduri. Pentru Flatpak, instalează `pcscd` și `ccid` din distribuția ta.
3. Pe Fedora, Ubuntu și Debian poți adăuga în schimb depozitul de pachete eSemnBun, cu comenzile de sub descărcările pentru Linux. Ce instalezi din el se actualizează apoi odată cu sistemul.
:::
:::if ios ipad
1. Instalează eSemnBun din **App Store**.
:::
:::if android android-tablet
1. Instalează eSemnBun din **Google Play** sau descarcă fișierul APK din [Descărcări](/downloads/).
:::

## Conectează cardul
:::if desktop
Conectează cititorul și introdu cardul cu cipul înainte. Tokenul USB se pune direct în calculator. În acest moment nu ți se cere PIN-ul.
:::
:::if ios android
Cu NFC nu ai nimic de conectat: ții cardul lângă telefon doar când semnezi. Merge și un cititor sau un token USB, cu adaptor dacă e nevoie.
:::
:::if ipad android-tablet
Conectează cititorul la tabletă și introdu cardul. Tokenul USB se pune direct în tabletă, cu adaptor dacă e nevoie.
:::
@shot connect
{Sign|Sign documents} | Deschide **{Sign|Sign documents}**.
@shot sign-empty
#card | Verifică numele de pe card. Punctul verde arată că poți semna.
{Choose files…|Choose a document|Add files} | Alege primul document.

:::if desktop
> **Nu ai cititor?** Telefonul poate citi cardul în locul lui. Vezi [Semnează cu telefonul](phone).
:::
:::if windows7
> **Cardul este în cititor, dar nu apare?** Windows 7 poate să nu observe un card introdus dinainte. Scoate-l și pune-l la loc.
:::
Mai departe: [Semnează un document](signing).

=== signing
title: Semnează un document
desc: Semnează pas cu pas un PDF sau alt fișier, cu cardul sau cu tokenul.
need: Cardul sau tokenul, [conectat](setup) | PIN-ul de semnare | Conexiune la internet, pentru marca temporală
anim: sign
Primești o copie nouă, semnată. Originalul rămâne neschimbat.

## Adaugă documentul
:::if desktop
@shot sign
#card | Verifică dacă este cardul cu care vrei să semnezi.
{Choose files…|Add another document|Add files} | Alege fișierele. Poți adăuga mai multe și le semnezi împreună.
contract.pdf | Verifică numele fiecărui document.
#sign-button | Apasă **{Sign}**.
:::
:::if mobile
@shot sign-empty
{Choose a document} | Alege documentul. Poți alege mai multe și le semnezi împreună.
@shot sign
contract.pdf | Verifică numele fiecărui document.
#card | Verifică dacă este cardul cu care vrei să semnezi.
#sign-button | Apasă **{Continue}**.
:::

:::if desktop
Poți și să tragi fișierele în fereastră.
:::
:::if mobile
Poți și să deschizi un fișier în altă aplicație și să-l trimiți către eSemnBun.
:::

## Introdu PIN-ul
@shot pin
contract.pdf | Verifică încă o dată documentul.
#pin-field | Introdu PIN-ul de semnare. Nu este parola dispozitivului.
#pin-sign | Apasă **{Sign}**.

:::if ios android
Cu **NFC**, lipește cardul de telefon când ți se cere și ține-l nemișcat până se termină citirea. O singură citire semnează toate documentele.
:::
> **Oprește-te după un PIN greșit.** Trei încercări greșite la rând blochează cardul. Aplicația nu încearcă niciodată din nou singură.

## Ia documentul semnat
@shot success
contract-semnat.pdf | Aceasta este copia semnată. Numele ei se termină cu **-semnat**.
#share | De aici o deschizi, o salvezi sau o trimiți. O găsești și mai târziu în [Documente](documents).

## Ce fișiere pot semna?
| Adaugi | Primești | Ce trimiți |
| --- | --- | --- |
| Un PDF | Un PDF cu semnătura în interior | Doar PDF-ul semnat |
| Orice alt fișier | Un fișier separat cu semnătura (.xml) | Fișierul .xml **și** originalul |

Păstrează formatul propus, dacă destinatarul nu cere altul. Dacă vrei un semn vizibil pe pagină, vezi [Adaugă o ștampilă](stamp).

## A semnat deja altcineva?
Înainte să semnezi, eSemnBun arată cine a semnat deja PDF-ul. Semnătura ta se adaugă lângă celelalte, iar ele rămân valabile.
@shot sign-signers
#signers | Persoanele care au semnat înaintea ta. Deschide un nume ca să vezi detaliile.

=== stamp
title: Adaugă o ștampilă pe PDF
desc: Afișează pe paginile alese o ștampilă cu numele tău și data.
need: Un PDF [adăugat în Semnează](signing)
Ștampila este opțională. Semnătura este valabilă și fără ea, iar ștampila singură nu dovedește că documentul a fost semnat.
:::if desktop
Sub document, apasă **{No stamp|Stamp off|Without stamp}**.
:::
:::if mobile
Deschide meniul **⋯** al documentului și alege **{Add stamp|Add a stamp|Add stamp…|Stamp}**.
:::
@shot stamp
{Visible stamp|Show stamp|Visible stamp on PDF} | Activează ștampila.
#stamp | Trage ștampila unde vrei. Trage de un colț ca să-i schimbi mărimea.
{Selected page only|This page only|All pages|Page} | Alege paginile: una, toate sau o listă, de exemplu 1, 3, 5-7.
{Apply|Save|Done} | Salvează, apoi semnează ca de obicei.

## Pune-o în alt loc pe o singură pagină
Dezactivează **{Same place on every page}**, deschide pagina respectivă și mută ștampila. Pe celelalte pagini rămâne unde era.

## Schimbă aspectul ștampilei
Deschide **{Settings|Preferences}**, apoi **{Stamp|Visible stamp}**. Poți folosi stema, imaginea ta sau nicio imagine, poți alege motivul și poți ascunde rândul „Semnat cu eSemnBun”.
@shot stamp-settings

=== phone
only: desktop
title: Semnează cu telefonul
desc: Folosește telefonul ca cititor de carduri al acestui calculator, prin Bluetooth.
need: Un iPhone sau un telefon Android cu eSemnBun | Bluetooth pornit pe ambele dispozitive | Cardul tău
anim: phone
Nu ai cititor de carduri? Telefonul citește cardul și trimite înapoi doar semnătura. Documentele rămân pe calculator, iar PIN-ul rămâne pe telefon.
:::if windows7
> **Pe Windows 7 ai nevoie de un adaptor Bluetooth special.** Cele obișnuite nu funcționează. Îți trebuie un BLED112 sau un adaptor cu cip Broadcom și programul Broadcom pentru Bluetooth LE. Opțiunea este experimentală: un cititor de carduri sau un token USB este mai simplu.
:::

## Conectează telefonul o singură dată
În **{Sign}**, alege **{Phone}**, apoi **{Connect a phone…}**.
@shot phone-scan
#qr | **iPhone:** deschide Camera, îndreapt-o spre cod și apasă linkul eSemnBun. **Android:** în eSemnBun, deschide **Setări → Semnează pe un computer → Conectează un computer** și scanează codul.
@shot phone-code
#code | Scrie pe telefon aceste șase cifre. Atât: data viitoare se conectează singur.

## Semnează
@shot sign-phone
#phone-status | Ține eSemnBun deschis pe telefon până când aici apare că este conectat.
1. Adaugă documentul pe calculator și apasă **{Sign}**.
2. Pe telefon, verifică cererea, introdu PIN-ul și ține cardul lângă telefon.

Cât timp este ales **{Phone}**, și site-urile care cer o semnătură folosesc telefonul.

## Dacă nu se conectează
| Ce se întâmplă | Ce faci |
| --- | --- |
| Telefonul nu este găsit | Deschide eSemnBun pe telefon, ține ecranul aprins și pornește Bluetooth. |
| Codul a expirat | Este valabil cinci minute. Apasă din nou **{Connect a phone…}**. |
| Ți-ai schimbat telefonul | Deschide **{Phone options}**, șterge telefonul vechi și conectează-l pe cel nou. |

=== computer
only: mobile
title: Semnează pe calculator cu acest dispozitiv
desc: Folosește telefonul sau tableta ca cititor de carduri al calculatorului.
need: eSemnBun pe calculator (Mac, Windows sau Linux) | Bluetooth pornit pe ambele dispozitive | Cardul tău
Calculatorul trimite doar numele documentelor și un cod de semnat. Documentele rămân pe calculator, iar PIN-ul rămâne aici.

## Conectează calculatorul o singură dată
1. Pe calculator, deschide eSemnBun, alege **Semnează**, apoi **Telefon** și **Conectează un telefon…**. Apare un cod QR.
:::if ios ipad
2. Deschide **Camera**, îndreapt-o spre cod și apasă linkul eSemnBun.
:::
:::if android android-tablet
2. Aici, deschide **{Settings|Preferences}**, apoi **{Sign on a computer}** și **{Connect a computer}**, și îndreaptă camera spre cod.
:::
@shot phone-code
#code | Scrie cele șase cifre afișate pe calculator.

## Semnează
1. Ține eSemnBun deschis pe acest dispozitiv.
2. Pornește semnarea pe calculator.
3. Verifică aici documentul și numele calculatorului, introdu PIN-ul și prezintă cardul.

Refuză orice cerere pe care nu ai pornit-o tu. Ca să deconectezi un calculator, deschide **{Settings|Preferences}**, apoi **{Sign on a computer}**, și șterge-l.

=== usb-tokens
title: Semnează cu un token USB
desc: Folosește ePass2003 sau SafeNet eToken ca să semnezi documente și să intri pe site-uri.
need: Un token ePass2003 sau SafeNet eToken (IDPrime) cu certificat de semnare | PIN-ul tokenului
:::if windows7
> **Pe Windows 7, SafeNet are nevoie de driverul său.** Dacă lipsește, aplicația îți spune și îți dă linkul de descărcare.
:::
:::if ios ipad android android-tablet
Conectează tokenul la portul USB, cu adaptor dacă e nevoie, și alege **{Card reader or USB token|With a card reader or USB token|USB reader or token}** în **{Sign}**.
:::
:::if android android-tablet
Android îți cere permisiunea de a folosi tokenul. Acceptă.
:::
:::if desktop
@shot sign-token
#card | Verifică numele de pe token. Dacă ai conectat mai multe, treci de la unul la altul cu săgeata sau glisând.
#sign-button | Adaugă documentul și apasă **{Sign}**, la fel ca în cazul cardului.
:::
:::if mobile
@shot sign-token
#card | Verifică numele de pe token. Dacă ai conectat mai multe, treci de la unul la altul cu săgeata sau glisând.
#sign-button | Adaugă documentul și apasă **{Continue}**, la fel ca în cazul cardului.
:::

Cu tokenul poți:

- [Să semnezi documente](signing)
- [Să intri cu MPass și să semnezi pe site-uri](browser)
- [Să salvezi sau să schimbi PIN-ul](pin)

## Tokenul nu apare
1. Deschide setările pentru tokenuri USB și verifică dacă **{USB tokens}** este activat.
2. Scoate tokenul, așteaptă câteva secunde și conectează-l din nou.
3. Verifică dacă modelul este în lista de [dispozitive acceptate](/devices/). Două tokenuri cu același nume pot funcționa diferit.
@shot tokens
{USB tokens} | Activează tokenurile USB.

=== verification
title: Verifică un document semnat
desc: Vezi cine a semnat documentul, când și dacă a fost modificat după aceea.
need: Fișierul semnat. Nu ai nevoie de card, PIN sau internet
anim: verify
@shot verify-empty
{Verify} | Deschide **{Verify}**.
{Choose files…|Choose a document|Choose a file|Choose file|Add files} | Alege documentul semnat.
@shot verify
#verdict | Citește rezultatul.
#signer | Deschide un semnatar ca să vezi detaliile.

## Ce înseamnă rezultatul
| Rezultat | Ce înseamnă | Ce faci |
| --- | --- | --- |
| Validă | Semnătura este autentică, iar documentul nu a fost modificat. | Verifică dacă semnatarul este persoana așteptată. |
| Nevalidă | Documentul a fost modificat după semnare sau semnătura este deteriorată. | Nu te baza pe el. Cere din nou documentul. |
| Neconfirmată | Semnătura poate fi bună, dar aplicația nu poate confirma emitentul sau are nevoie de fișierul original. | Citește explicația afișată, iar pentru fișiere .xml vezi secțiunea următoare. |
| Fără semnătură | Fișierul nu are semnătură electronică. O semnătură scanată sau imaginea unei ștampile nu contează. | Cere fișierul semnat. |
@shot verify-invalid
#verdict | Exemplu de document modificat după semnare.

## Verifică o semnătură .xml
Fișierul .xml conține doar semnătura. Când aplicația cere documentul original, alege exact fișierul care a fost semnat, nemodificat.

> Verificarea se face fără internet. Ea nu arată dacă certificatul a fost anulat ulterior.

=== browser
title: Intră și semnează pe site-uri
desc: Folosește cardul sau tokenul cu MPass, MSign, EVO și alte servicii publice.
need: Cardul sau tokenul, [pregătit](setup) | PIN-ul lui
:::if macos linux
Poți folosi browserul din eSemnBun sau pe cel obișnuit, de exemplu Chrome, Firefox sau Edge.
:::
:::if windows
Poți folosi browserul din eSemnBun sau pe cel obișnuit, de exemplu Edge, Chrome sau Firefox.
:::
:::if windows7
eSemnBun funcționează împreună cu browserul instalat pe calculator. Ține aplicația deschisă cât timp folosești site-ul.
:::
:::if mobile
Deschide site-ul în eSemnBun, ca să poată folosi cardul.
:::
@shot browser
{Browser} | Deschide **{Browser}**.
MPass | Alege serviciul sau scrie adresa lui.

1. Pe site, alege autentificarea sau semnarea cu **semnătura electronică**.
2. eSemnBun arată cine cere semnătura și ce urmează să fie semnat.
@shot browser-consent
msign.gov.md | Verifică site-ul.
contract.pdf | Verifică documentul.
#approve | Continuă doar dacă tu ai pornit acțiunea. Apoi introdu PIN-ul și revino pe site.

:::if desktop
## Folosește browserul obișnuit
Lasă eSemnBun pornit și verifică în setări dacă legătura cu browserul este activată.
@shot browser-settings

| Ce se întâmplă | Ce faci |
| --- | --- |
| Site-ul nu găsește cardul | Conectează cardul, apoi reîncarcă pagina. Dacă browserul cere acces la rețeaua locală, acceptă. |
| Alt program folosește conexiunea | Închide MoldSign, apoi încearcă din nou. |
:::if macos windows linux
| Tot nu merge | Deschide site-ul în pagina **{Browser}** din eSemnBun. |
:::
:::

=== pin
title: Salvează sau schimbă PIN-ul
desc: Semnează fără să scrii PIN-ul de fiecare dată sau schimbă PIN-ul cardului ori al tokenului.
need: PIN-ul actual | :mobile: Pentru schimbarea PIN-ului: cardul într-un cititor USB, nu prin NFC
anim: pin

## Salvează PIN-ul pe acest dispozitiv
:::if macos windows mobile
Când semnezi, activează **{Remember PIN|Remember PIN (Windows Hello)}** înainte să confirmi. Data viitoare confirmi cu amprenta, fața sau parola dispozitivului.
:::
:::if linux
Când semnezi, activează **{Remember PIN|Remember PIN (Windows Hello)}** înainte să confirmi. Data viitoare confirmi doar semnătura. PIN-ul rămâne în portcheiul contului tău Linux, așa că blochează calculatorul când pleci.
:::
:::if windows7
Când semnezi, bifează opțiunea care salvează PIN-ul în contul tău Windows. Data viitoare alege PIN-ul salvat și confirmă cu amprenta. Dacă nu ai cititor de amprentă, poți permite folosirea PIN-ului salvat doar prin contul Windows. În acest caz, blochează calculatorul când pleci.
:::
@shot pin
{Remember PIN|Remember PIN (Windows Hello)} | Păstrează PIN-ul pe acest dispozitiv, protejat.

Salvarea PIN-ului aici nu îl schimbă pe card. Îl poți șterge oricând din [cardurile salvate](saved-cards) sau din setările tokenurilor USB.

## Schimbă PIN-ul
Conectează cardul sau tokenul, deschide meniul **⋯** al acestuia și alege schimbarea PIN-ului.
@shot pin-change
{Current PIN} | Scrie PIN-ul pe care îl folosești acum.
{New PIN} | Scrie PIN-ul nou, apoi repetă-l.
#pin-change-button | Confirmă și lasă cardul sau tokenul conectat până la final.
@shot pin-changed

| Dispozitiv | PIN-ul nou |
| --- | --- |
| Carte de identitate | Exact 8 cifre |
| Token ePass2003 sau SafeNet | Între 8 și 16 cifre |

Dacă PIN-ul era salvat aici, eSemnBun îl șterge pe cel vechi. Salvează-l pe cel nou când ți se propune.

## Ai uitat PIN-ul sau este blocat?
eSemnBun nu poate debloca un PIN. Nu încerca la întâmplare: fiecare încercare greșită te apropie de blocarea cardului.
- **Carte de identitate:** mergi la centrul de servicii publice care eliberează cărți de identitate.
- **Token USB:** contactează compania care l-a eliberat.

=== saved-cards
title: Păstrează cardurile în aplicație
desc: Salvează cardul cu fotografia lui, alege cardul implicit și gestionează PIN-ul.
need: Cartea de identitate
Cardul apare în listă după ce semnezi cu el. Îl poți adăuga și tu, fără PIN.
@shot cards
#first-card | Deschide un card ca să vezi certificatul, fotografia și PIN-ul salvat.

## Adaugă fotografia și datele
1. Deschide cardul și alege adăugarea datelor.
2. Scanează cele trei rânduri din partea de jos a spatelui cardului sau scrie numărul cardului, data nașterii și data expirării.
:::if desktop
3. Pune cardul înapoi în cititor și lasă-l acolo până apare fotografia.
:::
:::if ios android
3. Ține cardul lângă telefon sau pune-l în cititorul USB până apare fotografia.
:::
:::if ipad android-tablet
3. Pune cardul în cititorul USB și lasă-l acolo până apare fotografia.
:::
4. Verifică datele afișate și salvează. Copia este protejată și rămâne pe acest dispozitiv.
@shot card-details

Fotografia este opțională. Poți semna și fără ea.

## Elimină un card
Deschide cardul și alege eliminarea lui. Fotografia și PIN-ul salvat se șterg de pe acest dispozitiv. Documentele semnate rămân.

=== documents
title: Găsește și trimite documentele semnate
desc: Deschide, trimite sau verifică din nou documentele pe care le-ai semnat.
need: Nimic. Aici nu ai nevoie de card
@shot documents
{Documents|Files} | Deschide **{Documents|Files}**.
#first-document | Alege un document ca să-i vezi semnăturile, să-l deschizi sau să-l trimiți.
@shot details

- **PDF:** trimite doar PDF-ul semnat.
- **Semnătură .xml:** trimite-o împreună cu fișierul original.

:::if macos
Copiile semnate se salvează lângă original. Ediția din Mac App Store le păstrează în aplicație; alege un dosar în **{Settings|Preferences}** ca să se salveze copii și acolo.
:::
:::if android android-tablet
Fișierele semnate sunt și în dosarul **Downloads/eSemnBun** al dispozitivului.
:::

## Golește istoricul
Deschide **{History}** și golește lista. Se șterge doar lista de operații. Documentele rămân.

=== protect
title: Protejează un fișier cu parolă
desc: Criptează un fișier înainte să-l trimiți și deschide un fișier criptat primit.
need: Fișierul. Pentru protejarea cu parolă nu ai nevoie de card

## Protejează un fișier
În **{Documents|Files}**, alege **{Protect files}**.
@shot protect-password
{Choose file|Choose file…|Choose a file|Choose a file…} | Alege fișierul.
{Password} | Scrie o parolă pe care nu ai folosit-o în altă parte.
#protect-button | Apasă **{Encrypt}**. Se creează o copie protejată, iar originalul rămâne.

Trimite fișierul și parola separat, de exemplu fișierul prin e-mail și parola prin telefon. O parolă pierdută nu poate fi recuperată.

## Deschide un fișier protejat
Alege **{Decrypt}**, apoi fișierul primit, și scrie parola lui.
@shot protect-decrypt

Dacă fișierul a fost criptat pentru certificatul tău, nu cu parolă, ai nevoie de cardul sau tokenul cu cheia potrivită.
:::if desktop

## Șterge un fișier de pe acest calculator
Alege **{Remove file}** și fișierul, apoi confirmă. Fișierul nu ajunge în coșul de gunoi. Copiile de rezervă și alte copii nu sunt afectate.
:::

=== preferences
title: Schimbă setările
desc: Limba, aspectul, ștampila, pornirea automată și modul demo.
need: Nimic
@shot settings

| Vrei să | Unde |
| --- | --- |
| Schimbi limba sau aspectul deschis ori întunecat | **{Settings|Preferences}** |
| Schimbi ștampila sau motivul | **{Settings|Preferences}** → **{Stamp|Visible stamp}** |
| Gestionezi carduri, tokenuri și PIN-uri salvate | [Cardurile tale](saved-cards), [Tokenuri USB](usb-tokens) |
| Încerci aplicația fără card | Activează **{Demo mode}** |
:::if desktop
| Deschizi aplicația când conectezi un card | Opțiunile de pornire din **{Settings|Preferences}** |
| Semnezi pe site-uri din orice browser | [Legătura cu browserul](browser) |
:::

> **Modul demo folosește carduri inventate.** Ce semnezi cu ele nu are nicio valoare. Dezactivează-l înainte să semnezi documente reale.

:::if desktop
## Închide fereastra sau aplicația
După ce închizi fereastra, eSemnBun poate rămâne pornit, ca site-urile să poată cere o semnătură. Ca să-l oprești complet, alege **{Quit|Exit|Quit eSemnBun}** din pictograma sau meniul aplicației.
:::

=== automation
only: macos ios ipad
title: Folosește Scurtături și Siri
desc: Deschide documente, pregătește un PDF sau verifică o semnătură din Scurtături, Siri și Spotlight.
need: Aplicația Scurtături de la Apple
1. Deschide **Scurtături**, creează o scurtătură și caută **eSemnBun**.
2. Adaugă o acțiune: deschiderea documentelor, pregătirea unui PDF pentru semnare sau verificarea unui PDF.
3. Dă-i un nume. Apoi o poți porni cu Siri.

O scurtătură nu semnează niciodată singură. Tu verifici documentul și introduci PIN-ul în aplicație.

## Găsește documentele semnate cu Spotlight
În **{Settings|Preferences}**, activează **{Find signed documents in Siri and Spotlight}**. Se folosesc doar numele și datele documentelor, nu și conținutul lor.
:::if macos

## Lasă un asistent AI să pregătească documente
Asistenți precum Claude Code sau Cursor pot cere aplicației eSemnBun să verifice sau să pregătească un PDF. Tu aprobi fiecare semnătură. Vezi [Conectează un asistent](/docs/integrations/mcp-agents/).
@shot mcp-review
#approve | Verifică documentul, apoi aprobă sau respinge cererea.
:::

=== approval
only: windows windows7 linux
title: Lasă un asistent să pregătească documente
desc: Conectează un asistent AI local care pregătește PDF-uri, iar tu aprobi fiecare semnătură.
need: Un asistent compatibil cu MCP, de exemplu Claude Code sau Cursor
Asistentul poate verifica un PDF sau îl poate pregăti pentru semnare. Nu vede niciodată PIN-ul și nu poate semna fără tine.
@shot mcp
1. În **{Settings|Preferences}**, deschide **{Local automation}**.
2. Alege un dosar. Asistentul lucrează doar cu PDF-urile pe care le pui acolo.
3. Activează conexiunea și adaugă asistentul. Urmează pașii afișați.

Pașii compleți pentru fiecare asistent sunt în [Conectează un asistent](/docs/integrations/mcp-agents/).

## Aprobă o cerere
@shot mcp-review
#approve | Verifică fiecare pagină și semnatarul, apoi aprobă sau respinge. Ai la dispoziție cinci minute.

=== help
title: Rezolvă o problemă
desc: Răspunsuri rapide despre cititor, card, PIN și semnări nereușite.
need: Nimic

## Card, cititor și token
| Ce vezi | Ce faci |
| --- | --- |
:::if windows7
| Cardul nu este detectat | Scoate-l din cititor și pune-l la loc. |
| Un mesaj despre driverul SafeNet | Instalează driverul de la linkul afișat, apoi reconectează tokenul. |
:::
| Cititorul nu apare | Scoate-l și conectează-l la alt port USB, fără hub. |
:::if linux
| Cititorul tot lipsește | Verifică dacă serviciul `pcscd` este pornit. |
:::
| Cardul nu este citit | Scoate-l, așteaptă câteva secunde și pune-l la loc cu cipul înainte. |
:::if ios android
| Cardul nu este citit prin NFC | Scoate husa telefonului, ține cardul lipit și mișcă-l încet până reacționează telefonul. Apoi ține-l nemișcat. |
:::
| Tokenul nu apare | Vezi [Semnează cu un token USB](usb-tokens). |
| Apare alt nume | Alege cardul potrivit înainte să introduci PIN-ul. |

## PIN
| Ce vezi | Ce faci |
| --- | --- |
| PIN greșit | Oprește-te și asigură-te că folosești PIN-ul de semnare. Trei încercări greșite blochează cartea de identitate. |
| PIN-ul este blocat | Doar emitentul îl poate debloca. Vezi [Ai uitat PIN-ul](pin). |

## Semnare
| Ce vezi | Ce faci |
| --- | --- |
| Serviciul de marcă temporală nu răspunde | Verifică internetul și semnează din nou. Cardul tău nu are nimic. |
| Un PDF nu poate fi semnat | Poate fi deteriorat sau protejat cu parolă. Cere altă copie. |
| Unele documente nu au reușit | Celelalte sunt semnate. Adaugă din nou doar documentele nereușite. |
@shot sign-failure

## Site-uri
Vezi [Intră și semnează pe site-uri](browser).

## Cere ajutor
Scrie-ne din [pagina de asistență](/support/). Spune ce dispozitiv, cititor și versiune a aplicației ai și ce ai făcut. **Nu trimite niciodată PIN-ul sau documente private.**

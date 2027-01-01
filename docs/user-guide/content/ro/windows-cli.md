---
title: Windows CLI
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Windows — ghid pentru linia de comandă

Folosește `esemnbun` cu un cititor USB. Pentru a semna prin telefon sau a conecta un client MCP, deschide aplicația desktop. Poți verifica semnături PDF și XML offline, fără cititor. Numele de fișiere din exemple sunt fictive.

## 1. Instalează și descoperă funcțiile disponibile

Alege pachetul CLI din [Descărcări](/downloads/). Exemplul folosește Scoop.

<GuideScreenshot src="/img/guide/windows-cli/ro/install.svg" alt="Verifică versiunea instalată" caption="Verifică versiunea instalată" steps={[{"text": "Verifică lista comenzilor disponibile.", "x": 5, "y": 71.3}]} />

```powershell
scoop bucket add esemnbun https://github.com/xfreebird/homebrew-utils
scoop install esemnbun/esemnbun-cli
Get-Command esemnbun
esemnbun version
esemnbun capabilities --json
```

Pentru Chocolatey, descarcă fișierul `.nupkg` al proiectului într-un dosar gol și execută acolo `choco install esemnbun-cli --source . --yes`.

Pentru a semna pe site-uri, folosește conexiunea pentru browser din aplicația Windows.

## 2. Găsește cititorul și verifică certificatul

Introdu cardul și înlocuiește `Reader A` cu numele exact al cititorului. Verifică titularul, valabilitatea și amprenta SHA-256 înainte să semnezi. `cert` citește certificatul public de semnare fără PIN.

<GuideScreenshot src="/img/guide/windows-cli/ro/reader.svg" alt="Alege un cititor" caption="Alege un cititor" steps={[{"text": "Alege un nume nou pentru certificat.", "x": 5, "y": 65.1}]} />

```powershell
esemnbun readers
esemnbun cert --reader "Reader A" --out leaf.der
```

### Citește fotografia și datele de identitate

Acest pas este opțional și separat de semnare. `card` cere numărul documentului, data nașterii și data expirării înscrise pe card. Scrie datele în formatul `ZZ LL AAAA`. Nu ai nevoie de PIN. Folosește un terminal privat, deoarece rezultatul conține date personale.

```powershell
esemnbun card --reader "Reader A" --photo-out portrait.bin
```

Omite `--photo-out` dacă nu vrei să exporți fotografia. Fișierul trebuie să fie nou și păstrează imaginea originală JPEG sau JPEG 2000. Pentru `--mrz-stdin` trimite cele trei valori în ordinea de mai sus, câte una pe linie, printr-un canal de intrare privat.

### Dacă cititorul nu răspunde

Rulează `esemnbun probe` pentru un raport fără modificări pe card. Recunoașterea nu confirmă suportul pentru semnare; folosește selectorul profilului acceptat.

### Tokenuri USB

Folosește `--epass2003` sau `--safenet` ca să alegi tokenul. Mai întâi afișează certificatele cu `cert`, apoi semnează cu numele exact al cititorului și amprenta SHA-256 afișată. `--safenet` este pentru modelele SafeNet eToken IDPrime. Vezi [dispozitivele acceptate](/devices/).

```powershell
esemnbun cert --epass2003 --reader "Token Reader"
esemnbun sign Contract.pdf Signed.pdf --epass2003 --reader "Token Reader" `
  --signing-certificate "<64 hexadecimal digits from cert>"
```

Ca să vezi câte încercări au rămas sau să schimbi PIN-ul tokenului, folosește aceleași opțiuni:

```powershell
esemnbun pin status --safenet --reader "Token Reader" `
  --signing-certificate "<64 hexadecimal digits from cert>"
esemnbun pin change --safenet --reader "Token Reader" `
  --signing-certificate "<64 hexadecimal digits from cert>"
```

Pentru un token SafeNet IDPrime, folosește `--safenet` și la afișarea certificatelor, și la semnare. Este permis un singur selector de token. CLI cere PIN-ul tokenului prin solicitare ascunsă sau acceptă explicit `--pin-stdin`; ignoră `MSIGN_PIN` pentru tokenuri și nu folosește PIN-urile salvate în aplicația desktop. Oprește-te după o eroare sau un rezultat incert; nu există reîncercare automată.

Căile opționale SafeNet Java și ACS CryptoMate64 cu client instalat rămân experimentale: folosește `--safenet-client` sau `--cryptomate-client` împreună cu `--experimental-tokens` explicit la fiecare comandă de certificat ori semnare. Software-ul compatibil trebuie să fie deja instalat. Verifică [profilurile acceptate și limitele platformelor](/devices/).

## Semnează un PDF sau creează o semnătură XML

Verifică fișierul și alege un nume nou pentru rezultat. Introdu PIN-ul de semnare la solicitarea din terminal. Cifrele rămân ascunse. Semnătura PDF este PAdES-T. Dacă omiți calea rezultatului, CLI adaugă `-semnat.pdf` la numele de bază.

<GuideScreenshot src="/img/guide/windows-cli/ro/sign.svg" alt="Două moduri de a semna" caption="Două moduri de a semna" steps={[{"text": "Păstrează originalul împreună cu semnătura XML detașată.", "x": 5, "y": 65.1}]} />

```powershell
esemnbun sign Contract.pdf Signed.pdf --stamp all --stamp-at 0.1,0.8,0.3
esemnbun xades XAdES-T Declaration.txt Declaration.xml
```

Pentru XML alege `XAdES-BES`, `XAdES-T` cu marcă temporală sau `XAdES-C` cu referințe la certificate și la datele de revocare. T și C necesită internet. Adaugă `--enveloping` pentru a include originalul în XML. Algoritmul implicit este SHA-256.

### Poziționează ștampila

```powershell
esemnbun sign Contract.pdf Marked.pdf --stamp 1,3-5 --stamp-at-page 3,0.15,0.7,0.32 --stamp-emblem logo.png --stamp-language ro
```

`--stamp` acceptă `all`, `last` sau numere de pagini începând cu 1. `--stamp-at` indică x, y și lățimea opțională ca fracțiuni din dimensiunile paginii, din colțul stâng de sus. Repetă `--stamp-at-page`, cu numărul paginii la început, pentru poziții individuale. Ștampila își păstrează proporțiile și pe pagini orizontale. Alege `coat-of-arms`, `none` sau o imagine PNG, JPEG ori SVG simplă. `--stamp-no-app-name` ascunde numele aplicației. Pentru `--reason` folosește `standard`, `approved`, `endorsed` sau un text propriu.

## 3. Verifică și interpretează rezultatul

Pentru o semnătură XML detașată, indică dosarul cu originalul nemodificat. Verificarea offline folosește certificatele disponibile și nu stabilește starea actuală de revocare.

<GuideScreenshot src="/img/guide/windows-cli/ro/verification.svg" alt="Verificare offline" caption="Verificare offline" steps={[{"text": "Citește starea verificării în rezultatul JSON.", "x": 5, "y": 71.3}]} />

```powershell
esemnbun verify Signed.pdf
esemnbun verify Declaration.xml Originals
esemnbun verify --json Signed.pdf
```

Verifică `data.status` chiar dacă `ok` este adevărat. `valid` și `unconfirmed` întorc 0. În al doilea caz încrederea rămâne neconfirmată. `invalid`, `incomplete` și `no_recognized_signature` întorc 2. La `incomplete` verifică mai întâi originalele. Codul 1 indică o eroare de intrare sau execuție.

## Unde rulează MCP

Deschide eSemnBun pe acest computer. În **Setări → Automatizare locală**, alege un dosar dedicat, activează MCP și adaugă un client. Copiază configurația generată în setările private ale clientului. Lasă aplicația desktop pornită. Elimină din client vechea configurație eSemnBun care lansa o comandă.

<GuideScreenshot src="/img/guide/windows-cli/ro/mcp.svg" alt="Funcțiile CLI" caption="Funcțiile CLI" steps={[{"text": "Serverul MCP rulează în aplicația desktop.", "x": 5, "y": 65.1}]} />

[Configurează un client](../integrations/mcp-agents.md) și verifică mai întâi un PDF de probă. La semnare verifică documentul, paginile și ștampila în aplicația desktop. Păstrează în secret tokenul și PIN-ul.

Un agent care poate rula comenzi poate folosi și CLI-ul. [Skill-ul CLI](https://esemnbun.md/downloads/esemnbun-cli-skill.zip) îi arată cum, iar o fereastră de pe calculator îți cere PIN-ul.

## Folosește CLI în scripturi

Pentru `sign` și `xades`, adaugă `--signing-certificate` cu cele 64 de cifre hexazecimale SHA-256 din `cert`. Comanda verifică identitatea înainte să ceară PIN-ul. Trimite PIN-ul printr-un canal privat. Nu îl scrie în comandă, istoric sau jurnale.

<GuideScreenshot src="/img/guide/windows-cli/ro/unattended.svg" alt="Semnare cu intrare redirecționată" caption="Semnare cu intrare redirecționată" steps={[{"text": "Verifică fiecare rezultat înainte de utilizare.", "x": 5, "y": 65.1}]} />

```powershell
esemnbun sign Contract.pdf Signed.pdf --pin-stdin --silent
esemnbun verify --json Signed.pdf
```

`--silent` (`--quiet`, `-q`) omite întrebările și progresul, dar păstrează rezultatele și erorile. Redirecționează intrarea privată cu `--pin-stdin`, `--password-stdin` sau `--mrz-stdin`. Pentru PIN, ordinea este `--pin-stdin`, `MSIGN_PIN`, apoi solicitarea ascunsă în modul interactiv. Pentru diagnosticare folosește `--verbose` (`--debug`, `-v`), care trimite progresul la ieșirea de eroare. Alege un singur mod.

Pentru integrări care pregătesc datele separat, `sign-hex` primește un DigestInfo în format hexazecimal și afișează semnătura brută. `cms-for-hash` primește un rezumat SHA-256 și întoarce `CMS_CERT` și `CMS_HEX`. Folosește-le doar dacă poți verifica documentul din care provine rezumatul.

Oprește scriptul la eroare. Codul 3 indică PIN greșit, 4 PIN blocat, 5 cititor sau card indisponibil, 6 eroare de rețea. Nu reîncerca PIN-ul automat. Dacă rezultatul este incert, verifică dacă fișierul semnat există înainte să semnezi din nou.

## Criptează un fișier cu parolă

Nu ai nevoie de card. Creează o parolă pentru fișier și transmite-o destinatarului printr-un canal de încredere separat. Nu este PIN-ul cardului. Criptarea creează un rezultat separat; păstrează originalul până verifici rezultatul.

Exemplu ilustrativ de comandă — operațiunea nu a fost executată.

<GuideScreenshot src="/img/guide/windows-cli/ro/protect-password.svg" alt="Criptează un fișier cu parolă" steps={[{"x": 20, "y": 25, "text": "Rulează comanda cu propriile fișiere. Folosește o cale nouă pentru rezultat. Introdu secretele numai în solicitarea ascunsă; înlocuiește SHA256 cu amprenta completă a certificatului de criptare."}]} />

```sh
esemnbun encrypt Contract.pdf Contract.enc
```

## Criptează pentru titularul unui certificat

Implicit, comenzile pentru certificat/card folosesc un certificat de criptare. Adaugă `--card-public-key` doar pentru fluxul explicit de compatibilitate cu cheia publică a cardului. Criptarea sau exportul reușit al certificatului nu dovedesc suportul pentru decriptare: cardul corespunzător trebuie să permită operația necesară cu cheia privată.

Cere destinatarului certificatul public de criptare (.cer/.der), exportat conform ghidului următor. Confirmă amprenta cu titularul printr-un canal de încredere. Un certificat doar pentru semnare nu este suficient. Pentru criptare ai nevoie de certificatul public, nu de cardul, cheia privată sau PIN-ul destinatarului.

Exemplu ilustrativ de comandă — operațiunea nu a fost executată.

<GuideScreenshot src="/img/guide/windows-cli/ro/protect-certificate.svg" alt="Criptează pentru titularul unui certificat" steps={[{"x": 20, "y": 25, "text": "Rulează comanda cu propriile fișiere. Folosește o cale nouă pentru rezultat. Introdu secretele numai în solicitarea ascunsă; înlocuiește SHA256 cu amprenta completă a certificatului de criptare."}]} />

```sh
esemnbun encrypt Contract.pdf Contract.enc --certificate recipient.cer
```

## Decriptează un fișier primit

Implicit, comenzile pentru certificat/card folosesc un certificat de criptare. Adaugă `--card-public-key` doar pentru fluxul explicit de compatibilitate cu cheia publică a cardului. Criptarea sau exportul reușit al certificatului nu dovedesc suportul pentru decriptare: cardul corespunzător trebuie să permită operația necesară cu cheia privată.

Întreabă expeditorul ce metodă a folosit. Pentru fișiere cu parolă, obține parola separat. Pentru fișiere cu certificat, conectează cardul corespunzător și cititorul compatibil; ai nevoie de cheia de criptare și PIN. Alt card sau un card doar pentru semnare nu poate decripta fișierul.

Exemplu ilustrativ de comandă — operațiunea nu a fost executată.

<GuideScreenshot src="/img/guide/windows-cli/ro/protect-decrypt.svg" alt="Decriptează un fișier primit" steps={[{"x": 20, "y": 25, "text": "Rulează comanda cu propriile fișiere. Folosește o cale nouă pentru rezultat. Introdu secretele numai în solicitarea ascunsă; înlocuiește SHA256 cu amprenta completă a certificatului de criptare."}]} />

```sh
esemnbun decrypt Contract.enc Contract-opened.pdf
esemnbun encryption-certs
esemnbun decrypt Contract.enc Contract-opened.pdf --card SHA256
```

Deschide și verifică rezultatul salvat înainte de utilizare. Criptarea compatibilă MoldSign nu autentifică conținutul: decriptarea reușită nu dovedește singură integritatea sau parola corectă.

## Distribuie certificatul tău de criptare

Implicit, comenzile pentru certificat/card folosesc un certificat de criptare. Adaugă `--card-public-key` doar pentru fluxul explicit de compatibilitate cu cheia publică a cardului. Criptarea sau exportul reușit al certificatului nu dovedesc suportul pentru decriptare: cardul corespunzător trebuie să permită operația necesară cu cheia privată.

Conectează cardul și cititorul USB compatibil. Exportul certificatului public nu necesită document sau PIN. Cardul trebuie să ofere o identitate de criptare; certificatul obișnuit de semnare nu îl înlocuiește.

Exemplu ilustrativ de comandă — operațiunea nu a fost executată.

<GuideScreenshot src="/img/guide/windows-cli/ro/protect-export.svg" alt="Distribuie certificatul tău de criptare" steps={[{"x": 20, "y": 25, "text": "Rulează comanda cu propriile fișiere. Folosește o cale nouă pentru rezultat. Introdu secretele numai în solicitarea ascunsă; înlocuiește SHA256 cu amprenta completă a certificatului de criptare."}]} />

```sh
esemnbun encryption-certs
esemnbun encryption-certs --card SHA256 --out recipient.cer
```

Distribuie numai recipient.cer; exportul nu cere PIN și nu exportă cheia privată.

## Elimină un fișier local

Doar pe desktop. Operațiunea elimină definitiv un fișier local obișnuit acceptat, după confirmare. Nu garantează ștergerea de pe SSD, din instantanee, copii de rezervă sau alte copii. Locațiile neacceptate și legăturile sunt refuzate. Furnizorii de documente mobili nu acceptă operațiunea.

Exemplu ilustrativ de comandă — operațiunea nu a fost executată.

<GuideScreenshot src="/img/guide/windows-cli/ro/protect-remove.svg" alt="Elimină un fișier local" steps={[{"x": 20, "y": 25, "text": "Rulează comanda cu propriile fișiere. Folosește o cale nouă pentru rezultat. Introdu secretele numai în solicitarea ascunsă; înlocuiește SHA256 cu amprenta completă a certificatului de criptare."}]} />

```sh
esemnbun remove-file disposable-copy.pdf --confirm-removal
```

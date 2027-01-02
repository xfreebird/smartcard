---
title: "Primii pași — Linux · Linie de comandă (CLI)"
sidebar_label: "Primii pași"
description: "Instalează, conectează cititorul și alege cardul."
pagination_prev: "platforms/linux-cli"
pagination_next: "platforms/linux-cli/signing"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Primii pași — Linux · Linie de comandă (CLI)

[Ghidurile platformei](../linux-cli.md)

Instalează, conectează cititorul și alege cardul.

## Instalează și descoperă funcțiile disponibile

CLI-ul precompilat este pentru x86-64 și, de la versiunea 0.2.28.1, pentru ARM64. Necesită Ubuntu 24.04+ sau Debian 13+ pentru DEB și Fedora 39+ pentru RPM. Arhiva TAR.GZ necesită glibc 2.38+, libstdc++ cu GLIBCXX 3.4.30+, OpenSSL 3, libxml2, zlib și pcsc-lite (`libpcsclite.so.1`). Nu este pentru Alpine/musl. Pachetul din depozitul Arch al proiectului are un minim propriu: glibc 2.39+.

Acestea sunt cele mai vechi versiuni ale bibliotecilor cu care pachetele funcționează. Compilarea din surse poate avea alte cerințe.

Alege pachetul CLI din [Descărcări](/downloads/). Exemplul folosește APT.

Adaugă mai întâi depozitul semnat. Pe Ubuntu instalează `pcscd` și `libccid`. Pe Fedora instalează `pcsc-lite` și `pcsc-lite-ccid` și folosește `dnf`. Activează `pcscd.socket`.

<GuideScreenshot src="/img/guide/linux-cli/ro/install.svg" alt="Verifică versiunea instalată" caption="Verifică versiunea instalată" steps={[{"text": "Verifică lista comenzilor disponibile.", "x": 5, "y": 71.3}]} />

```sh
sudo apt install esemnbun-cli
command -v esemnbun
esemnbun version
esemnbun capabilities --json
```

## Găsește cititorul și verifică certificatul

Introdu cardul și înlocuiește `Reader A` cu numele exact al cititorului. Verifică titularul, valabilitatea și amprenta SHA-256 înainte să semnezi. `cert` citește certificatul public de semnare fără PIN.

<GuideScreenshot src="/img/guide/linux-cli/ro/reader.svg" alt="Alege un cititor" caption="Alege un cititor" steps={[{"text": "Alege un nume nou pentru certificat.", "x": 5, "y": 65.1}]} />

```sh
esemnbun readers
esemnbun cert --reader "Reader A" --out leaf.der
```

### Citește fotografia și datele de identitate

Acest pas este opțional și separat de semnare. `card` cere numărul documentului, data nașterii și data expirării înscrise pe card. Scrie datele în formatul `ZZ LL AAAA`. Nu ai nevoie de PIN. Folosește un terminal privat, deoarece rezultatul conține date personale.

```sh
esemnbun card --reader "Reader A" --photo-out portrait.bin
```

Omite `--photo-out` dacă nu vrei să exporți fotografia. Fișierul trebuie să fie nou și păstrează imaginea originală JPEG sau JPEG 2000. Pentru `--mrz-stdin` trimite cele trei valori în ordinea de mai sus, câte una pe linie, printr-un canal de intrare privat.

### Dacă cititorul nu răspunde

Rulează `esemnbun probe` pentru un raport fără modificări pe card. Recunoașterea nu confirmă suportul pentru semnare; folosește selectorul profilului acceptat.

### Tokenuri USB

Folosește `--epass2003` sau `--safenet` ca să alegi tokenul. Mai întâi afișează certificatele cu `cert`, apoi semnează cu numele exact al cititorului și amprenta SHA-256 afișată. `--safenet` este pentru modelele SafeNet eToken IDPrime. Vezi [dispozitivele acceptate](/devices/).

```sh
esemnbun cert --epass2003 --reader "Token Reader"
esemnbun sign Contract.pdf Signed.pdf --epass2003 --reader "Token Reader" \
  --signing-certificate "<64 hexadecimal digits from cert>"
```

Ca să vezi câte încercări au rămas sau să schimbi PIN-ul tokenului, folosește aceleași opțiuni:

```sh
esemnbun pin status --safenet --reader "Token Reader" \
  --signing-certificate "<64 hexadecimal digits from cert>"
esemnbun pin change --safenet --reader "Token Reader" \
  --signing-certificate "<64 hexadecimal digits from cert>"
```

Pentru un token SafeNet IDPrime, folosește `--safenet` și la afișarea certificatelor, și la semnare. Este permis un singur selector de token. CLI cere PIN-ul tokenului prin solicitare ascunsă sau acceptă explicit `--pin-stdin`; ignoră `MSIGN_PIN` pentru tokenuri și nu folosește PIN-urile salvate în aplicația desktop. Oprește-te după o eroare sau un rezultat incert; nu există reîncercare automată.

Căile opționale SafeNet Java și ACS CryptoMate64 cu client instalat rămân experimentale: folosește `--safenet-client` sau `--cryptomate-client` împreună cu `--experimental-tokens` explicit la fiecare comandă de certificat ori semnare. Software-ul compatibil trebuie să fie deja instalat. Verifică [profilurile acceptate și limitele platformelor](/devices/).

---
title: "Primii pași — Windows · Linie de comandă (CLI)"
sidebar_label: "Primii pași"
description: "Instalează, conectează cititorul și alege cardul."
pagination_prev: "platforms/windows-cli"
pagination_next: "platforms/windows-cli/signing"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Primii pași — Windows · Linie de comandă (CLI)

[Ghidurile platformei](../windows-cli.md)

Instalează, conectează cititorul și alege cardul.

## Instalează și descoperă funcțiile disponibile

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

## Găsește cititorul și verifică certificatul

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

Rulează `esemnbun probe` pentru un raport fără modificări pe card. `--experimental-tokens` activează detectarea familiilor cunoscute de tokenuri USB. Recunoașterea nu activează semnarea.

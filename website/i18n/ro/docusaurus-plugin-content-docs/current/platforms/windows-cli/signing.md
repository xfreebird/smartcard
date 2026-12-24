---
title: "Semnează documente — Windows · Linie de comandă (CLI)"
sidebar_label: "Semnează documente"
description: "Semnează un PDF cu sau fără ștampilă vizibilă ori creează o semnătură XML."
pagination_prev: "platforms/windows-cli/setup"
pagination_next: "platforms/windows-cli/verification"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Semnează documente — Windows · Linie de comandă (CLI)

[Ghidurile platformei](../windows-cli.md) · [Instalare și conectarea cititorului](./setup.md)

Semnează un PDF cu sau fără ștampilă vizibilă ori creează o semnătură XML.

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

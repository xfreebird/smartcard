---
title: "Primii pași — Windows"
sidebar_label: "Primii pași"
description: "Instalează, conectează cititorul și alege cardul."
pagination_prev: "platforms/windows"
pagination_next: "platforms/windows/saved-cards"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Primii pași — Windows

[Ghidurile platformei](../windows.md)

Instalează, conectează cititorul și alege cardul.

## Instalează ediția potrivită

Pentru instalare independentă folosește **MSI** din [GitHub Releases](https://github.com/xfreebird/smartcard/releases/latest) sau instalează [eSemnBun din Microsoft Store](https://apps.microsoft.com/detail/9pdpr6rnt42s?hl=en-US&gl=MD). Alege arhitectura corespunzătoare calculatorului tău din fișierele versiunii. Un MSIX de dezvoltare nesemnat poate necesita un certificat de semnare și nu înlocuiește MSI-ul public.

1. Rulează MSI-ul și finalizează instalarea sau instalează din magazin.
2. Deschide **eSemnBun** din Start. Fereastra principală apare la prima pornire.
3. Conectează cititorul. miniLector folosește driverul CCID și serviciul Smart Card din Windows.
4. Introdu cardul și așteaptă încărcarea certificatului. Verifică titularul și expirarea înainte de semnare.

Dacă ai conectat mai multe carduri, alege titularul corect din carusel. Verifică valabilitatea certificatului de semnare. Fotografia apare după ce o citești sau o deblochezi. Poți semna și fără fotografie.

### Alege și examinează cardul

<GuideScreenshot src="/img/guide/windows/ro/cards-current.png" alt="Deschide Setări și alege Carduri și cititoare pentru a consulta titularul, certificatul și cititorul conectat." steps={[{"text": "Deschide Setări și alege Carduri și cititoare pentru a consulta titularul, certificatul și cititorul conectat.", "x": 49, "y": 40}, {"text": "Alege titularul dorit din carusel înainte de a semna.", "x": 30, "y": 56}]} />

### Tokenuri USB în 0.2.28

Profilurile native ePass2003 și SafeNet eToken IDPrime compatibile, inclusiv dispozitivele Fusion compatibile, pot semna direct. Verifică [profilurile și limitele](/devices/); numele modelului nu confirmă suportul. În **Semnează**, alege **Cititor de carduri sau token USB**, conectează tokenul și selectează certificatul de semnare exact înainte de a continua.

Dacă este ales **Telefon**, treci la **Cititor de carduri sau token USB** pentru un token conectat la acest calculator. Lasă tokenul conectat până la finalizarea semnării.

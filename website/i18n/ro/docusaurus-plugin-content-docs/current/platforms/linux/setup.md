---
title: "Primii pași — Linux"
sidebar_label: "Primii pași"
description: "Instalează, conectează cititorul și alege cardul."
pagination_prev: "platforms/linux"
pagination_next: "platforms/linux/saved-cards"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Primii pași — Linux

[Ghidurile platformei](../linux.md)

Instalează, conectează cititorul și alege cardul.

## Conectează cititorul

Conectează cititorul direct sau prin adaptorul USB potrivit. Detectarea cititorului și citirea certificatului nu cer PIN. O eroare a serviciului PC/SC diferă de un cititor deconectat.

<GuideScreenshot src="/img/guide/linux/ro/connect.png" alt="Conectează cititorul" steps={[{"text": "Deschide Semnează.", "x": 41, "y": 4}, {"text": "Conectează cititorul USB și citește mesajul.", "x": 50, "y": 27}]} />

### Tokenuri USB în 0.2.28

Profilurile native ePass2003 și SafeNet eToken IDPrime compatibile, inclusiv dispozitivele Fusion compatibile, pot semna direct. Verifică [profilurile și limitele](/devices/); numele modelului nu confirmă suportul. În **Semnează**, alege **Cititor de carduri sau token USB**, conectează tokenul și selectează certificatul de semnare exact înainte de a continua.

Dacă este ales **Telefon**, treci la **Cititor de carduri sau token USB** pentru un token conectat la acest calculator. Lasă tokenul conectat până la finalizarea semnării.

## Introdu cardul

Introdu actul electronic și așteaptă citirea certificatului. Verifică titularul și expirarea înainte de semnare. Nu reconecta repetat în timpul unei operații.

<GuideScreenshot src="/img/guide/linux/ro/empty.png" alt="Introdu cardul" steps={[{"text": "Introdu cardul și așteaptă titularul și expirarea.", "x": 50, "y": 27}]} />

## Alege identitatea corectă

Dacă ai conectat mai multe carduri, alege titularul corect din carusel. Verifică valabilitatea certificatului de semnare. Fotografia apare după ce o citești sau o deblochezi. Poți semna și fără fotografie.

<GuideScreenshot src="/img/guide/linux/ro/cards-current.png" alt="Deschide Preferințe din meniul aplicației, apoi Carduri și cititoare." steps={[{"text": "Alege Cititor de carduri pentru a folosi cardul conectat.", "x": 50, "y": 18}, {"text": "Alege cardul dorit din carusel.", "x": 50, "y": 34}, {"text": "Derulează pentru a vedea certificatul și cititorul conectat.", "x": 47, "y": 74}]} />

---
title: "Primii pași — Mac"
sidebar_label: "Primii pași"
description: "Instalează, conectează cititorul și alege cardul."
pagination_prev: "platforms/macos"
pagination_next: "platforms/macos/saved-cards"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Primii pași — Mac

[Ghidurile platformei](../macos.md)

Instalează, conectează cititorul și alege cardul.

## Instalează aplicația și conectează cititorul

Instalează eSemnBun din Mac App Store ori deschide [fișierul DMG](/downloads/), trage eSemnBun în Aplicații și deschide copia instalată. Ambele ediții includ MCP. Pentru comenzi în terminal, instalează [CLI separat](../macos-cli.md).

Pentru a semna, ai nevoie de macOS 15 sau mai nou, de un act de identitate electronic acceptat și de PIN-ul său de semnare. Pentru **Cititor de carduri sau token USB**, conectează la Mac un cititor USB compatibil, cu un adaptor USB-C dacă este necesar. Pentru **Telefon**, asociază un telefon care poate folosi cardul prin NFC sau printr-un cititor compatibil.

Atât ediția Mac App Store, cât și ediția independentă detectează cititoarele USB compatibile și cardurile introduse cât timp eSemnBun este pornit. Ediția Mac App Store permite și folosirea site-urilor compatibile într-un browser extern; Browser-ul integrat este opțional.

<GuideScreenshot src="/img/guide/macos/ro/connect.png" alt="Instalează aplicația și conectează cititorul" steps={[{"x": 5, "y": 12, "text": "Deschide Semnează în bara laterală."}, {"x": 59, "y": 26, "text": "Conectează cititorul USB. Ecranul se schimbă după detectarea lui."}]} />

### Tokenuri USB în 0.2.28

Profilurile native ePass2003 și SafeNet eToken IDPrime compatibile, inclusiv dispozitivele Fusion compatibile, pot semna direct. Verifică [profilurile și limitele](/devices/); numele modelului nu confirmă suportul. În **Semnează**, alege **Cititor de carduri sau token USB**, conectează tokenul și selectează certificatul de semnare exact înainte de a continua.

Dacă este ales **Telefon**, treci la **Cititor de carduri sau token USB** pentru un token conectat la acest calculator. Lasă tokenul conectat până la finalizarea semnării.

## Introdu cardul

Certificatul se citește fără PIN. Așteaptă afișarea titularului și a expirării înainte de semnare. Cheia privată de semnare rămâne pe card.

<GuideScreenshot src="/img/guide/macos/ro/empty-reader.png" alt="Introdu cardul" steps={[{"x": 59, "y": 26, "text": "Introdu cardul în cititorul detectat și lasă-l conectat."}]} />

## Alege identitatea și verifică certificatul

Verifică numele și certificatul cardului ales pentru semnare. Pe card apare o siluetă până când citești sau deblochezi fotografia. În **Setări → Carduri și tokenuri → Dispozitive conectate** poți consulta alt card sau token fără a schimba selecția pentru semnare. Pentru a reciti cardul, așteaptă încheierea operațiunii curente și folosește butonul din dreapta sus sau meniul contextual al cardului.

<GuideScreenshot src="/img/guide/macos/ro/cards-current.png" alt="Deschide Card în bara laterală pentru a verifica titularul și certificatul de semnare." steps={[{"text": "Deschide Card în bara laterală pentru a verifica titularul și certificatul de semnare.", "x": 10, "y": 31}, {"text": "Deschide Certificat de semnare pentru a verifica data expirării.", "x": 63, "y": 22}]} />

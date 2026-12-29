---
title: "Primii pași — iPad"
sidebar_label: "Primii pași"
description: "Instalează, conectează cititorul și alege cardul."
pagination_prev: "platforms/ipad"
pagination_next: "platforms/ipad/saved-cards"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Primii pași — iPad

[Ghidurile platformei](../ipad.md)

Instalează, conectează cititorul și alege cardul.

## Conectează cititorul și introdu cardul

Ai nevoie de o carte de identitate electronică moldovenească activă, cu certificat de semnare valabil și PIN-ul de semnare.

### Semnează cu un cititor USB

Pentru USB, conectează cititorul prin [adaptorul](/devices) potrivit, alege **Cititor de carduri sau token USB** în **Semnează** și introdu cardul. Dacă sunt mai multe carduri conectate, selectează titularul dorit înainte de a continua.

<GuideScreenshot src="/img/guide/ipad/ro/reader-sign.png" alt="Ecranul Semnează cu cititorul de carduri USB selectat" steps={[{"text": "După ce introduci cardul, verifică dacă apare numele titularului.", "x": 43, "y": 35}]} />

### Tokenuri USB în 0.2.28

Profilurile native ePass2003 și SafeNet eToken IDPrime compatibile, inclusiv dispozitivele Fusion compatibile, pot semna direct. Verifică [profilurile și limitele](/devices/); numele modelului nu confirmă suportul. În **Semnează**, alege **Cititor de carduri sau token USB**, conectează tokenul și selectează certificatul de semnare exact înainte de a continua.

Tokenurile USB folosesc această opțiune USB, nu NFC. Pe iPhone sau Android, NFC rămâne disponibil pentru un eID compatibil; pe iPad folosește o conexiune USB compatibilă. Lasă tokenul conectat până la finalizarea semnării.

## Alege identitatea care va semna

Dacă pe ecranul **Semnează** apare un card, verifică numele titularului înainte de a semna. Pentru a vedea dacă ai salvat PIN-ul sau pentru a consulta certificatul de semnătură, deschide **Setări → Carduri și dispozitive** și apasă pe un card înregistrat. Poți consulta un alt card fără a schimba cardul ales pentru semnare.

<GuideScreenshot src="/img/guide/ipad/ro/cards-current.png" alt="Alege un card conectat pentru semnare" caption="Alege un card conectat pentru semnare" steps={[{"text": "Verifică cardul pentru semnare înainte de a continua.", "x": 44, "y": 35}]} />

<GuideScreenshot src="/img/guide/ipad/ro/batch-current.png" alt="Verifică documentul ales înainte de a apăsa Continuă." steps={[{"text": "Verifică documentul ales înainte de a apăsa Continuă.", "x": 37, "y": 18}]} />

<GuideScreenshot src="/img/guide/ipad/ro/consent-current.png" alt="Verifică titularul cardului și site-ul înainte să aprobi semnarea." steps={[{"text": "Verifică titularul cardului și site-ul înainte să aprobi semnarea.", "x": 34, "y": 62}]} />

## Folosește ferestrele iPad și Fișiere alături de semnare

Ghidul folosește capturi iPad native, nu imagini de telefon mărite. Aspectul urmează lățimea ferestrei. Într-o fereastră largă, cardul și comenzile fișierelor pot rămâne vizibile împreună; într-una îngustă, navigarea devine compactă. Deschide Fișiere alături de eSemnBun și alege sau trage documentele unde sistemul permite. Mărește fereastra ori derulează dacă o comandă este ascunsă. Păstrează aplicația activă pentru cererile web. Capturile arată fereastra portret nativă, nu verificarea tuturor gesturilor de multitasking.

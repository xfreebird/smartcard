---
title: "Primii pași — iPhone"
sidebar_label: "Primii pași"
description: "Instalează aplicația și configurează NFC sau un cititor USB."
pagination_prev: "platforms/ios"
pagination_next: "platforms/ios/saved-cards"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Primii pași — iPhone

[Ghidurile platformei](../ios.md)

Instalează aplicația și configurează NFC sau un cititor USB.

## Folosește NFC sau un cititor USB

Instalează [eSemnBun](/downloads/) și deschide **Semnează**. Poți alege metoda înainte să selectezi documentul.

În **Semnează**, alege **NFC** pentru un card fără contact. Alege mai întâi documentul. Verifică fișierele și confirmă PIN-ul, apoi ține cardul nemișcat lângă dispozitiv când ți se cere. O singură citire acoperă întregul lot. **Citește cardul** deschide fluxul opțional pentru fotografie și date.

<GuideScreenshot src="/img/guide/iphone/ro/nfc-sign.png" alt="Semnare prin NFC" caption="Semnare prin NFC" steps={[{"text": "Alege un document pentru a începe semnarea.", "x": 48, "y": 86}]} />

### Semnează cu un cititor USB

Pentru USB, conectează cititorul prin [adaptorul](/devices) potrivit, alege **Cititor de carduri sau token USB** în **Semnează** și introdu cardul. Dacă sunt mai multe carduri conectate, selectează titularul dorit înainte de a continua.

<GuideScreenshot src="/img/guide/iphone/ro/reader-sign.png" alt="Ecranul Semnează cu cititorul de carduri USB selectat" steps={[{"text": "După ce introduci cardul, verifică dacă apare numele titularului.", "x": 38, "y": 24}]} />

### Tokenuri USB în 0.2.28

Profilurile native ePass2003 și SafeNet eToken IDPrime compatibile, inclusiv dispozitivele Fusion compatibile, pot semna direct. Verifică [profilurile și limitele](/devices/); numele modelului nu confirmă suportul. În **Semnează**, alege **Cititor de carduri sau token USB**, conectează tokenul și selectează certificatul de semnare exact înainte de a continua.

Tokenurile USB folosesc această opțiune USB, nu NFC. Pe iPhone sau Android, NFC rămâne disponibil pentru un eID compatibil; pe iPad folosește o conexiune USB compatibilă. Lasă tokenul conectat până la finalizarea semnării.

## Alege identitatea care va semna

Primul card înregistrat cu certificat de semnare devine cardul implicit. Adăugarea altor carduri nu schimbă alegerea. **Semnează** și **Browser** folosesc aceeași metodă de semnare și același card.

Dacă pe ecranul **Semnează** apare un card, verifică numele titularului înainte de a semna. Pentru a vedea dacă ai salvat PIN-ul sau pentru a consulta certificatul de semnătură, deschide **Setări → Carduri și dispozitive** și apasă pe un card înregistrat. Poți consulta un alt card fără a schimba cardul ales pentru semnare. NFC și USB folosesc același PIN salvat pentru acel card.

<GuideScreenshot src="/img/guide/iphone/ro/cards-current.png" alt="Alege un card conectat pentru semnare" caption="Alege un card conectat pentru semnare" steps={[{"text": "Verifică cardul pentru semnare înainte de a continua.", "x": 18, "y": 23}]} />

<GuideScreenshot src="/img/guide/iphone/ro/batch-current.png" alt="Verifică documentul ales înainte de a apăsa Continuă." steps={[{"text": "Verifică documentul ales înainte de a apăsa Continuă.", "x": 37, "y": 34}]} />

## Folosește o fereastră iPhone mai mică sau mai largă

În portret sunt folosite file compacte. Rotește telefonul sau extinde dispozitivul/fereastra acceptată pentru mai mult spațiu la card și fișiere. Derulează pentru opțiuni și verificarea PIN când tastatura reduce spațiul. Postura și rotația depind de iOS; o postură pliabilă nu este identică automat cu un telefon în peisaj.

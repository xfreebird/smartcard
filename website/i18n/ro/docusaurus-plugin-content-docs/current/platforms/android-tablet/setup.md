---
title: "Primii pași — Tabletă Android"
sidebar_label: "Primii pași"
description: "Instalează aplicația și configurează NFC sau un cititor USB."
pagination_prev: "platforms/android-tablet"
pagination_next: "platforms/android-tablet/saved-cards"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Primii pași — Tabletă Android

[Ghidurile platformei](../android-tablet.md)

Instalează aplicația și configurează NFC sau un cititor USB.

## Folosește NFC sau un cititor USB

Instalează [eSemnBun](/downloads/) și deschide **Semnează**. Poți alege metoda înainte să selectezi documentul.

În **Semnează**, alege **NFC** pentru un card fără contact. Alege mai întâi documentul. Verifică fișierele și confirmă PIN-ul, apoi ține cardul nemișcat lângă dispozitiv când ți se cere. O singură citire acoperă întregul lot. **Citește cardul** deschide fluxul opțional pentru fotografie și date.

<GuideScreenshot src="/img/guide/android-tablet/ro/nfc-sign.png" alt="Semnare prin NFC" caption="Semnare prin NFC" steps={[{"text": "Alege un document pentru a începe semnarea.", "x": 48, "y": 93}]} />

### Semnează cu un cititor USB

Pentru USB, conectează cititorul prin [adaptorul](/devices) potrivit, alege **Cititor de carduri sau token USB** în **Semnează** și introdu cardul. Dacă sunt mai multe carduri conectate, selectează titularul dorit înainte de a continua.

<GuideScreenshot src="/img/guide/android-tablet/ro/reader-sign.png" alt="Ecranul Semnează cu cititorul de carduri USB selectat" steps={[{"text": "Verifică titularul și apasă Vezi pentru a deschide datele salvate.", "x": 65, "y": 29}]} />

### Tokenuri USB în 0.2.28

Profilurile native ePass2003 și SafeNet eToken IDPrime compatibile, inclusiv dispozitivele Fusion compatibile, pot semna direct. Verifică [profilurile și limitele](/devices/); numele modelului nu confirmă suportul. În **Semnează**, alege **Cititor de carduri sau token USB**, conectează tokenul și selectează certificatul de semnare exact înainte de a continua.

Tokenurile USB folosesc această opțiune USB, nu NFC. Pe iPhone sau Android, NFC rămâne disponibil pentru un eID compatibil; pe iPad folosește o conexiune USB compatibilă. Lasă tokenul conectat până la finalizarea semnării.

## Consultă sau recitește cardul

Alege un card în [**Setări → Carduri și dispozitive**](../android-tablet/saved-cards.md) pentru a verifica certificatul, a adăuga fotografia sau a gestiona PIN-ul salvat. Poți sări peste fotografie și să semnezi imediat.

<GuideScreenshot src="/img/guide/android-tablet/ro/card.png" alt="Certificat de semnare" caption="Certificat de semnare" steps={[{"text": "Verifică data expirării certificatului.", "x": 16, "y": 80}]} />

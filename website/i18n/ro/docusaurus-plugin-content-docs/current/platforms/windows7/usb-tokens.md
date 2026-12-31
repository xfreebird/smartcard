---
title: "Semnează cu un token USB — Windows 7, 8 și 8.1"
sidebar_label: "Semnează cu un token USB"
sidebar_position: 3
description: "Folosește ePass2003 sau SafeNet eToken ca să semnezi documente și să intri pe site-uri."
pagination_prev: "platforms/windows7/signing"
pagination_next: "platforms/windows7/phone"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Semnează cu un token USB

Folosește ePass2003 sau SafeNet eToken ca să semnezi documente și să intri pe site-uri.

<div className="guide-needs">

**Ai nevoie de**

- Un token ePass2003 sau SafeNet eToken (IDPrime) cu certificat de semnare
- PIN-ul tokenului

</div>

> **Pe Windows 7, SafeNet are nevoie de driverul său.** Dacă lipsește, aplicația îți spune și îți dă linkul de descărcare.

<GuideScreenshot src="/img/guide/windows7/ro/sign-token.png" alt="Semnează cu un token USB" steps={[{"x": 43.9, "y": 17.3, "w": 30.7, "h": 26.2, "text": "Verifică numele de pe token. Dacă ai conectat mai multe, treci de la unul la altul cu săgeata sau glisând."}, {"x": 81, "y": 92.2, "w": 16.3, "h": 5.4, "text": "Adaugă documentul și apasă **Semnează**, la fel ca în cazul cardului."}]} />

Cu tokenul poți:

- [Să semnezi documente](./signing.md)
- [Să intri cu MPass și să semnezi pe site-uri](./browser.md)
- [Să salvezi sau să schimbi PIN-ul](./pin.md)

## Tokenul nu apare
1. Deschide setările pentru tokenuri USB și verifică dacă **Tokenuri USB** este activat.
2. Scoate tokenul, așteaptă câteva secunde și conectează-l din nou.
3. Verifică dacă modelul este în lista de [dispozitive acceptate](/devices/). Două tokenuri cu același nume pot funcționa diferit.

<GuideScreenshot src="/img/guide/windows7/ro/tokens.png" alt="Tokenul nu apare" steps={[{"x": 25.7, "y": 26.2, "w": 64.8, "h": 9.2, "text": "Activează tokenurile USB."}]} />

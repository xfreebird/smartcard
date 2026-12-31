---
title: "Semnează cu un token USB — Linux"
sidebar_label: "Semnează cu un token USB"
sidebar_position: 3
description: "Folosește ePass2003 sau SafeNet eToken ca să semnezi documente și să intri pe site-uri."
pagination_prev: "platforms/linux/signing"
pagination_next: "platforms/linux/phone"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Semnează cu un token USB

Folosește ePass2003 sau SafeNet eToken ca să semnezi documente și să intri pe site-uri.

<div className="guide-needs">

**Ai nevoie de**

- Un token ePass2003 sau SafeNet eToken (IDPrime) cu certificat de semnare
- PIN-ul tokenului

</div>

<GuideScreenshot src="/img/guide/linux/ro/sign-token.png" alt="Semnează cu un token USB" steps={[{"x": 36.3, "y": 6.8, "w": 27.3, "h": 25.5, "text": "Verifică numele de pe token. Dacă ai conectat mai multe, treci de la unul la altul cu săgeata sau glisând."}, {"x": 87.5, "y": 92.8, "w": 12.0, "h": 5.9, "text": "Adaugă documentul și apasă **Semnează**, la fel ca în cazul cardului."}]} />

Cu tokenul poți:

- [Să semnezi documente](./signing.md)
- [Să intri cu MPass și să semnezi pe site-uri](./browser.md)
- [Să salvezi sau să schimbi PIN-ul](./pin.md)

## Tokenul nu apare
1. Deschide setările pentru tokenuri USB și verifică dacă **Tokenuri USB** este activat.
2. Scoate tokenul, așteaptă câteva secunde și conectează-l din nou.
3. Verifică dacă modelul este în lista de [dispozitive acceptate](/devices/). Două tokenuri cu același nume pot funcționa diferit.

<GuideScreenshot src="/img/guide/linux/ro/tokens.png" alt="Tokenul nu apare" steps={[{"x": 30, "y": 23.3, "w": 40, "h": 10.8, "text": "Activează tokenurile USB."}]} />

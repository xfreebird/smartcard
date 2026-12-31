---
title: "Semnează cu un token USB — iPad"
sidebar_label: "Semnează cu un token USB"
sidebar_position: 3
description: "Folosește ePass2003 sau SafeNet eToken ca să semnezi documente și să intri pe site-uri."
pagination_prev: "platforms/ipad/signing"
pagination_next: "platforms/ipad/computer"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Semnează cu un token USB

Folosește ePass2003 sau SafeNet eToken ca să semnezi documente și să intri pe site-uri.

<div className="guide-needs">

**Ai nevoie de**

- Un token ePass2003 sau SafeNet eToken (IDPrime) cu certificat de semnare
- PIN-ul tokenului

</div>

Conectează tokenul la portul USB, cu adaptor dacă e nevoie, și alege **Cititor de carduri sau token USB** în **Semnează**.

<GuideScreenshot src="/img/guide/ipad/ro/sign-token.png" alt="Semnează cu un token USB" steps={[{"x": 17, "y": 31.5, "w": 66, "h": 5.5, "text": "Verifică numele de pe token. Dacă ai conectat mai multe, treci de la unul la altul cu săgeata sau glisând."}, {"x": 16.5, "y": 87, "w": 67.0, "h": 5.5, "text": "Adaugă documentul și apasă **Continuă**, la fel ca în cazul cardului."}]} />

Cu tokenul poți:

- [Să semnezi documente](./signing.md)
- [Să intri cu MPass și să semnezi pe site-uri](./browser.md)
- [Să salvezi sau să schimbi PIN-ul](./pin.md)

## Tokenul nu apare
1. Deschide setările pentru tokenuri USB și verifică dacă **Tokenuri USB** este activat.
2. Scoate tokenul, așteaptă câteva secunde și conectează-l din nou.
3. Verifică dacă modelul este în lista de [dispozitive acceptate](/devices/). Două tokenuri cu același nume pot funcționa diferit.

<GuideScreenshot src="/img/guide/ipad/ro/tokens.png" alt="Tokenul nu apare" steps={[{"x": 2.5, "y": 11, "w": 95.0, "h": 6.5, "text": "Activează tokenurile USB."}]} />

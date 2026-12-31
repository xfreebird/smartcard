---
title: "Intră și semnează pe site-uri — Mac"
sidebar_label: "Intră și semnează pe site-uri"
sidebar_position: 7
description: "Folosește cardul sau tokenul cu MPass, MSign, EVO și alte servicii publice."
pagination_prev: "platforms/macos/verification"
pagination_next: "platforms/macos/pin"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Intră și semnează pe site-uri

Folosește cardul sau tokenul cu MPass, MSign, EVO și alte servicii publice.

<div className="guide-needs">

**Ai nevoie de**

- Cardul sau tokenul, [pregătit](./setup.md)
- PIN-ul lui

</div>

Poți folosi browserul din eSemnBun sau pe cel obișnuit, de exemplu Chrome, Firefox sau Edge.

<GuideScreenshot src="/img/guide/macos/ro/browser.png" alt="Intră și semnează pe site-uri" steps={[{"x": 1.2, "y": 21.5, "w": 16.4, "h": 3.7, "text": "Deschide **Browser**."}, {"x": 70.44, "y": 26.69, "w": 6.8, "h": 12.99, "text": "Alege serviciul sau scrie adresa lui."}]} />

1. Pe site, alege autentificarea sau semnarea cu **semnătura electronică**.
2. eSemnBun arată cine cere semnătura și ce urmează să fie semnat.

<GuideScreenshot src="/img/guide/macos/ro/browser-consent.png" alt="Intră și semnează pe site-uri" steps={[{"x": 33.73, "y": 8.97, "w": 24.16, "h": 5.32, "text": "Verifică site-ul."}, {"x": 14.47, "y": 30.56, "w": 17.63, "h": 3.65, "text": "Verifică documentul."}, {"x": 66.66, "y": 84.23, "w": 26.15, "h": 7.28, "text": "Continuă doar dacă tu ai pornit acțiunea. Apoi introdu PIN-ul și revino pe site."}]} />

## Folosește browserul obișnuit
Lasă eSemnBun pornit și verifică în setări dacă legătura cu browserul este activată.

<GuideScreenshot src="/img/guide/macos/ro/browser-settings.png" alt="Folosește browserul obișnuit" steps={[]} />

| Ce se întâmplă | Ce faci |
| --- | --- |
| Site-ul nu găsește cardul | Conectează cardul, apoi reîncarcă pagina. Dacă browserul cere acces la rețeaua locală, acceptă. |
| Alt program folosește conexiunea | Închide MoldSign, apoi încearcă din nou. |
| Tot nu merge | Deschide site-ul în pagina **Browser** din eSemnBun. |

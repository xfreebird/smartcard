---
title: "Intră și semnează pe site-uri — Linux"
sidebar_label: "Intră și semnează pe site-uri"
sidebar_position: 7
description: "Folosește cardul sau tokenul cu MPass, MSign, EVO și alte servicii publice."
pagination_prev: "platforms/linux/verification"
pagination_next: "platforms/linux/pin"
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

<GuideScreenshot src="/img/guide/linux/ro/browser.png" alt="Intră și semnează pe site-uri" steps={[{"x": 60.1, "y": 0.4, "w": 8.6, "h": 4.8, "text": "Deschide **Browser**."}, {"x": 23.2, "y": 38.7, "w": 26.5, "h": 7.0, "text": "Alege serviciul sau scrie adresa lui."}]} />

1. Pe site, alege autentificarea sau semnarea cu **semnătura electronică**.
2. eSemnBun arată cine cere semnătura și ce urmează să fie semnat.

<GuideScreenshot src="/img/guide/linux/ro/browser-consent.png" alt="Intră și semnează pe site-uri" steps={[{"x": 37.5, "y": 35.2, "w": 25.0, "h": 4.6, "text": "Verifică site-ul."}, {"x": 40.55, "y": 45.79, "w": 6.98, "h": 1.51, "text": "Verifică documentul."}, {"x": 49.9, "y": 58.9, "w": 13.3, "h": 6.5, "text": "Continuă doar dacă tu ai pornit acțiunea. Apoi introdu PIN-ul și revino pe site."}]} />

## Folosește browserul obișnuit
Lasă eSemnBun pornit și verifică în setări dacă legătura cu browserul este activată.

<GuideScreenshot src="/img/guide/linux/ro/browser-settings.png" alt="Folosește browserul obișnuit" steps={[]} />

| Ce se întâmplă | Ce faci |
| --- | --- |
| Site-ul nu găsește cardul | Conectează cardul, apoi reîncarcă pagina. Dacă browserul cere acces la rețeaua locală, acceptă. |
| Alt program folosește conexiunea | Închide MoldSign, apoi încearcă din nou. |
| Tot nu merge | Deschide site-ul în pagina **Browser** din eSemnBun. |

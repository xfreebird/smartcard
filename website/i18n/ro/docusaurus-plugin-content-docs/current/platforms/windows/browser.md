---
title: "Intră și semnează pe site-uri — Windows"
sidebar_label: "Intră și semnează pe site-uri"
sidebar_position: 7
description: "Folosește cardul sau tokenul cu MPass, MSign, EVO și alte servicii publice."
pagination_prev: "platforms/windows/verification"
pagination_next: "platforms/windows/pin"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Intră și semnează pe site-uri

Folosește cardul sau tokenul cu MPass, MSign, EVO și alte servicii publice.

<div className="guide-needs">

**Ai nevoie de**

- Cardul sau tokenul, [pregătit](./setup.md)
- PIN-ul lui

</div>

Poți folosi browserul din eSemnBun sau pe cel obișnuit, de exemplu Edge, Chrome sau Firefox.

<GuideScreenshot src="/img/guide/windows/ro/browser.png" alt="Intră și semnează pe site-uri" steps={[{"x": 0.5, "y": 24.8, "w": 16.6, "h": 4.6, "text": "Deschide **Browser**."}, {"x": 25.5, "y": 44.7, "w": 33.2, "h": 7.8, "text": "Alege serviciul sau scrie adresa lui."}]} />

1. Pe site, alege autentificarea sau semnarea cu **semnătura electronică**.
2. eSemnBun arată cine cere semnătura și ce urmează să fie semnat.

<GuideScreenshot src="/img/guide/windows/ro/browser-consent.png" alt="Intră și semnează pe site-uri" steps={[{"x": 16.54, "y": 29.84, "w": 15.79, "h": 3.84, "text": "Verifică site-ul."}, {"x": 5.99, "y": 36.38, "w": 15.83, "h": 3.58, "text": "Verifică documentul."}, {"x": 68.6, "y": 84.6, "w": 26.0, "h": 9.3, "text": "Continuă doar dacă tu ai pornit acțiunea. Apoi introdu PIN-ul și revino pe site."}]} />

## Folosește browserul obișnuit
Lasă eSemnBun pornit și verifică în setări dacă legătura cu browserul este activată.

<GuideScreenshot src="/img/guide/windows/ro/browser-settings.png" alt="Folosește browserul obișnuit" steps={[]} />

| Ce se întâmplă | Ce faci |
| --- | --- |
| Site-ul nu găsește cardul | Conectează cardul, apoi reîncarcă pagina. Dacă browserul cere acces la rețeaua locală, acceptă. |
| Alt program folosește conexiunea | Închide MoldSign, apoi încearcă din nou. |
| Tot nu merge | Deschide site-ul în pagina **Browser** din eSemnBun. |

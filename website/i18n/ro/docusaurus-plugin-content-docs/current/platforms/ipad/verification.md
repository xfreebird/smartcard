---
title: "Verifică un document semnat — iPad"
sidebar_label: "Verifică un document semnat"
sidebar_position: 6
description: "Vezi cine a semnat documentul, când și dacă a fost modificat după aceea."
pagination_prev: "platforms/ipad/stamp"
pagination_next: "platforms/ipad/browser"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';
import GuideAnimation from '@site/src/components/GuideAnimation';

# Verifică un document semnat

Vezi cine a semnat documentul, când și dacă a fost modificat după aceea.

<div className="guide-needs">

**Ai nevoie de**

- Fișierul semnat. Nu ai nevoie de card, PIN sau internet

</div>

<GuideAnimation src="/img/guide/ipad/ro/verify.gif" alt="Vezi cine a semnat documentul, când și dacă a fost modificat după aceea." />

<GuideScreenshot src="/img/guide/ipad/ro/verify-empty.png" alt="Verifică un document semnat" steps={[{"x": 34.5, "y": 93.5, "w": 12.0, "h": 5.0, "text": "Deschide **Verifică**."}, {"x": 9.5, "y": 87, "w": 81.5, "h": 5.5, "text": "Alege documentul semnat."}]} />

<GuideScreenshot src="/img/guide/ipad/ro/verify.png" alt="Verifică un document semnat" steps={[{"x": 11.5, "y": 13.5, "w": 77.0, "h": 5.5, "text": "Citește rezultatul."}, {"x": 11.5, "y": 21.5, "w": 77.0, "h": 6.5, "text": "Deschide un semnatar ca să vezi detaliile."}]} />

## Ce înseamnă rezultatul
| Rezultat | Ce înseamnă | Ce faci |
| --- | --- | --- |
| Validă | Semnătura este autentică, iar documentul nu a fost modificat. | Verifică dacă semnatarul este persoana așteptată. |
| Nevalidă | Documentul a fost modificat după semnare sau semnătura este deteriorată. | Nu te baza pe el. Cere din nou documentul. |
| Neconfirmată | Semnătura poate fi bună, dar aplicația nu poate confirma emitentul sau are nevoie de fișierul original. | Citește explicația afișată, iar pentru fișiere .xml vezi secțiunea următoare. |
| Fără semnătură | Fișierul nu are semnătură electronică. O semnătură scanată sau imaginea unei ștampile nu contează. | Cere fișierul semnat. |

<GuideScreenshot src="/img/guide/ipad/ro/verify-invalid.png" alt="Ce înseamnă rezultatul" steps={[{"x": 11.5, "y": 13.5, "w": 77.0, "h": 5.5, "text": "Exemplu de document modificat după semnare."}]} />

## Verifică o semnătură .xml
Fișierul .xml conține doar semnătura. Când aplicația cere documentul original, alege exact fișierul care a fost semnat, nemodificat.

> Verificarea se face fără internet. Ea nu arată dacă certificatul a fost anulat ulterior.

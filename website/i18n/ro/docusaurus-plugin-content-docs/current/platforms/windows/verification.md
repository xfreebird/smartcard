---
title: "Verifică un document semnat — Windows"
sidebar_label: "Verifică un document semnat"
sidebar_position: 6
description: "Vezi cine a semnat documentul, când și dacă a fost modificat după aceea."
pagination_prev: "platforms/windows/stamp"
pagination_next: "platforms/windows/browser"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';
import GuideAnimation from '@site/src/components/GuideAnimation';

# Verifică un document semnat

Vezi cine a semnat documentul, când și dacă a fost modificat după aceea.

<div className="guide-needs">

**Ai nevoie de**

- Fișierul semnat. Nu ai nevoie de card, PIN sau internet

</div>

<GuideAnimation src="/img/guide/windows/ro/verify.gif" alt="Vezi cine a semnat documentul, când și dacă a fost modificat după aceea." />

<GuideScreenshot src="/img/guide/windows/ro/verify-empty.png" alt="Verifică un document semnat" steps={[{"x": 0.5, "y": 15.6, "w": 16.6, "h": 4.6, "text": "Deschide **Verifică**."}, {"x": 55.21, "y": 26.9, "w": 7.01, "h": 2.08, "text": "Alege documentul semnat."}]} />

<GuideScreenshot src="/img/guide/windows/ro/verify.png" alt="Verifică un document semnat" steps={[{"x": 19.6, "y": 37.6, "w": 40.0, "h": 5.6, "text": "Citește rezultatul."}, {"x": 19.8, "y": 52.4, "w": 77.4, "h": 28.2, "text": "Deschide un semnatar ca să vezi detaliile."}]} />

## Ce înseamnă rezultatul
| Rezultat | Ce înseamnă | Ce faci |
| --- | --- | --- |
| Validă | Semnătura este autentică, iar documentul nu a fost modificat. | Verifică dacă semnatarul este persoana așteptată. |
| Nevalidă | Documentul a fost modificat după semnare sau semnătura este deteriorată. | Nu te baza pe el. Cere din nou documentul. |
| Neconfirmată | Semnătura poate fi bună, dar aplicația nu poate confirma emitentul sau are nevoie de fișierul original. | Citește explicația afișată, iar pentru fișiere .xml vezi secțiunea următoare. |
| Fără semnătură | Fișierul nu are semnătură electronică. O semnătură scanată sau imaginea unei ștampile nu contează. | Cere fișierul semnat. |

<GuideScreenshot src="/img/guide/windows/ro/verify-invalid.png" alt="Ce înseamnă rezultatul" steps={[{"x": 19.6, "y": 37.6, "w": 40.0, "h": 5.6, "text": "Exemplu de document modificat după semnare."}]} />

## Verifică o semnătură .xml
Fișierul .xml conține doar semnătura. Când aplicația cere documentul original, alege exact fișierul care a fost semnat, nemodificat.

> Verificarea se face fără internet. Ea nu arată dacă certificatul a fost anulat ulterior.

---
title: "Verifică un document semnat — Mac"
sidebar_label: "Verifică un document semnat"
sidebar_position: 6
description: "Vezi cine a semnat documentul, când și dacă a fost modificat după aceea."
pagination_prev: "platforms/macos/stamp"
pagination_next: "platforms/macos/browser"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Verifică un document semnat

Vezi cine a semnat documentul, când și dacă a fost modificat după aceea.

<div className="guide-needs">

**Ai nevoie de**

- Fișierul semnat. Nu ai nevoie de card, PIN sau internet

</div>

<GuideScreenshot src="/img/guide/macos/ro/verify.png" alt="Verifică un document semnat" steps={[{"x": 9.59, "y": 2.34, "w": 4.96, "h": 1.86, "text": "Deschide Verifică."}, {"x": 45.05, "y": 11.24, "w": 10.33, "h": 2.67, "text": "Alege documentul semnat."}, {"text": "Citește rezultatul."}, {"text": "Deschide un semnatar ca să vezi detaliile."}]} />

## Ce înseamnă rezultatul
| Rezultat | Ce înseamnă | Ce faci |
| --- | --- | --- |
| Validă | Semnătura este autentică, iar documentul nu a fost modificat. | Verifică dacă semnatarul este persoana așteptată. |
| Nevalidă | Documentul a fost modificat după semnare sau semnătura este deteriorată. | Nu te baza pe el. Cere din nou documentul. |
| Neconfirmată | Semnătura poate fi bună, dar aplicația nu poate confirma emitentul sau are nevoie de fișierul original. | Citește explicația afișată, iar pentru fișiere .xml vezi secțiunea următoare. |
| Fără semnătură | Fișierul nu are semnătură electronică. O semnătură scanată sau imaginea unei ștampile nu contează. | Cere fișierul semnat. |

<GuideScreenshot src="/img/guide/macos/ro/verify-invalid.png" alt="Ce înseamnă rezultatul" steps={[{"text": "Exemplu de document modificat după semnare."}]} />

## Verifică o semnătură .xml
Fișierul .xml conține doar semnătura. Când aplicația cere documentul original, alege exact fișierul care a fost semnat, nemodificat.

> Verificarea se face fără internet. Ea nu arată dacă certificatul a fost anulat ulterior.

---
title: "Verifică un document semnat — Mac"
sidebar_label: "Verifică un document semnat"
sidebar_position: 6
description: "Vezi cine a semnat documentul, când și dacă a fost modificat după aceea."
pagination_prev: "platforms/macos/stamp"
pagination_next: "platforms/macos/browser"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';
import GuideAnimation from '@site/src/components/GuideAnimation';

# Verifică un document semnat

Vezi cine a semnat documentul, când și dacă a fost modificat după aceea.

<div className="guide-needs">

**Ai nevoie de**

- Fișierul semnat. Nu ai nevoie de card, PIN sau internet

</div>

<GuideAnimation src="/img/guide/macos/ro/verify.gif" alt="Vezi cine a semnat documentul, când și dacă a fost modificat după aceea." />

<GuideScreenshot src="/img/guide/macos/ro/verify-empty.png" alt="Verifică un document semnat" steps={[{"x": 1.2, "y": 13.8, "w": 16.4, "h": 3.7, "text": "Deschide **Verifică**."}, {"x": 55.51, "y": 26.22, "w": 7.88, "h": 2.22, "text": "Alege documentul semnat."}]} />

<GuideScreenshot src="/img/guide/macos/ro/verify.png" alt="Verifică un document semnat" steps={[{"x": 30.6, "y": 26.8, "w": 30.0, "h": 7.6, "text": "Citește rezultatul."}, {"x": 30.8, "y": 35.1, "w": 57.2, "h": 8.6, "text": "Deschide un semnatar ca să vezi detaliile."}]} />

## Ce înseamnă rezultatul
| Rezultat | Ce înseamnă | Ce faci |
| --- | --- | --- |
| Validă | Semnătura este autentică, iar documentul nu a fost modificat. | Verifică dacă semnatarul este persoana așteptată. |
| Nevalidă | Documentul a fost modificat după semnare sau semnătura este deteriorată. | Nu te baza pe el. Cere din nou documentul. |
| Neconfirmată | Semnătura poate fi bună, dar aplicația nu poate confirma emitentul sau are nevoie de fișierul original. | Citește explicația afișată, iar pentru fișiere .xml vezi secțiunea următoare. |
| Fără semnătură | Fișierul nu are semnătură electronică. O semnătură scanată sau imaginea unei ștampile nu contează. | Cere fișierul semnat. |

<GuideScreenshot src="/img/guide/macos/ro/verify-invalid.png" alt="Ce înseamnă rezultatul" steps={[{"x": 30.6, "y": 26.8, "w": 30.0, "h": 7.6, "text": "Exemplu de document modificat după semnare."}]} />

## Verifică o semnătură .xml
Fișierul .xml conține doar semnătura. Când aplicația cere documentul original, alege exact fișierul care a fost semnat, nemodificat.

> Verificarea se face fără internet. Ea nu arată dacă certificatul a fost anulat ulterior.

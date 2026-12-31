---
title: "Verifică un document semnat — Tabletă Android"
sidebar_label: "Verifică un document semnat"
sidebar_position: 6
description: "Vezi cine a semnat documentul, când și dacă a fost modificat după aceea."
pagination_prev: "platforms/android-tablet/stamp"
pagination_next: "platforms/android-tablet/browser"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';
import GuideAnimation from '@site/src/components/GuideAnimation';

# Verifică un document semnat

Vezi cine a semnat documentul, când și dacă a fost modificat după aceea.

<div className="guide-needs">

**Ai nevoie de**

- Fișierul semnat. Nu ai nevoie de card, PIN sau internet

</div>

<GuideAnimation src="/img/guide/android-tablet/ro/verify.gif" alt="Vezi cine a semnat documentul, când și dacă a fost modificat după aceea." />

<GuideScreenshot src="/img/guide/android-tablet/ro/verify-empty.png" alt="Verifică un document semnat" steps={[{"x": 0.5, "y": 22.3, "w": 6.8, "h": 7.0, "text": "Deschide **Verifică**."}, {"x": 28.5, "y": 90.5, "w": 51.0, "h": 9.0, "text": "Alege documentul semnat."}]} />

<GuideScreenshot src="/img/guide/android-tablet/ro/verify.png" alt="Verifică un document semnat" steps={[{"x": 28.5, "y": 23, "w": 51.0, "h": 12, "text": "Citește rezultatul."}, {"x": 28.5, "y": 37.5, "w": 51.0, "h": 30.0, "text": "Deschide un semnatar ca să vezi detaliile."}]} />

## Ce înseamnă rezultatul
| Rezultat | Ce înseamnă | Ce faci |
| --- | --- | --- |
| Validă | Semnătura este autentică, iar documentul nu a fost modificat. | Verifică dacă semnatarul este persoana așteptată. |
| Nevalidă | Documentul a fost modificat după semnare sau semnătura este deteriorată. | Nu te baza pe el. Cere din nou documentul. |
| Neconfirmată | Semnătura poate fi bună, dar aplicația nu poate confirma emitentul sau are nevoie de fișierul original. | Citește explicația afișată, iar pentru fișiere .xml vezi secțiunea următoare. |
| Fără semnătură | Fișierul nu are semnătură electronică. O semnătură scanată sau imaginea unei ștampile nu contează. | Cere fișierul semnat. |

<GuideScreenshot src="/img/guide/android-tablet/ro/verify-invalid.png" alt="Ce înseamnă rezultatul" steps={[{"x": 28.5, "y": 23, "w": 51.0, "h": 11, "text": "Exemplu de document modificat după semnare."}]} />

## Verifică o semnătură .xml
Fișierul .xml conține doar semnătura. Când aplicația cere documentul original, alege exact fișierul care a fost semnat, nemodificat.

> Verificarea se face fără internet. Ea nu arată dacă certificatul a fost anulat ulterior.

---
title: "Verifică un document semnat — Windows 7, 8 și 8.1"
sidebar_label: "Verifică un document semnat"
sidebar_position: 6
description: "Vezi cine a semnat documentul, când și dacă a fost modificat după aceea."
pagination_prev: "platforms/windows7/stamp"
pagination_next: "platforms/windows7/browser"
---


# Verifică un document semnat

Vezi cine a semnat documentul, când și dacă a fost modificat după aceea.

<div className="guide-needs">

**Ai nevoie de**

- Fișierul semnat. Nu ai nevoie de card, PIN sau internet

</div>

1. Deschide **Verifică**.
2. Alege documentul semnat.

1. Citește rezultatul.
2. Deschide un semnatar ca să vezi detaliile.

## Ce înseamnă rezultatul
| Rezultat | Ce înseamnă | Ce faci |
| --- | --- | --- |
| Validă | Semnătura este autentică, iar documentul nu a fost modificat. | Verifică dacă semnatarul este persoana așteptată. |
| Nevalidă | Documentul a fost modificat după semnare sau semnătura este deteriorată. | Nu te baza pe el. Cere din nou documentul. |
| Neconfirmată | Semnătura poate fi bună, dar aplicația nu poate confirma emitentul sau are nevoie de fișierul original. | Citește explicația afișată, iar pentru fișiere .xml vezi secțiunea următoare. |
| Fără semnătură | Fișierul nu are semnătură electronică. O semnătură scanată sau imaginea unei ștampile nu contează. | Cere fișierul semnat. |

1. Exemplu de document modificat după semnare.

## Verifică o semnătură .xml
Fișierul .xml conține doar semnătura. Când aplicația cere documentul original, alege exact fișierul care a fost semnat, nemodificat.

> Verificarea se face fără internet. Ea nu arată dacă certificatul a fost anulat ulterior.

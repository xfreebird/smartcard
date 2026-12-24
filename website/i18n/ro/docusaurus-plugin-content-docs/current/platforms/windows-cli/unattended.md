---
title: "Folosește CLI în scripturi — Windows · Linie de comandă (CLI)"
sidebar_label: "Folosește CLI în scripturi"
description: "Verifică semnatarul, transmite datele private și tratează erorile."
pagination_prev: "platforms/windows-cli/mcp"
pagination_next: "platforms/windows-cli/encrypt-password"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Folosește CLI în scripturi — Windows · Linie de comandă (CLI)

[Ghidurile platformei](../windows-cli.md) · [Instalare și conectarea cititorului](./setup.md)

Verifică semnatarul, transmite datele private și tratează erorile.

## Folosește CLI în scripturi

Pentru `sign` și `xades`, adaugă `--signing-certificate` cu cele 64 de cifre hexazecimale SHA-256 din `cert`. Comanda verifică identitatea înainte să ceară PIN-ul. Trimite PIN-ul printr-un canal privat. Nu îl scrie în comandă, istoric sau jurnale.

<GuideScreenshot src="/img/guide/windows-cli/ro/unattended.svg" alt="Semnare cu intrare redirecționată" caption="Semnare cu intrare redirecționată" steps={[{"text": "Verifică fiecare rezultat înainte de utilizare.", "x": 5, "y": 65.1}]} />

```powershell
esemnbun sign Contract.pdf Signed.pdf --pin-stdin --silent
esemnbun verify --json Signed.pdf
```

`--silent` (`--quiet`, `-q`) omite întrebările și progresul, dar păstrează rezultatele și erorile. Redirecționează intrarea privată cu `--pin-stdin`, `--password-stdin` sau `--mrz-stdin`. Pentru PIN, ordinea este `--pin-stdin`, `MSIGN_PIN`, apoi solicitarea ascunsă în modul interactiv. Pentru diagnosticare folosește `--verbose` (`--debug`, `-v`), care trimite progresul la ieșirea de eroare. Alege un singur mod.

Pentru integrări care pregătesc datele separat, `sign-hex` primește un DigestInfo în format hexazecimal și afișează semnătura brută. `cms-for-hash` primește un rezumat SHA-256 și întoarce `CMS_CERT` și `CMS_HEX`. Folosește-le doar dacă poți verifica documentul din care provine rezumatul.

Oprește scriptul la eroare. Codul 3 indică PIN greșit, 4 PIN blocat, 5 cititor sau card indisponibil, 6 eroare de rețea. Nu reîncerca PIN-ul automat. Dacă rezultatul este incert, verifică dacă fișierul semnat există înainte să semnezi din nou.

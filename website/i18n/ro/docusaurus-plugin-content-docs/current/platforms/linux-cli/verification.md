---
title: "Verifică o semnătură — Linux · Linie de comandă (CLI)"
sidebar_label: "Verifică o semnătură"
description: "Verifică offline o semnătură PDF sau XML și consultă codul de ieșire."
pagination_prev: "platforms/linux-cli/signing"
pagination_next: "platforms/linux-cli/mcp"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Verifică o semnătură — Linux · Linie de comandă (CLI)

[Ghidurile platformei](../linux-cli.md) · [Instalare și conectarea cititorului](./setup.md)

Verifică offline o semnătură PDF sau XML și consultă codul de ieșire.

## Verifică și interpretează rezultatul

Pentru o semnătură XML detașată, indică dosarul cu originalul nemodificat. Verificarea offline folosește certificatele disponibile și nu stabilește starea actuală de revocare.

<GuideScreenshot src="/img/guide/linux-cli/ro/verify.svg" alt="Verificare offline" caption="Verificare offline" steps={[{"text": "Citește starea verificării în rezultatul JSON.", "x": 5, "y": 71.3}]} />

```sh
esemnbun verify Signed.pdf
esemnbun verify Declaration.xml Originals
esemnbun verify --json Signed.pdf
```

Verifică `data.status` chiar dacă `ok` este adevărat. `valid` și `unconfirmed` întorc 0. În al doilea caz încrederea rămâne neconfirmată. `invalid`, `incomplete` și `no_recognized_signature` întorc 2. La `incomplete` verifică mai întâi originalele. Codul 1 indică o eroare de intrare sau execuție.

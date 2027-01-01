---
title: "MoldSign MCP — semnarea PDF-urilor cu eSemnBun"
description: "Conectează un agent AI local la eSemnBun pe macOS, Windows sau Linux. Verifică semnăturile PDF offline și aprobă fiecare semnare în aplicație."
sidebar_label: "MoldSign MCP"
---

import ProtocolPlayer from '@site/src/components/ProtocolPlayer';

# Verifică și semnează PDF-uri cu un agent AI

Cât timp **eSemnBun rulează pe calculator**, un agent local poate verifica un PDF sau îți poate propune să îl semnezi. Tu alegi dosarul la care au acces clienții. Aprobi fiecare cerere de semnare în aplicația pentru calculator. eSemnBun este o alternativă independentă la MoldSign, fără afiliere oficială cu STISC.

[Conectează agentul](./integrations/mcp-agents.md) · [Descarcă aplicația](/downloads/)

## Ce îi permiți agentului

| Instrument | Ce se întâmplă |
| --- | --- |
| `get_pdf_folder` | Trimite clienților autorizați calea absolută a dosarului ales pentru PDF-uri. Nu listează fișierele și nu acordă acces la ele. |
| `verify_pdf` | Verifică offline un PDF cu nume cunoscut, fără o nouă confirmare. Returnează amprenta, numărul de semnături, rezultatul și detalii pentru cel mult 100 de semnături, inclusiv numele semnatarilor când sunt disponibile. |
| `prepare_signing` | Deschide un PDF pentru examinare. Agentul poate propune paginile și poziția ștampilei vizibile. Poți modifica ștampila, aproba sau refuza cererea. |
| `prepare_signing_batch` | Deschide 2–10 PDF-uri de cel mult 32 MiB în total într-o singură fereastră. Verifici fiecare fișier și ajustezi ștampila. Aprobi întreaga listă o singură dată. |
| `get_job` | Așteaptă implicit până la 15 secunde. La `pending`, verifică imediat aceeași cerere. Pentru fiecare copie semnată primești numele, amprenta și, dacă este disponibilă, calea absolută. |
| `cancel_job` | Cere anularea. O semnătură deja aplicată nu poate fi retrasă. |

Alege un dosar separat și pune în el doar PDF-urile destinate clienților autorizați. Agentul trebuie să cunoască numele fișierului. Prin MCP nu poate explora dosare sau descărca PDF-ul. La semnare se creează o copie în același dosar. Verifică numele primit înainte de a o deschide.

Dacă are deja permisiuni locale, agentul poate copia în acest dosar un singur atașament ales de tine, sub un nume nou. Prin `expected_sha256` în `prepare_signing` poate verifica dacă aplicația a primit exact acel fișier. Dacă diferă conținutul, semnarea se oprește. După aprobare, cere-i agentului să verifice fișierul semnat folosind `output_sha256` înainte să ți-l ofere în această sesiune. Trimiterea lui în altă parte necesită acordul tău.

Chiar dacă cererea pentru mai multe PDF-uri are starea `failed` sau `cancelled`, unele fișiere pot fi deja semnate. Verifică fiecare element din `documents`. Nu retrimite automat cererea.

**Nu trimite în chat PIN-ul sau datele de pe card.** În eSemnBun alegi cititorul sau telefonul asociat. Agentul nu vede și nu poate alege metoda. Furnizorul agentului poate primi prin client căile locale, numele fișierelor, amprentele, numele semnatarilor, detalii despre certificate și rezultatele verificării.

## Drumul unei cereri

Parcurge pașii sau deschide-i ca text.

<ProtocolPlayer name="mcp" />

## Ce interfață aleg?

- **Agenții AI** se conectează la aplicație prin Streamable HTTP la `http://127.0.0.1:18481/mcp`. Creează un token separat pentru fiecare client. Nu trebuie să instalezi CLI, nici pentru aplicația din Mac App Store.
- **Site-urile** precum MSign folosesc [conexiunea cu browserul](./browser.md). Activarea ei nu acordă acces la MCP.
- **Scripturile** folosesc CLI pentru semnare cu cititorul, citirea opțională a cardului, protejarea fișierelor și verificarea PDF sau XML. Vezi ghidul pentru [Mac](./platforms/macos-cli/mcp.md), [Windows](./platforms/windows-cli/mcp.md) sau [Linux](./platforms/linux-cli/mcp.md).
- **Agenții fără MCP** pot folosi [skill-ul pentru linia de comandă](./integrations/mcp-agents.md). Introduci PIN-ul într-o fereastră pe calculatorul tău.

Verificarea offline acoperă toate semnăturile, dar nu verifică revocarea certificatelor sau semnătura mărcii temporale. Pentru semnarea obișnuită, consultă [Semnare și verificare](./signing.md) sau [ghidul MoldSign](./moldsign.md).

## Resurse pentru dezvoltatori

[Specificația protocolului](https://esemnbun.md/packages/mcp.md) · [Index](https://esemnbun.md/ro/llms.txt) · [Text integral](https://esemnbun.md/ro/llms-full.txt) · [Catalog](https://esemnbun.md/ro/discovery.json)

Aceste resurse descriu instrumentele locale. Site-ul nu primește cereri de semnare.

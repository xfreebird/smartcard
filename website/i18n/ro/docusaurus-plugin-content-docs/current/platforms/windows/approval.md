---
title: "Verifică cererile MCP — Windows"
sidebar_label: "Verifică cererile MCP"
description: "Verifică PDF-ul și ștampila propusă înainte de a aproba în aplicația desktop."
pagination_prev: "platforms/windows/browser"
pagination_next: "platforms/windows/help"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Verifică cererile MCP — Windows

[Ghidurile platformei](../windows.md) · [Instalare și conectarea cititorului](./setup.md) · [Conectează un agent prin MCP](../../integrations/mcp-agents.md)

Verifică PDF-ul și ștampila propusă înainte de a aproba în aplicația desktop.

## Aprobă cereri locale de semnare (MCP)

Folosește aplicația desktop cu modul demonstrativ oprit. Las-o deschisă cât timp clientul este conectat.

1. Deschide **Setări → Automatizare locală**. Alege un dosar dedicat. Clienții autorizați pot afla calea absolută a dosarului prin `get_pdf_folder` și pot verifica un PDF după nume prin `verify_pdf` fără altă confirmare. MCP nu listează fișierele.
2. Pune `Contract.pdf` direct în dosar. Folosește un PDF de cel mult 32 MiB. Activează MCP și așteaptă să pornească serverul.
3. Adaugă un client. Alege aplicația și dă-i un nume pe care îl vei recunoaște. Lista include Google Antigravity CLI, Claude Code, Cline CLI, Codex, Cursor, Gemini CLI, GitHub Copilot CLI, Kiro, OpenCode și Zed.
4. Creează și copiază configurarea. Adaugă intrarea eSemnBun în setările private ale clientului. Pentru alt client Streamable HTTP, folosește `http://127.0.0.1:18481/mcp` și lipește valoarea copiată, inclusiv `Bearer`, în antetul `Authorization`.
5. Lipește configurarea imediat. Aplicația șterge copia din clipboard după 60 de secunde. Nu trimite secretul prin chat. Dacă l-ai pierdut, revocă accesul clientului și adaugă-l din nou.

<GuideScreenshot src="/img/guide/windows/ro/mcp.png" alt="MCP" caption="MCP" steps={[{"text": "Verifică lista de clienți și retrage accesul celor pe care nu îi mai folosești.", "x": 19, "y": 48}]} />

### Verifică o cerere de semnare prin MCP

1. Încearcă mai întâi `verify_pdf` cu `Contract.pdf`. Pentru semnare, alege în eSemnBun un cititor de carduri sau un telefon asociat. Cere clientului să pregătească semnarea prin `prepare_signing`. Indică numele exact al fișierului, fără calea dosarului.
   Pentru 2–10 PDF-uri de cel mult 32 MiB în total, cere clientului să apeleze `prepare_signing_batch` o singură dată. Verifică fiecare PDF și ajustează ștampila separat. O singură aprobare acoperă întreaga listă.
2. Ai cinci minute să verifici numele clientului, documentul, paginile și semnatarul. Dacă a fost propusă o ștampilă, îi poți schimba paginile, dimensiunea sau poziția. Refuză orice cerere neașteptată.
3. Aprobă în eSemnBun. Dacă folosești telefonul, confirmă pe telefon. Nu da PIN-ul clientului.
4. Verifică în `get_job` numele fiecărei copii salvate (`output_filename`). Dacă primește `output_path`, agentul trebuie să verifice amprenta fișierului folosind `output_sha256` înainte să ți-l ofere. Chiar dacă semnarea a eșuat sau a fost anulată, unele copii pot fi deja semnate. Verifică dosarul și nu retrimite automat cererea.

Poți revoca accesul fiecărui client în parte. Dacă schimbi sau elimini dosarul din setări, toți clienții pierd accesul. Fișierele rămân în dosar.

---
title: "Conectează un agent AI la eSemnBun"
sidebar_label: Agenți AI și MCP
description: "Configurează serverul MCP local, autorizează un client, verifică un PDF și modifică ștampila înainte de semnare."
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';
import AgentConfigurator from '@site/src/components/AgentConfigurator';

# Conectează agentul AI

Folosește un client MCP local pe același calculator cu [aplicația eSemnBun](/downloads/). Începe cu un PDF de probă, fără date private. **Nu ai nevoie de CLI sau de un serviciu separat.** Lasă eSemnBun deschis cât timp lucrezi cu agentul.

## 1. Alege un dosar

| Sistem | Unde găsești MCP | Comutator |
| --- | --- | --- |
| macOS | Setări → General → Automatizare locală → Gestionează MCP… | Activează MCP pe acest Mac |
| Windows | Setări → Automatizare locală | Activează MCP pe acest calculator |
| Linux | Preferințe → General → Automatizare locală → Server MCP local | Activează MCP pe acest calculator |

Ieși din modul demonstrativ. Alege un dosar dedicat și activează MCP. Orice client autorizat poate verifica PDF-urile din dosar după nume, fără o nouă confirmare. Permite scrierea pentru a salva copiile semnate. Păstrează celelalte documente în alt dosar.

<GuideScreenshot src="/img/guide/macos/ro/mcp.png" alt="Alege dosarul pentru PDF-uri în fereastra serverului MCP local pe Mac" steps={[]} />

## 2. Adaugă un client

În eSemnBun alege **Adaugă un client…**. Sunt disponibile configurări pentru Google Antigravity CLI, Claude Code, Cline CLI, Codex, Cursor, Gemini CLI, GitHub Copilot CLI, Kiro, OpenCode, Zed. Alege **Altă aplicație (Streamable HTTP)** pentru o aplicație care acceptă Streamable HTTP și anteturi personalizate. Dă-i un nume distinct ca să recunoști cine solicită semnarea.

<AgentConfigurator />

[Descarcă cele zece exemple de configurare (ZIP)](https://esemnbun.md/downloads/esemnbun-agent-integrations.zip) pentru a compara formatele. Exemplele folosesc o valoare fictivă. Doar aplicația poate genera tokenul tău privat.

Alege **Creează și copiază**. Adaugă în configurația privată a clientului doar secțiunea eSemnBun, păstrând celelalte servere. Codex folosește TOML, iar celelalte configurări folosesc JSON. Pentru alt client, introdu adresa `http://127.0.0.1:18481/mcp` și lipește în antetul `Authorization` valoarea copiată, inclusiv prefixul `Bearer`. Reîncarcă aplicația client și verifică lista de instrumente.

Textul copiat conține un token secret disponibil o singură dată. Lipește-l în 60 de secunde, înainte ca aplicația să îl șteargă din clipboard. Nu îl pune în chat, în proiecte comune, în depozite de cod sau în capturi de ecran. Dacă l-ai pierdut sau l-ai expus, revocă accesul clientului și creează altul.

<GuideScreenshot src="/img/guide/macos/ro/mcp-client.png" alt="Adaugă un client MCP pe Mac alegând aplicația și un nume unic" steps={[]} />

## 3. Verifică un PDF

Pune `Agreement.pdf` direct în dosarul ales. Cere agentului să apeleze `verify_pdf` cu argumentele de mai jos.

```json
{"filename":"Agreement.pdf"}
```

Verifică valoarea `status`. Poate fi `valid`, `unconfirmed`, `invalid` sau `no_recognized_signature`. Verificarea offline nu stabilește dacă certificatul a fost revocat între timp. Clientul primește amprenta fișierului și numărul de semnături. Nu poate descărca PDF-ul prin MCP.

## 4. Examinează cererea de semnare

Cere agentului să apeleze `prepare_signing` o singură dată. Trimite doar numele fișierului pentru a cere o semnătură fără ștampilă vizibilă. Adaugă `"stamp": {}` pentru a propune o ștampilă pe ultima pagină. O poți muta sau elimina când verifici cererea. Exemplul propune paginile 1, 3 și 4, cu altă poziție pe pagina 3.

```json
{
  "filename": "Agreement.pdf",
  "stamp": {
    "pages": "1,3-4",
    "x": 0.08, "y": 0.62, "width": 0.32,
    "placements": [{"page": 3, "x": 0.55, "y": 0.12, "width": 0.30}]
  }
}
```

Coordonatele se măsoară de la colțul din stânga sus al paginii afișate. Lățimea este o fracțiune din lățimea paginii. Aplicația păstrează proporțiile ștampilei pe pagini de dimensiuni diferite. Poți folosi și `"last"` pentru ultima pagină sau `"all"` pentru toate.

Ai cinci minute să examinezi cererea. Verifică în eSemnBun clientul, PDF-ul și paginile. Poți muta sau elimina ștampila înainte să aprobi. Aplicația gestionează cititorul sau telefonul asociat fără a comunica metoda agentului. Nu îi da agentului PIN-ul.

Cere agentului să apeleze `get_job` cu valoarea `job_id` primită. Doar `completed` confirmă salvarea copiei semnate. Verifică fișierul indicat de `output_filename`. Pentru anulare folosește `cancel_job` și urmărește rezultatul final. Nu poți retrage o semnătură deja aplicată. Dacă răspunsul se pierde, verifică aplicația și dosarul înainte de a cere o nouă semnare.

<GuideScreenshot src="/img/guide/macos/ro/mcp-review.png" alt="Verifică cererea de semnare pe Mac și ajustează ștampila propusă pe PDF" steps={[]} />

## Conexiune și acces

- **Lipsesc instrumentele** — verifică dacă aplicația rulează, MCP este activ și clientul are acces la adresa locală a calculatorului. Un agent la distanță, un container sau o sesiune SSH poate folosi o adresă locală diferită.
- **Acces refuzat** — clientul trebuie să trimită propriul token la fiecare cerere. Nu expune portul în rețea.
- **PDF indisponibil** — folosește un fișier PDF obișnuit, vizibil, de cel mult 32 MiB. Trimite doar numele, fără cale sau legătură.
- **Suspendarea accesului** — dezactivează MCP. Poți revoca separat accesul unui client. Schimbarea sau uitarea dosarului revocă accesul tuturor clienților și păstrează fișierele.

[Instrumente și confidențialitate](../mcp-moldsign.md) · [Specificație și limite](https://esemnbun.md/packages/mcp.md)

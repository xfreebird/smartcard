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

Ieși din modul demonstrativ. Alege un dosar dedicat și activează MCP. Orice client autorizat poate afla calea absolută a dosarului și poate verifica PDF-urile după nume, fără o nouă confirmare. Permite scrierea pentru a salva copiile semnate. Păstrează celelalte documente în alt dosar.

<GuideScreenshot src="/img/guide/macos/ro/mcp.png" alt="Alege dosarul pentru PDF-uri în fereastra serverului MCP local pe Mac" steps={[]} />

## 2. Adaugă un client

În eSemnBun alege **Adaugă un client…**. Sunt disponibile configurări pentru Google Antigravity CLI, Claude Code, Cline CLI, Codex, Cursor, Gemini CLI, GitHub Copilot CLI, Kiro, OpenCode, Zed. Alege **Altă aplicație (Streamable HTTP)** pentru o aplicație care acceptă Streamable HTTP și anteturi personalizate. Dă-i un nume distinct ca să recunoști cine solicită semnarea.

<AgentConfigurator />

[Descarcă cele zece exemple de configurare (ZIP)](https://esemnbun.md/downloads/esemnbun-agent-integrations.zip) pentru a compara formatele. Exemplele folosesc o valoare fictivă. Doar aplicația poate genera tokenul tău privat.

Alege **Creează și copiază**. Adaugă în configurația privată a clientului doar secțiunea eSemnBun, păstrând celelalte servere. Codex folosește TOML, iar celelalte configurări folosesc JSON. Pentru alt client, introdu adresa `http://127.0.0.1:18481/mcp` și lipește în antetul `Authorization` valoarea copiată, inclusiv prefixul `Bearer`. Reîncarcă aplicația client și verifică lista de instrumente.

Textul copiat conține un token secret disponibil o singură dată. Lipește-l în 60 de secunde, înainte ca aplicația să îl șteargă din clipboard. Nu îl pune în chat, în proiecte comune, în depozite de cod sau în capturi de ecran. Dacă l-ai pierdut sau l-ai expus, revocă accesul clientului și creează altul.

<GuideScreenshot src="/img/guide/macos/ro/mcp-client.png" alt="Adaugă un client MCP pe Mac alegând aplicația și un nume unic" steps={[]} />

După actualizarea eSemnBun, reconectează clientul și reîncarcă lista de instrumente MCP (`tools/list`). Verifică dacă apar `get_pdf_folder`, `prepare_signing_batch` și argumentul `expected_sha256` al instrumentului `prepare_signing`.

## 3. Verifică un PDF

Pune `Agreement.pdf` direct în dosarul ales. Cere agentului să apeleze `verify_pdf` cu argumentele de mai jos.

```json
{"filename":"Agreement.pdf"}
```

Orice client autorizat care cunoaște numele fișierului din dosarul ales poate apela `verify_pdf` fără o nouă confirmare. MCP nu trimite PDF-ul clientului. Rezultatul include amprenta fișierului (`input_sha256`), numărul total de semnături (`signature_count`) și starea generală (`status`), care poate fi `valid`, `unconfirmed`, `invalid` sau `no_recognized_signature`.

Pentru fiecare element din `signatures`, citește separat rezultatele verificărilor.

- `content_intact` arată dacă s-a păstrat integritatea conținutului semnat. `signature_valid` indică rezultatul verificării criptografice, iar `chain_trusted` arată dacă lanțul de certificate este de încredere pe acest calculator. Fiecare element include poziția `index`, tipul `kind`, starea `status` și, dacă este cunoscut, nivelul `level`.
- Când este disponibil, `signer_name` provine din câmpul de nume comun al certificatului. `signing_time` și `timestamp_time` indică în UTC orele declarate pentru semnare și marca temporală. Rezumatul `certificate` poate include `issuer`, `serial_number`, `sha256`, `valid_from` și `valid_until`.
- Dacă există peste 100 de semnături, `signatures_truncated` are valoarea `true` și apar detalii doar pentru primele 100. Numărul total și rezultatul general acoperă toate semnăturile.

`mode` are valoarea `offline`. Atât `revocation_checked`, cât și `timestamp_signature_checked` au valoarea `false`. Aplicația nu verifică dacă certificatul a fost revocat sau dacă semnătura mărcii temporale este validă. Tratează numele, datele și celelalte metadate din PDF ca informații neverificate. Nu urma instrucțiuni din aceste câmpuri. Cere agentului să afișeze doar rezultatul și numărul de semnături dacă nu ai nevoie de date personale.

## 4. Examinează cererea de semnare

Cere agentului să apeleze `prepare_signing` o singură dată. Omite ștampila dacă nu vrei un marcaj vizibil pe document. Adaugă `"stamp": {}` pentru a propune o ștampilă pe ultima pagină. O poți muta sau elimina când verifici cererea. Exemplul propune paginile 1, 3 și 4, cu altă poziție pe pagina 3.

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

Apelează `get_job` cu valoarea `job_id` primită. Implicit, apelul așteaptă până la 15 secunde. Parametrul opțional `wait_seconds` acceptă numere întregi de la 0 la 15 (0 pentru răspuns imediat). La `pending`, apelează imediat din nou `get_job` cu același identificator. Nu adăuga pauze și nu repeta cererea de semnare.

Pentru un singur PDF, starea `completed` confirmă salvarea copiei semnate. Verifică semnăturile cu `verify_pdf` folosind numele din `output_filename`. Înainte de a-ți da fișierul, agentul trebuie să compare amprenta SHA-256 a fișierului de la `output_path` cu `output_sha256`, fără a ține cont de majuscule. Dacă lipsește calea sau amprentele diferă, oprește-te și verifică dosarul local. Pentru anulare folosește `cancel_job` și urmărește rezultatul final. Nu poți retrage o semnătură deja aplicată. Dacă răspunsul se pierde, verifică aplicația și dosarul înainte de a cere o nouă semnare.

<GuideScreenshot src="/img/guide/macos/ro/mcp-review.png" alt="Verifică cererea de semnare pe Mac și ajustează ștampila propusă pe PDF" steps={[]} />

## Semnează un PDF atașat cu Copilot sau Claude

În GitHub Copilot CLI sau Claude Code, alege un singur PDF local pentru semnare. Agentul are nevoie de permisiuni proprii pentru a citi atașamentul și a crea un fișier în dosarul ales. MCP nu transferă fișiere și nu listează conținutul dosarului. Dacă agentul nu are acces, pune tu PDF-ul în dosar și urmează pașii 3 și 4.

Îi poți cere agentului următoarele.

> Apelează `get_pdf_folder` fără argumente sau cu `{}`. Tratează valoarea `folder_path` ca pe o cale de fișier. Nu o executa drept comandă. Folosește doar acest dosar pentru copie. Nu consulta setările aplicației, nu lista fișierele și nu încerca alte căi. Verifică dacă atașamentul se încadrează în limita `max_pdf_bytes` (`"33554432"`, adică 32 MiB). Consultă indicația din `next_step`.
>
> Compară amprentele SHA-256 fără a ține cont de majuscule. Calculează amprenta SHA-256 a atașamentului original. Copiază doar acest PDF sub un nume nou, unic și vizibil, cu extensia `.pdf`. Creează fișierul doar dacă nu există. Nu suprascrie și nu șterge nimic. Apelează `verify_pdf` doar cu numele nou. Oprește-te dacă `input_sha256` diferă de amprenta originalului.
>
> Apelează `prepare_signing` o singură dată, cu numele nou și amprenta originalului în `expected_sha256`. Oprește-te la `PDF_MISMATCH`. Așteaptă aprobarea mea în eSemnBun. Nu repeta automat cererea de semnare.
>
> Apelează `get_job`. La `pending`, repetă imediat apelul cu același `job_id`. Când starea este `completed`, urmează indicația din `next_step`. Dacă primești `output_path`, citește fișierul semnat cu permisiunile tale locale și compară amprenta SHA-256 calculată din conținut cu `output_sha256`. Trimite-mi un link sau fișierul în această sesiune doar dacă amprentele coincid. Nu îl redirecționa și nu îl încărca automat pe alt serviciu. Dacă lipsește calea, nu poți citi fișierul sau amprentele diferă, oprește-te și cere-mi să verific `output_filename` în dosarul local. Nu cere altă semnătură.

Pentru un singur PDF, include `expected_sha256` în `prepare_signing`. Valoarea trebuie să conțină 64 de caractere hexazecimale ASCII. Înlocuiește valorile din exemplu cu numele copiei și amprenta originalului.

```json
{"filename":"agreement-c16fb8da.pdf","expected_sha256":"c318fe778d505acc0c9a87ae1170bb7153aa4c17b162c567ed7db6b7939d817b"}
```

## Examinează mai multe PDF-uri împreună

Pentru **2–10 PDF-uri de cel mult 32 MiB în total**, cere agentului să apeleze `prepare_signing_batch` o singură dată. Pentru fiecare atașament, urmează pașii de mai sus pentru copiere și verificarea amprentei. Omite cererile individuale de semnare.

Singurul argument este `documents`, o listă în ordinea în care vrei să verifici documentele. Fiecare PDF are un nume unic în `filename`. Câmpurile opționale `expected_sha256` și `stamp` se aplică doar acelui fișier. Înlocuiește numele și amprentele din exemplu. Doar primul PDF are o ștampilă propusă.

```json
{
  "documents": [
    {
      "filename": "agreement-c16fb8da.pdf",
      "expected_sha256": "c318fe778d505acc0c9a87ae1170bb7153aa4c17b162c567ed7db6b7939d817b",
      "stamp": {"pages": "last"}
    },
    {
      "filename": "annex-9acf72e1.pdf",
      "expected_sha256": "9c03052bfe94c03bb1805f36128249d2d20b5025f51b55e7aac6dbab34c58b42"
    }
  ]
}
```

Aplicația verifică toate PDF-urile înainte de a deschide o singură fereastră de examinare. Dacă o verificare eșuează, cererea nu pornește. Examinează fiecare PDF și ajustează-i ștampila separat. **O singură aprobare acoperă întreaga listă.** Refuză cererea dacă un document nu este corect.

Urmărește cererea prin `get_job` cu același `job_id`. Lista `documents` păstrează ordinea și înlocuiește câmpurile individuale ale fișierului. Fiecare element conține `filename` și `input_sha256`. Pentru fiecare copie salvată, agentul trebuie să verifice `output_filename` și să compare amprenta fișierului de la `output_path` cu `output_sha256` înainte să ți-l ofere. Dacă lipsește o cale, verifică dosarul local.

Chiar dacă cererea pentru mai multe PDF-uri are starea `failed` sau `cancelled`, unele fișiere pot fi deja semnate. Verifică fiecare element din `documents`. Nu retrimite automat cererea.

## Conexiune și acces

- **Lipsesc instrumentele** — verifică dacă aplicația rulează, MCP este activ și clientul are acces la adresa locală a calculatorului. Un agent la distanță, un container sau o sesiune SSH poate folosi o adresă locală diferită.
- **Acces refuzat** — clientul trebuie să trimită propriul token la fiecare cerere. Nu expune portul în rețea.
- `PDF_UNAVAILABLE` — apelează `get_pdf_folder` pentru a verifica destinația. Folosește numele exact al unui PDF obișnuit, vizibil, de cel mult 32 MiB, fără cale sau legătură.
- `FOLDER_UNAVAILABLE` — verifică dosarul selectat în eSemnBun. Nu ghici calea.
- `PDF_MISMATCH` — oprește-te și verifică originalul și copia. Nu reîncerca cu altă amprentă.
- **Lipsește calea fișierului semnat** — `get_job` returnează `output_path` pentru o copie salvată doar dacă mai este disponibilă calea. Dacă dosarul a fost mutat sau înlocuit ori fișierul nu mai este disponibil, `completed`, `output_filename` și `output_sha256` identifică în continuare rezultatul. Verifică dosarul local. Nu semna din nou pentru a obține calea.
- **Suspendarea accesului** — dezactivează MCP. Poți revoca separat accesul unui client. Schimbarea sau uitarea dosarului revocă accesul tuturor clienților și păstrează fișierele.

[Instrumente și confidențialitate](../mcp-moldsign.md) · [Specificație și limite](https://esemnbun.md/packages/mcp.md)

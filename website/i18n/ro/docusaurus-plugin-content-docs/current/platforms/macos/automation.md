---
title: "Folosește Scurtături și automatizări — Mac"
sidebar_label: "Folosește Scurtături și automatizări"
description: "Folosește Scurtături, Siri, Spotlight și Handoff sau conectează un client MCP."
pagination_prev: "platforms/macos/preferences"
pagination_next: "platforms/macos/help"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Folosește Scurtături și automatizări — Mac

[Ghidurile platformei](../macos.md) · [Instalare și conectarea cititorului](./setup.md)

Folosește Scurtături, Siri, Spotlight și Handoff sau conectează un client MCP.

## Folosește Scurtături și Siri

1. Deschide aplicația Apple **Scurtături** și creează o scurtătură. Caută acțiunile **eSemnBun**.
2. Adaugă **Deschide documentele**, **Pregătește PDF pentru semnare** sau **Verifică PDF-ul**. Acțiunile de fișier acceptă PDF-uri de maximum 32 MiB.
3. Rulează scurtătura și verifică ecranul eSemnBun deschis în prim-plan. Pregătirea nu semnează: conectează cardul potrivit și finalizează personal aprobarea Semnează/PIN.
4. Alege un nume ușor de reținut și invocă scurtătura prin Siri dacă limba și configurarea sistemului permit. Citește rezultatul complet al verificării în aplicație, inclusiv limitele de încredere.

Sugestiile sistemului, prezentarea nouă Siri pentru căutare/deschidere și limbile disponibile depind de macOS/SDK și de configurarea Siri. Invocarea live Siri nu este ilustrată și nu este declarată validată aici. Nicio scurtătură nu semnează în tăcere, nu schimbă PIN-ul și nu aprobă cereri de site.

## Găsește documente cu Spotlight și continuă cu Handoff

1. Activează descoperirea în General, ca mai sus. Semnează un PDF/XML eligibil, deținut de aplicație, și păstrează-l lizibil.
2. Deschide Spotlight cu **⌘Spațiu**, caută numele fișierului și selectează rezultatul eSemnBun. Aplicația deschide detaliile documentului salvat, dacă intrarea rămâne eligibilă.
3. Pentru continuare pe alt dispozitiv Apple, folosește același Cont Apple și activează Bluetooth, Wi-Fi și Handoff pe ambele. Deschide Documente în eSemnBun și folosește intrarea Handoff a sistemului pe celălalt dispozitiv.
4. Handoff reia **numai navigarea către Documente**. Nu copiază fișierul, nu transferă PIN-ul și nu continuă o semnătură în așteptare. Transferă fișierul separat prin metoda aleasă, dacă este necesar.

Indexarea Spotlight este opțională și limitată; un fișier scris lângă sursă de ediția independentă nu este automat eligibil.

## Aprobă o cerere locală de automatizare

### Conectează un client la serverul MCP integrat

Opțiunea este disponibilă în ediția independentă și în cea din Mac App Store. Este dezactivată implicit și funcționează doar cât timp eSemnBun rulează cu modul demonstrativ oprit. Nu ai nevoie de CLI.

1. Deschide **Setări → General → Automatizare locală → Gestionează MCP…**. Apasă **Alege un dosar…** și selectează un dosar separat. Pune PDF-ul direct în dosar (cel mult 32 MiB). Clienții autorizați pot afla calea absolută a dosarului prin `get_pdf_folder` și pot verifica un PDF după nume prin `verify_pdf` fără altă confirmare. MCP nu listează fișierele.
2. Selectează **Activează MCP pe acest Mac**. Așteaptă să apară **Pornit** înainte de a conecta un client.
3. Apasă **Adaugă un client…** și alege aplicația din meniul **Aplicație client**. În câmpul **Numele clientului**, introdu un nume unic pe care îl vei recunoaște în cererile de semnare sau păstrează numele sugerat, dacă apare.
4. Urmează instrucțiunile de mai jos pentru aplicația ta. eSemnBun copiază tokenul secret o singură dată și îl șterge din clipboard după 60 de secunde. Nu îl trimite în conversații și nu îl salva în fișiere partajate.
   - Pentru Google Antigravity CLI (agy), Claude Code, Cline CLI, Codex, Cursor, Gemini CLI, GitHub Copilot CLI, Kiro, OpenCode (2.x) sau Zed, deschide fișierul privat de configurare la calea indicată. Apasă **Creează și copiază** și adaugă configurația copiată în fișier, păstrând setările existente.
   - Dacă ai ales **Altă aplicație (Streamable HTTP)**, copiază mai întâi `http://127.0.0.1:18481/mcp`. În aplicația client, selectează Streamable HTTP, lipește adresa serverului și adaugă antetul `Authorization`. În eSemnBun, apasă **Creează și copiază**. Lipește în antet întreaga valoare copiată. Aceasta include deja prefixul `Bearer`.
5. Pentru semnare, alege în eSemnBun cititorul de carduri sau telefonul asociat și pregătește cardul. Cere clientului să verifice un PDF offline sau să-l pregătească pentru semnare. Indică numele exact, de exemplu `Contract.pdf`, fără calea către dosar.

Implicit, semnătura nu are ștampilă vizibilă. Dacă ceri una, clientul poate propune doar paginile, poziția și lățimea ștampilei.

> Pregătește `Contract.pdf` pentru semnare. Pune ștampila în stânga jos pe ultima pagină, astfel încât să ocupe 40% din lățimea paginii.

Pentru 2–10 PDF-uri de cel mult 32 MiB în total, cere clientului să apeleze `prepare_signing_batch` o singură dată. Verifică fiecare PDF și ajustează ștampila separat. O singură aprobare acoperă întreaga listă.

### Verifică o cerere de semnare prin MCP

1. În fereastra **Verifică cererea de semnare** de pe Mac, verifică numele clientului, fiecare pagină a PDF-ului și identitatea semnatarului. Apasă **Vezi detaliile** pentru a consulta amprentele SHA-256 ale PDF-ului și certificatului de semnare. Ai cinci minute pentru aprobare.
2. Dacă clientul a propus o ștampilă, o poți modifica direct în previzualizare. Schimbă paginile, trage ștampila pentru a o muta sau trage de un colț pentru a o redimensiona. Aplicația folosește imaginea aleasă pe Mac și motivul standard de semnare, dacă nu alegi alt motiv. Dezactivează **Arată ștampila în PDF** pentru a semna fără ea.
3. Apasă **Respinge** dacă nu aștepți cererea. Pentru a semna, apasă **Aprobă semnarea** și urmează instrucțiunile din eSemnBun. Dacă ai ales **Telefon**, confirmă și introdu PIN-ul pe telefon.
4. Verifică în `get_job` numele fiecărei copii salvate (`output_filename`). Dacă primește `output_path`, agentul trebuie să verifice amprenta fișierului folosind `output_sha256` înainte să ți-l ofere. Chiar dacă semnarea a eșuat sau a fost anulată, unele copii pot fi deja semnate. Verifică dosarul și nu retrimite automat cererea.

Doar clientul care a trimis cererea îi poate verifica starea sau poate solicita anularea. Starea rămâne `pending` până la rezultatul final. Anularea nu poate opri o semnare deja începută.

Metoda de semnare, starea dispozitivului și cea a PIN-ului rămân în eSemnBun. MCP nu transmite clientului PIN-ul sau conținutul PDF-ului. Clientul poate transmite furnizorului său căile locale, numele fișierelor, valorile hash și rezultatele.

Deconectează clientul când termini. Dacă pierzi tokenul, apasă **Revocă…** și adaugă din nou clientul. Dacă schimbi dosarul sau alegi **Uită dosarul…**, MCP se oprește și toți clienții pierd accesul.

<GuideScreenshot src="/img/guide/macos/ro/mcp.png" alt="MCP" caption="MCP" steps={[{"text": "Alege un dosar dedicat înainte să activezi MCP.", "x": 19, "y": 62}]} />

<GuideScreenshot src="/img/guide/macos/ro/mcp-client.png" alt="Configurarea clientului" caption="Configurarea clientului" steps={[{"text": "Alege aplicația care va cere acces.", "x": 76, "y": 24}]} />

<GuideScreenshot src="/img/guide/macos/ro/mcp-review.png" alt="Aprobarea PDF-ului" caption="Aprobarea PDF-ului" steps={[{"text": "Verifică documentul înainte de semnare.", "x": 23, "y": 28}]} />

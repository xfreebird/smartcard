---
title: "Folosește MCP în aplicația desktop — Mac · Linie de comandă (CLI)"
sidebar_label: "Folosește MCP în aplicația desktop"
description: "Alege un dosar în aplicația desktop și verifică cererile."
pagination_prev: "platforms/macos-cli/verification"
pagination_next: "platforms/macos-cli/approval"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Folosește MCP în aplicația desktop — Mac · Linie de comandă (CLI)

[Ghidurile platformei](../macos-cli.md) · [Instalare și conectarea cititorului](./setup.md)

Alege un dosar în aplicația desktop și verifică cererile.

## Unde rulează MCP

Deschide eSemnBun pe acest computer. În **Setări → General → Automatizare locală → Gestionează MCP…**, alege un dosar dedicat, activează MCP și adaugă un client. Copiază configurația generată în setările private ale clientului. Lasă aplicația desktop pornită. Elimină din client vechea configurație eSemnBun care lansa o comandă.

<GuideScreenshot src="/img/guide/macos-cli/ro/mcp.svg" alt="Funcțiile CLI" caption="Funcțiile CLI" steps={[{"text": "Serverul MCP rulează în aplicația desktop.", "x": 5, "y": 65.1}]} />

[Configurează un client](../../integrations/mcp-agents.md) și verifică mai întâi un PDF de probă. La semnare verifică documentul, paginile și ștampila în aplicația desktop. Păstrează în secret tokenul și PIN-ul.

Un agent care poate rula comenzi poate folosi și CLI-ul. [Skill-ul CLI](https://esemnbun.md/downloads/esemnbun-cli-skill.zip) îi arată cum, iar o fereastră de pe calculator îți cere PIN-ul.

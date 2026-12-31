---
title: "Let an assistant prepare documents — Windows"
sidebar_label: "Let an assistant prepare documents"
sidebar_position: 13
description: "Connect a local AI assistant that prepares PDFs, while you approve every signature."
pagination_prev: "platforms/windows/preferences"
pagination_next: "platforms/windows/help"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Let an assistant prepare documents

Connect a local AI assistant that prepares PDFs, while you approve every signature.

<div className="guide-needs">

**You need**

- An assistant that supports MCP, such as Claude Code or Cursor

</div>

The assistant can check a PDF or prepare it for signing. It never sees your PIN and cannot sign without you.

<GuideScreenshot src="/img/guide/windows/en/mcp.png" alt="Let an assistant prepare documents" steps={[]} />

1. In **Settings**, open **Local automation**.
2. Choose a folder. The assistant works only with the PDFs you put there.
3. Turn on the connection and add your assistant. Follow the steps shown.

The full steps for each assistant are in [Connect an assistant](/docs/integrations/mcp-agents/).

## Approve a request

<GuideScreenshot src="/img/guide/windows/en/mcp-review.png" alt="Approve a request" steps={[{"x": 85.2, "y": 93.3, "w": 13.0, "h": 4.8, "text": "Check every page and the signer, then approve or reject. You have five minutes."}]} />

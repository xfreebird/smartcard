---
title: "Review MCP requests — Windows"
sidebar_label: "Review MCP requests"
description: "Review the PDF and its proposed stamp before approving in the desktop app."
pagination_prev: "platforms/windows/browser"
pagination_next: "platforms/windows/help"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Review MCP requests — Windows

[Platform overview](../windows.md) · [Installation and reader setup](./setup.md) · [Connect an agent with MCP](../../integrations/mcp-agents.md)

Review the PDF and its proposed stamp before approving in the desktop app.

## Approve local signing requests (MCP)

Use the desktop app with demo mode off. Keep it open while your client is connected.

1. Open **Settings → Local automation**. Select a dedicated folder. Authorized clients can use `get_pdf_folder` to see the absolute folder path and `verify_pdf` to check a PDF by name without another prompt. MCP cannot list the folder.
2. Put `Contract.pdf` directly in that folder. Use a regular PDF up to 32 MiB. Enable MCP and wait for the server to start.
3. Add a client. Choose a preset and give the client a name you’ll recognize. The presets cover Google Antigravity CLI, Claude Code, Cline CLI, Codex, Cursor, Gemini CLI, GitHub Copilot CLI, Kiro, OpenCode and Zed.
4. Create and copy the configuration. Merge the eSemnBun entry into the client’s private settings. For another Streamable HTTP client, use `http://127.0.0.1:18481/mcp` and paste the copied value, including `Bearer`, into its `Authorization` header.
5. Paste promptly. The app clears its copy from the clipboard after 60 seconds. Keep the secret out of chat. If you lose it, revoke the client and add it again.

<GuideScreenshot src="/img/guide/windows/en/mcp.png" alt="MCP" caption="MCP" steps={[{"text": "Review the list of clients and revoke access for any you no longer use.", "x": 19, "y": 48}]} />

### Review an MCP signing request

1. Try `verify_pdf` with `Contract.pdf` first. To sign, choose a card reader or paired phone in eSemnBun. Ask the client to prepare the file with `prepare_signing`. Give the exact filename without a folder path.
   For 2–10 PDFs totaling up to 32 MiB, ask the client to use `prepare_signing_batch` once. Preview each PDF and adjust its stamp separately. One approval covers the entire list.
2. You have five minutes to review the client name, document, pages and signer. If the client proposed a stamp, adjust its pages, size or position before approving. Reject any unexpected request.
3. Approve in eSemnBun. If using a phone, confirm on that phone. Never send a PIN to the client.
4. Check `get_job` for each saved `output_filename`. When `output_path` is available, have the agent verify the file against `output_sha256` before returning it. If a batch fails or is cancelled, some files may already be signed. Check the folder and never resubmit automatically.

Revoke individual clients to end their access. Changing or forgetting the folder revokes all clients and leaves your files in place.

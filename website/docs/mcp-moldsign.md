---
title: "MoldSign MCP — PDF signing with eSemnBun"
description: "Connect a local AI agent to eSemnBun on macOS, Windows or Linux. Verify PDF signatures offline and review every signing request in the desktop app."
sidebar_label: "MoldSign MCP"
---

# Review and sign PDFs from an AI agent

With **eSemnBun running on your computer**, a local agent can check a PDF or bring it to you for signing. You choose which folder it can use. Every signature needs your approval in the desktop app. eSemnBun is an independent MoldSign alternative with no official affiliation to STISC.

[Connect your agent](./integrations/mcp-agents.md) · [Download the desktop app](/downloads/)

## What you authorize

| Tool | What happens |
| --- | --- |
| `verify_pdf` | Checks the named PDF offline. Returns the signature count, file hash and verdict without a card or a prompt. |
| `prepare_signing` | Opens one PDF for review. The agent can suggest pages and a visible stamp position. You can edit the stamp, approve or decline. |
| `get_job` | Reports progress and the final outcome of that client's request. |
| `cancel_job` | Requests cancellation. A signature already made cannot be undone. |

Use a dedicated folder and put only PDFs you intend to share with authorized clients there. The agent must know the filename. It cannot browse folders or retrieve the PDF through MCP. A completed signature creates a new file beside the original. Check the returned filename before opening or verifying it.

**Keep your PIN and card details out of chat.** You choose a card reader or a paired phone in eSemnBun. The agent cannot choose or see that method. Its service provider may receive document names, hashes and results through the client.

## Which interface should I use?

- **AI agents** connect to the desktop app over Streamable HTTP at `http://127.0.0.1:18481/mcp`. Use a separate client token for each installation. No CLI installation is required, including for the Mac App Store app.
- **Websites** such as MSign use the separate [browser connection](./browser.md). Enabling that connection does not grant MCP access.
- **Terminal scripts** use the reader-only CLI for signing, optional card reads, file protection and PDF or XML verification. See the [Mac](./platforms/macos-cli/mcp.md), [Windows](./platforms/windows-cli/mcp.md) or [Linux](./platforms/linux-cli/mcp.md) guide for the distinction.

Offline verification cannot establish current certificate revocation status. For ordinary signing, see [Signing and verification](./signing.md) or the [MoldSign guide](./moldsign.md).

## Developer resources

[Protocol contract](https://esemnbun.md/packages/mcp.md) · [Documentation index](https://esemnbun.md/llms.txt) · [Full text](https://esemnbun.md/llms-full.txt) · [Document catalog](https://esemnbun.md/discovery.json)

These public resources describe the local tools. The website cannot accept signing requests.

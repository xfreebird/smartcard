---
title: "MoldSign MCP — PDF signing with eSemnBun"
description: "Connect a local AI agent to eSemnBun on macOS, Windows or Linux. Verify PDF signatures offline and review every signing request in the desktop app."
sidebar_label: "MoldSign MCP"
---

import ProtocolPlayer from '@site/src/components/ProtocolPlayer';

# Review and sign PDFs from an AI agent

With **eSemnBun running on your computer**, a local agent can check a PDF or bring it to you for signing. You choose which folder it can use. Every signing request needs your approval in the desktop app. eSemnBun is an independent MoldSign alternative with no official affiliation to STISC.

[Connect your agent](./integrations/mcp-agents.md) · [Download the desktop app](/downloads/)

## What you authorize

| Tool | What happens |
| --- | --- |
| `get_pdf_folder` | Returns the absolute path of your selected PDF folder to authorized clients. It cannot list files or grant file access. |
| `verify_pdf` | Checks a known PDF offline without a prompt. Returns a hash, signature count, verdict and details of up to 100 signatures, including available signer names. |
| `prepare_signing` | Opens one PDF for review. The agent can suggest pages and a visible stamp position. You can edit the stamp, approve or decline. |
| `prepare_signing_batch` | Opens one review for 2–10 PDFs totaling up to 32 MiB. Preview each file and edit its stamp. Your approval covers the whole list. |
| `get_job` | Waits up to 15 seconds by default. On `pending`, check the same job again immediately. Each signed copy has a filename, hash and, when available, an absolute path. |
| `cancel_job` | Requests cancellation. A signature already made cannot be undone. |

Use a dedicated folder and put only PDFs you intend to share with authorized clients there. The agent must know the filename. It cannot browse folders or retrieve the PDF through MCP. A completed signature creates a new file beside the original. Check the returned filename before opening or verifying it.

An agent with its own local file permissions can copy one attachment you choose into this folder under a new name. It can use `expected_sha256` in `prepare_signing` to check that the app received exactly that attachment. If the content differs, signing stops. After approval, have the agent check the signed file against `output_sha256` before returning it in this session. Sharing it elsewhere needs your permission.

A `failed` or `cancelled` batch can still contain signed files. Check each item in `documents` before taking further action. Never resubmit automatically.

**Keep your PIN and card details out of chat.** You choose a card reader or a paired phone in eSemnBun. The agent cannot choose or see that method. Its service provider may receive local paths, filenames, hashes, signer names, certificate details and verification results through the client.

## How one request travels

Step through it, or open the steps as text.

<ProtocolPlayer name="mcp" />

## Which interface should I use?

- **AI agents** connect to the desktop app over Streamable HTTP at `http://127.0.0.1:18481/mcp`. Use a separate client token for each installation. No CLI installation is required, including for the Mac App Store app.
- **Websites** such as MSign use the separate [browser connection](./browser.md). Enabling that connection does not grant MCP access.
- **Terminal scripts** use the reader-only CLI for signing, optional card reads, file protection and PDF or XML verification. See the [Mac](./platforms/macos-cli/mcp.md), [Windows](./platforms/windows-cli/mcp.md) or [Linux](./platforms/linux-cli/mcp.md) guide for the distinction.
- **Agents without MCP** can use the [command-line skill](./integrations/mcp-agents.md). You type the PIN in a window on your computer.

Offline checks cover all signatures but do not check revocation or verify the timestamp signature. For ordinary signing, see [Signing and verification](./signing.md) or the [MoldSign guide](./moldsign.md).

## Developer resources

[Protocol contract](https://esemnbun.md/packages/mcp.md) · [Documentation index](https://esemnbun.md/llms.txt) · [Full text](https://esemnbun.md/llms-full.txt) · [Document catalog](https://esemnbun.md/discovery.json)

These public resources describe the local tools. The website cannot accept signing requests.

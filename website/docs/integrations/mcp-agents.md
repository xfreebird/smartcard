---
title: "Connect an AI agent to eSemnBun"
sidebar_label: AI agents and MCP
description: "Set up the local MCP server, authorize a desktop client, verify a PDF and review a signing request with an editable stamp."
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';
import AgentConfigurator from '@site/src/components/AgentConfigurator';

# Connect your AI agent

Use a local MCP client on the same computer as the [desktop app](/downloads/). Start with a sample PDF you can safely share. **No separate CLI or background service is required.** Keep eSemnBun open while the agent is connected.

## 1. Choose a folder

| Desktop | Where to open MCP | Switch |
| --- | --- | --- |
| macOS | Settings → General → Local automation → Manage MCP… | Enable MCP on this Mac |
| Windows | Settings → Local automation | Enable MCP on this computer |
| Linux | Preferences → General → Local automation → Local MCP server | Enable MCP on this computer |

Leave demo mode. Select a dedicated folder and enable MCP. Every authorized client can check PDFs in this folder by name without another prompt. Give write access if you want to save signed copies. Keep unrelated documents elsewhere.

<GuideScreenshot src="/img/guide/macos/en/mcp.png" alt="Choose the PDF folder in the Local MCP server window on Mac" steps={[]} />

## 2. Add a client

Select **Add Client…** in eSemnBun. The presets are Google Antigravity CLI, Claude Code, Cline CLI, Codex, Cursor, Gemini CLI, GitHub Copilot CLI, Kiro, OpenCode and Zed. Use **Other (Streamable HTTP)** for another client that supports Streamable HTTP and custom headers. Choose a distinct name so you recognize the requester at approval time.

<AgentConfigurator />

[Download the ten example configurations (ZIP)](https://esemnbun.md/downloads/esemnbun-agent-integrations.zip) to compare client formats. The examples use a placeholder. Only the app can issue your private token.

Choose **Create and Copy**. Merge the generated eSemnBun entry into your client's private configuration, preserving other servers. Codex uses TOML and the other presets use JSON. For **Other**, set the URL to `http://127.0.0.1:18481/mcp` and paste the copied value, including the `Bearer` prefix, into the `Authorization` header. Reload the client and list its tools.

The copied text contains a secret shown once. Paste it within 60 seconds, before the app clears its clipboard entry. Keep it out of chat, shared workspaces, repositories and screenshots. If it is lost or exposed, revoke the client in eSemnBun and create a new one.

<GuideScreenshot src="/img/guide/macos/en/mcp-client.png" alt="Add an MCP client on Mac by choosing its app and giving it a unique name" steps={[]} />

## 3. Verify a PDF first

Place `Agreement.pdf` directly in the selected folder. Ask the agent to call `verify_pdf` with these arguments.

```json
{"filename":"Agreement.pdf"}
```

Check `status`. The result can be `valid`, `unconfirmed`, `invalid` or `no_recognized_signature`. Verification runs offline and does not check current revocation status. The client receives a hash and signature count. It cannot retrieve the PDF through MCP.

## 4. Review a signature

Ask the agent to call `prepare_signing` once. Send just the filename to request a signature without a visible stamp. Include `"stamp": {}` to suggest a stamp on the last page. You can move it or remove it during review. This example proposes a stamp on pages 1, 3 and 4, with a different position on page 3.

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

Positions are fractions measured from the displayed page’s top left. Width is a fraction of page width. The app preserves the stamp shape across different page sizes. Use `"last"` or `"all"` for a simpler page selection.

You have five minutes to review the request. Check the client, PDF and pages in eSemnBun. Adjust or remove the suggested stamp before approval. The app handles your reader or paired phone privately. Never give the agent your signing PIN.

Ask the agent to check `get_job` with the returned `job_id`. Only `completed` confirms a new signed file in the selected folder. Verify it using `output_filename`. To withdraw a request, call `cancel_job` and check the final state. Cancellation cannot undo a signature. If a response is lost, check the app and folder before asking again.

<GuideScreenshot src="/img/guide/macos/en/mcp-review.png" alt="Review a signing request on Mac and adjust the proposed stamp on the PDF" steps={[]} />

## Connection problems and access

- **No tools** — check that the app is running, MCP is enabled and the client can reach the same computer’s loopback address. A remote agent, container or SSH session can have a different loopback interface.
- **Access denied** — confirm that the client sends its own token on each request. Do not forward the port to the network.
- **PDF unavailable** — use a visible, regular PDF up to 32 MiB. Supply the filename without a path or link.
- **Pause access** — turn off MCP. Revoke individual clients to remove their access. Changing or forgetting the folder revokes all clients and leaves existing PDFs in place.

[Tools and privacy](../mcp-moldsign.md) · [Full protocol and limits](https://esemnbun.md/packages/mcp.md)

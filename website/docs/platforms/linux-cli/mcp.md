---
title: "Use MCP in the desktop app — Linux · Command line (CLI)"
sidebar_label: "Use MCP in the desktop app"
description: "Use the desktop app to share a folder and review requests."
pagination_prev: "platforms/linux-cli/verification"
pagination_next: "platforms/linux-cli/unattended"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Use MCP in the desktop app — Linux · Command line (CLI)

[Platform overview](../linux-cli.md) · [Installation and reader setup](./setup.md)

Use the desktop app to share a folder and review requests.

## Where MCP runs

Open eSemnBun on this computer. Under **Preferences → General → Local automation → Local MCP server**, select a dedicated folder, enable MCP and add a client. Copy the generated configuration into that client’s private settings. Keep the desktop app running. Remove any old command-based entry for eSemnBun in the client.

<GuideScreenshot src="/img/guide/linux-cli/en/mcp.svg" alt="CLI capabilities" caption="CLI capabilities" steps={[{"text": "The desktop app hosts MCP.", "x": 5, "y": 65.1}]} />

[Set up a client](../../integrations/mcp-agents.md) and try verifying a sample PDF first. For signing, review the PDF, pages and stamp in the desktop app. Keep the token and PIN private.

An agent that can run commands can also use the CLI. [The CLI skill](https://esemnbun.md/downloads/esemnbun-cli-skill.zip) shows it how, and a window on your computer asks you for the PIN.

# eSemnBun desktop MCP examples

Start with [Connect an AI agent](../../website/docs/integrations/mcp-agents.md). The eSemnBun desktop app hosts the MCP server on macOS, Windows and Linux. The standalone CLI only works with a card reader for card operations.

In eSemnBun, select a dedicated folder for PDFs, enable MCP and add a client. Copy its configuration into that client's private local settings. The bearer token is a secret. Never paste it into a prompt, commit it to a repository or use a shared team configuration. Each client needs its own token. Revoke the client in eSemnBun if its configuration leaks.

The [document skill](skills/esemnbun-documents/SKILL.md) explains verification, stamp suggestions, approval and cancellation. It can be installed separately in a compatible client. No approval rule in a client can replace your confirmation in the desktop app.

## Maintaining the examples

The public ZIP contains ten example configurations for local HTTP clients, with a placeholder in place of the token. The same files work across all three desktop systems. It contains no credentials, executables or installed skills. Only the running app can grant access. The exporter never installs or launches clients.

From the repository root, regenerate the ZIP and check the examples with these commands.

```sh
python3 scripts/agents/export_integrations.py \
  --archive website/static/downloads/esemnbun-agent-integrations.zip
python3 -m unittest discover -s scripts/agents -p 'test_*.py' -v
```

The tests check the configuration shapes, absence of obsolete command options and archive contents. They do not exercise installed clients or a physical card. Check the [MCP contract](../../spec/mcp.md) and current native server implementations when changing tools, inputs, permissions or request lifetimes.

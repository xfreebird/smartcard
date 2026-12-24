#!/usr/bin/env python3
"""Package the desktop configuration examples and optional document skill.

From the repository root:
    python3 scripts/agents/export_integrations.py --archive website/static/downloads/esemnbun-agent-integrations.zip
    python3 -m unittest discover -s scripts/agents -p 'test_*.py' -v
"""
import argparse
import json
from pathlib import Path
import zipfile

ENDPOINT = 'http://127.0.0.1:18481/mcp'
PLACEHOLDER = 'Bearer REPLACE_WITH_TOKEN_FROM_ESEMNBUN'
CLIENTS = ('antigravity', 'claude', 'cline', 'codex', 'cursor', 'gemini', 'copilot', 'kiro', 'opencode', 'zed')
GUIDES = Path(__file__).resolve().parents[2] / 'distribution/agents'


def examples():
    """Match desktop Add Client. Only the app can create an authorized client."""
    entries = {}
    for client in CLIENTS:
        if client == 'codex':
            entries['codex/config.toml'] = (
                '[mcp_servers.esemnbun]\n'
                f'url = "{ENDPOINT}"\n'
                f'http_headers = {{ "Authorization" = "{PLACEHOLDER}" }}\n'
            )
            continue
        url_key = {'antigravity': 'serverUrl', 'gemini': 'httpUrl'}.get(client, 'url')
        server = {url_key: ENDPOINT, 'headers': {'Authorization': PLACEHOLDER}}
        if client in ('claude', 'copilot'):
            server['type'] = 'http'
        if client == 'copilot':
            server['tools'] = ['*']
        elif client == 'cline':
            server['type'] = 'streamableHttp'
        elif client == 'opencode':
            server.update(type='remote', oauth=False, protocol='legacy')
        servers = {'esemnbun': server}
        if client == 'opencode':
            config = {'mcp': {'servers': servers}}
        else:
            config = {'context_servers' if client == 'zed' else 'mcpServers': servers}
        entries[f'{client}/config.json'] = json.dumps(config, indent=2, sort_keys=True) + '\n'
    return entries


def archive(destination):
    entries = examples()
    # Only these public files belong in the download. Do not collect local client settings.
    for name in ('README.md', 'skills/esemnbun-documents/SKILL.md'):
        entries[name] = (GUIDES / name).read_text(encoding='utf-8')
    destination.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(destination, 'w', zipfile.ZIP_DEFLATED) as output:
        for name, value in sorted(entries.items()):
            item = zipfile.ZipInfo(name, (2026, 11, 8, 0, 0, 0))
            item.compress_type = zipfile.ZIP_DEFLATED
            item.external_attr = 0o100644 << 16
            output.writestr(item, value.encode('utf-8'))


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument('--archive', type=Path, required=True, help='Build the desktop example ZIP')
    archive(parser.parse_args().archive)


if __name__ == '__main__':
    main()

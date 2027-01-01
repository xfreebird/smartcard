#!/usr/bin/env python3
"""Package the client examples and the two optional agent skills.

The examples come from website/src/data/agent-clients.json, which the website shows too.
From the repository root:
    python3 scripts/agents/export_integrations.py --archive website/static/downloads/esemnbun-agent-integrations.zip
    python3 scripts/agents/export_integrations.py --cli-skill website/static/downloads/esemnbun-cli-skill.zip
    python3 -m unittest discover -s scripts/agents -p 'test_*.py' -v
"""
import argparse
import json
from pathlib import Path
import zipfile

ROOT = Path(__file__).resolve().parents[2]
CATALOG = json.loads((ROOT / 'website/src/data/agent-clients.json').read_text(encoding='utf-8'))
ENDPOINT = CATALOG['endpoint']
PLACEHOLDER = CATALOG['placeholder']
CLIENTS = tuple(client['id'] for client in CATALOG['clients'])
GUIDES = ROOT / 'distribution/agents'
# Only these public files belong in a download. Do not collect local client settings.
CLI_SKILL = ('esemnbun-cli/SKILL.md', 'esemnbun-cli/scripts/sign.ps1', 'esemnbun-cli/scripts/sign.sh')
SKILLS = ('esemnbun-documents/SKILL.md', *CLI_SKILL)


def examples():
    return {f"{client['id']}/config.{client['format']}": client['example'] for client in CATALOG['clients']}


def guides():
    names = ('README.md', *(f'skills/{name}' for name in SKILLS))
    return {name: (GUIDES / name).read_text(encoding='utf-8') for name in names}


def cli_skill():
    return {name: (GUIDES / 'skills' / name).read_text(encoding='utf-8') for name in CLI_SKILL}


def pack(destination, entries):
    destination.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(destination, 'w', zipfile.ZIP_DEFLATED) as output:
        for name, value in sorted(entries.items()):
            item = zipfile.ZipInfo(name, (2027, 1, 1, 0, 0, 0))
            item.compress_type = zipfile.ZIP_DEFLATED
            item.external_attr = (0o100755 if name.endswith('.sh') else 0o100644) << 16
            output.writestr(item, value.encode('utf-8'))


def archive(destination):
    pack(destination, {**examples(), **guides()})


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument('--archive', type=Path, help='Build the ZIP with all examples and both skills')
    parser.add_argument('--cli-skill', type=Path, help='Build the ZIP with the command-line skill alone')
    options = parser.parse_args()
    if not options.archive and not options.cli_skill:
        parser.error('choose --archive, --cli-skill or both')
    if options.archive:
        archive(options.archive)
    if options.cli_skill:
        pack(options.cli_skill, cli_skill())


if __name__ == '__main__':
    main()

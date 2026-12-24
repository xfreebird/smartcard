#!/usr/bin/env python3
"""Render the maintained CLI guides with the shared user guide generator.

Edit docs/user-guide/content/{en,ro,ru}/*-cli.md and the accompanying terminal
illustrations directly. The task pages and navigation share one generator with
the app guides. Use --record-evidence separately to refresh local observations.
"""
import argparse
from datetime import date
import hashlib
import json
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]


def record_evidence():
    binary = ROOT / 'swift/MoldSignKit/.build/debug/esemnbun'
    fixture = 'swift/MoldSignKit/Tests/MoldSignKitTests/Fixtures/unsigned.pdf'
    observations = []
    for args, expected in [(['capabilities', '--json'], 0), (['verify', '--json', fixture], 2)]:
        result = subprocess.run([str(binary), *args], cwd=ROOT, capture_output=True, text=True)
        if result.returncode != expected:
            raise SystemExit(f'Unexpected exit code for {args[0]}: {result.returncode}')
        observations.append({'args': args, 'stdout': result.stdout.strip(),
                             'stderr': result.stderr.strip(), 'exit': result.returncode})
    evidence = {
        'date': date.today().isoformat(),
        'commit': subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=ROOT, text=True).strip(),
        'binarySha256': hashlib.sha256(binary.read_bytes()).hexdigest(),
        'mode': 'Read-only local CLI with no reader, card, PIN or credential access.',
        'observations': observations,
        'illustrations': 'Terminal panels are authored examples. No signing success is fabricated.',
    }
    (ROOT / 'docs/user-guide/cli-evidence.json').write_text(
        json.dumps(evidence, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    action = parser.add_mutually_exclusive_group()
    action.add_argument('--check', action='store_true', help='Check generated pages without writing files.')
    action.add_argument('--record-evidence', action='store_true', help='Only run the two read-only CLI probes.')
    options = parser.parse_args()
    if options.record_evidence:
        record_evidence()
    else:
        command = [sys.executable, str(ROOT / 'scripts/docs/organize-user-guides.py')]
        if options.check:
            command.append('--check')
        raise SystemExit(subprocess.run(command, cwd=ROOT).returncode)

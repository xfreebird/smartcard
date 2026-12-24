#!/usr/bin/env python3
"""Capture native screenshots on a dedicated, booted simulator with a Debug eSemnBun app.

Run once per device, e.g. DEVICE APP /tmp/site/iphone --form iphone --install --landing
and DEVICE APP /tmp/site/ipad --form ipad --install. Use a fresh output directory per build.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import select
import subprocess
import time

BUNDLE = 'md.esemnbun.ios'
LANGUAGES = ('en', 'ro', 'ru')


def scenarios(form):
    phone = form == 'iphone'
    rows = {}

    def add(name, tab='sign', scenario='ready', *, method='reader', count=1, files=':', **options):
        rows[name] = dict(tab=tab, scenario=scenario, method=method, cardCount=count, files=files, options=options)

    if phone:
        add('nfc-sign', method='nfc', count=0)
    add('reader-sign')
    add('card', 'card', MSIGN_CAPTURE_SHEET='details')
    add('cards', 'card', count=2, MSIGN_CAPTURE_SHEET='cards')
    add('saved-cards', 'card', count=2, MSIGN_CAPTURE_SHEET='pins', MSIGN_DEMO_SHARED_PINS='1')
    add('identity', 'card', MSIGN_CAPTURE_SHEET='identity')
    add('help', 'card', MSIGN_CAPTURE_SHEET='help')
    add('stamp', files='fixture-single', MSIGN_QA_STAMP_PREVIEW='1')
    add('settings', 'settings', method='nfc' if phone else 'reader')
    add('sign', files='fixture')
    add('progress', scenario='signing', files='fixture')
    add('pin', scenario='pin', files='fixture')
    add('consent', scenario='consent-batch', files='fixture')
    add('success', scenario='success', files='fixture-single')
    add('file-error', scenario='sign-failure', files='fixture')
    add('batch-current', method='nfc' if phone else 'reader', files='fixture-single')
    add('cards-current', scenario='multiple', count=3)
    add('connect', scenario='no-reader', count=0)
    add('empty-reader', scenario='empty-reader', count=0)
    add('verify-current', 'verify', 'verify-empty')
    add('verify', 'verify', 'verify-multiple')
    for name in ('certificate', 'technical'):
        add(name, 'verify', 'verify-valid', MSIGN_CAPTURE_EXPAND=name)
    for name in ('invalid', 'incomplete', 'untrusted', 'unsigned'):
        add(name, 'verify', 'verify-' + name)
    add('documents', 'documents', 'documents-populated')
    add('details', 'documents', 'documents-details-valid')
    add('history', 'documents', 'history-populated')
    add('documents-protection-light', 'documents', 'documents-protection')
    for name in ('password', 'certificate', 'decrypt', 'complete', 'decrypt-complete'):
        add('protect-' + name + '-light', 'documents', 'protect-' + name)
    add('protect-rsa-decrypt', 'documents', 'protect-certificate-decrypt')
    add('browser', 'browser', 'browser-authentication')
    if phone:
        add('browser-authentication', 'browser', 'browser-authentication', method='nfc')
    else:
        add('consent-current', scenario='consent', files='fixture-single')
    return rows


def plan(args):
    rows = scenarios(args.form)
    if args.only:
        requested = set(args.only.split(','))
        unknown = requested - rows.keys()
        if unknown:
            raise SystemExit('Unknown capture names: ' + ','.join(sorted(unknown)))
    for lang in [args.language] if args.language else LANGUAGES:
        for name, row in rows.items():
            if not args.only or name in requested:
                yield lang, name, 'light', row
    if args.landing:
        stages = {'disconnected': rows['nfc-sign'], 'reader': rows['empty-reader'], 'card': rows['reader-sign'],
                  'nfc': dict(rows['nfc-sign'], files='fixture'), 'ready': rows['sign']}
        for theme in ('light', 'dark'):
            for stage, row in stages.items():
                yield 'landing', stage + '-' + theme, theme, row


def simctl(*args):
    subprocess.run(['xcrun', 'simctl', *args], check=True, stdout=subprocess.DEVNULL, timeout=90)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def wait_for_ready(proc, name):
    deadline = time.monotonic() + 60
    while time.monotonic() < deadline:
        if select.select([proc.stdout], [], [], 1)[0]:
            line = proc.stdout.readline()
            if b'MSIGN_DEMO_READY' in line:
                return
            if not line:
                break
        if proc.poll() is not None:
            break
    raise RuntimeError('not ready ' + name)


def capture(args, path, row, lang, theme, delay):
    params = dict(MSIGN_QA_NO_HARDWARE='1', MSIGN_SCREENSHOT_CAPTURE='1',
                  MSIGN_DEMO_PREFERENCES_SUITE='md.esemnbun.qa.guides.' + args.form + '.' + lang,
                  MSIGN_DEMO_CARDS=str(row['cardCount']), MSIGN_DEMO_SCENARIO=row['scenario'],
                  MSIGN_DEMO_TAB=row['tab'], MSIGN_CAPTURE_METHOD=row['method'],
                  MSIGN_DEMO_FILES=row['files'], **row['options'])
    if args.form == 'ipad':
        params['MSIGN_STORE_READER_ONLY'] = '1'
    # Never inherit other demo scenarios or fixture paths from an interactive session.
    env = {k: v for k, v in os.environ.items() if not k.startswith('SIMCTL_CHILD_MSIGN_')}
    env.update({'SIMCTL_CHILD_' + k: v for k, v in params.items()})
    command = ['xcrun', 'simctl', 'launch', '--terminate-running-process', '--console', args.device, BUNDLE,
               '-appTheme', theme, '-appLanguage', lang, '-AppleLanguages', '(' + lang + ')', '-bridgeEnabled', 'NO']
    proc = subprocess.Popen(command, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, bufsize=0)
    try:
        wait_for_ready(proc, path.stem)
        # The marker precedes SwiftUI's initial layout, sheet animation and async image rendering.
        time.sleep(delay)
        if proc.poll() is not None:
            raise RuntimeError('App closed before screenshot: ' + path.stem)
        simctl('io', args.device, 'screenshot', str(path))
    finally:
        # simctl --console forwards termination to this app instance.
        if proc.poll() is None:
            proc.terminate()
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()
        proc.stdout.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('device', help='Dedicated booted simulator UDID')
    parser.add_argument('app', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--form', choices=['iphone', 'ipad'], default='iphone')
    parser.add_argument('--only', help='Comma-separated guide names for a targeted refresh')
    parser.add_argument('--language', choices=LANGUAGES)
    parser.add_argument('--install', action='store_true', help='Install this Debug build first')
    parser.add_argument('--landing', action='store_true', help='Also capture the English iPhone landing story')
    parser.add_argument('--settle', type=float, default=2, help='Seconds after readiness before each image')
    parser.add_argument('--resume', action='store_true', help='Skip captures whose scenario, binary and image match')
    args = parser.parse_args()
    if args.landing and args.form != 'iphone':
        parser.error('--landing requires --form iphone')
    captures = list(plan(args))
    binaries = [*args.app.glob('*.debug.dylib'), args.app / 'eSemnBun']
    binary = next((p for p in binaries if p.is_file() and b'MSIGN_DEMO_SCENARIO' in p.read_bytes()), None)
    if not binary or b'MSIGN_CAPTURE_METHOD' not in binary.read_bytes():
        raise SystemExit('An isolated Debug build with current mock scenarios is required.')
    args.output.mkdir(parents=True, exist_ok=True)
    manifest = args.output / 'capture.json'
    meta = dict(device=args.device, binarySha256=digest(binary), mock=True, form=args.form, theme='light',
                statusBarTime='09:41', native=True)
    records = {}
    if manifest.exists():
        previous = json.loads(manifest.read_text())
        if any(previous.get(k) != v for k, v in meta.items()):
            raise SystemExit('Capture configuration changed. Use a fresh output directory.')
        records = {(r['locale'], r['name']): r for r in previous['records']}
    if args.install:
        simctl('install', args.device, str(args.app))
    simctl('status_bar', args.device, 'override', '--time', '09:41', '--wifiMode', 'active', '--wifiBars', '3',
           '--cellularMode', 'active', '--cellularBars', '4', '--batteryState', 'charged', '--batteryLevel', '100')
    current = None
    for folder, name, theme, row in captures:
        lang = 'en' if folder == 'landing' else folder
        path = args.output / folder / (name + '.png')
        path.parent.mkdir(exist_ok=True)
        key = (folder, name)
        details = dict(locale=folder, name=name, theme=theme, **row)
        if args.resume and path.is_file() and records.get(key) == dict(details, readiness='MSIGN_DEMO_READY', sha256=digest(path)):
            continue
        first = current is None
        if theme != current:
            simctl('ui', args.device, 'appearance', theme)
            current = theme
        capture(args, path, row, lang, theme, max(4, args.settle) if first else args.settle)
        records[key] = dict(details, readiness='MSIGN_DEMO_READY', sha256=digest(path))
        temporary = manifest.with_suffix('.tmp')
        temporary.write_text(json.dumps(dict(meta, records=list(records.values())), indent=2) + '\n')
        temporary.replace(manifest)
        print(folder, name, flush=True)


if __name__ == '__main__':
    main()

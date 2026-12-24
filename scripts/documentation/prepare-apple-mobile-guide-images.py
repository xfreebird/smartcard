#!/usr/bin/env python3
"""Validate two mobile capture manifests and install their native PNGs in the website.

For a full refresh pass the iPad capture directory and both capture.json paths.
Shared landing and clock metadata are staged separately for review with the other platforms.
Only legacy manifests use the original iPad crop map and pre-installed iPhone files.
"""
import argparse
from datetime import date
import hashlib
import json
from pathlib import Path
import runpy
import shutil

from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
SITE = ROOT / 'website/static/img'


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def native_inputs(form, manifest, directory):
    rows = manifest['records']
    if manifest.get('form') != form or not manifest.get('mock') or manifest.get('statusBarTime') != '09:41':
        raise ValueError(f'Expected an isolated native {form} capture')
    scenarios = runpy.run_path(str(Path(__file__).with_name('capture-apple-mobile-guides.py')))['scenarios'](form)
    expected = {(lang, name) for name in scenarios for lang in ('en', 'ro', 'ru')}
    if form == 'iphone' and any(row['locale'] == 'landing' for row in rows):
        expected.update(('landing', stage + '-' + theme) for theme in ('light', 'dark')
                        for stage in ('nfc', 'card', 'reader', 'ready', 'disconnected'))
    actual = {(r['locale'], r['name']) for r in rows}
    if actual != expected or len(rows) != len(actual):
        raise ValueError(f'Incomplete or unexpected {form} captures: {sorted(actual ^ expected)}')
    for row in rows:
        folder, name = row['locale'], row['name']
        if row.get('readiness') != 'MSIGN_DEMO_READY':
            raise ValueError(f'Missing readiness marker for {folder}/{name}')
        if folder != 'landing' and any(row.get(k) != v for k, v in scenarios[name].items()):
            raise ValueError(f'Scenario changed for {folder}/{name}')
        yield row, directory / folder / (name + '.png')


def staged_metadata(records, output, day):
    output.mkdir(exist_ok=True, parents=True)
    clocks, landing = [], []
    for row in records:
        image = row['assetSha256']
        clocks.append(dict(path=row['path'], dimensions=row['dimensions'], originalSha256=image, sha256=image,
                           originalTime='09:41', time='09:41', edited=False, refreshed=day,
                           method='Native simctl status bar override to 09:41'))
        if row['locale'] == 'landing':
            state, theme = row['name'].rsplit('-', 1)
            landing.append(dict(target=row['path'], captureDate=day, platform='iphone', appearance=theme,
                                state=state, mock=True, bannerHidden=True, dimensions=row['dimensions'],
                                statusBarTime='09:41', originalSha256=image, sourceSha256=image, sha256=image))
    for name, values in [('clocks', clocks), ('landing', landing)]:
        (output / (name + '.json')).write_text(json.dumps(values, indent=2) + '\n')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('raw_ipad', type=Path)
    parser.add_argument('phone_manifest', type=Path)
    parser.add_argument('ipad_manifest', type=Path)
    parser.add_argument('--source-commit')
    parser.add_argument('--working-tree', action='store_true', help='Record local changes on top of the source commit')
    parser.add_argument('--configuration')
    parser.add_argument('--runtime')
    parser.add_argument('--capture-host')
    parser.add_argument('--metadata-output', type=Path, help='Stage mobile rows for the shared website manifests')
    args = parser.parse_args()
    day = date.today().isoformat()
    jobs = []
    manifests = {form: json.loads(path.read_text()) for form, path in
                 [('iphone', args.phone_manifest), ('ipad', args.ipad_manifest)]}
    native = all(m.get('native') for m in manifests.values())
    if not native and any(m.get('native') for m in manifests.values()):
        raise ValueError('Do not mix native and legacy manifests')
    if native and not all((args.source_commit, args.configuration, args.runtime, args.capture_host)):
        parser.error('Native captures need --source-commit, --configuration, --runtime and --capture-host')
    crops = {} if native else runpy.run_path(str(Path(__file__).with_name('generate-apple-mobile-guides.py')))['IPAD_CROPS']
    for form, manifest in manifests.items():
        if native:
            directory = args.raw_ipad if form == 'ipad' else args.phone_manifest.parent
            inputs = native_inputs(form, manifest, directory)
        else:
            directory = args.raw_ipad if form == 'ipad' else SITE / 'guide/iphone'
            inputs = ((r, directory / r['locale'] / (r['name'] + '.png')) for r in manifest['records'])
        for row, raw in inputs:
            dest = SITE / ('landing/iphone' if row['locale'] == 'landing' else f"guide/{form}/{row['locale']}") / raw.name
            if not dest.resolve().is_relative_to(SITE.resolve()) or digest(raw) != row['sha256']:
                raise ValueError(f'Unexpected capture: {raw}')
            with Image.open(raw) as image:
                if image.format != 'PNG':
                    raise ValueError(f'Expected PNG: {raw}')
                width, height = image.size
                image.verify()
            box = None
            if form == 'ipad' and row['name'] in crops:
                l, t, r, b = crops[row['name']]
                box = [round(l * width), round(t * height), round(r * width), round(b * height)]
            jobs.append((raw, dest, dict(row, platform=form, device=manifest['device'], binarySha256=manifest['binarySha256'],
                                         sourceDimensions=[width, height], cropPixels=box, path=str(dest.relative_to(ROOT)))))
    records = []
    for raw, dest, record in jobs:
        dest.parent.mkdir(parents=True, exist_ok=True)
        if box := record['cropPixels']:
            with Image.open(raw) as image:
                image.crop(box).save(dest, optimize=True)
            record['dimensions'] = [box[2] - box[0], box[3] - box[1]]
        else:
            if raw.resolve() != dest.resolve():
                shutil.copyfile(raw, dest)
            record['dimensions'] = record['sourceDimensions']
        record['assetSha256'] = digest(dest)
        records.append(record)
    if native and args.metadata_output:
        staged_metadata(records, args.metadata_output, day)
    result = dict(date=day, sourceCommit=args.source_commit, sourceIncludesWorkingTree=args.working_tree,
                  configuration=args.configuration, runtime=args.runtime,
                  captureHost=args.capture_host, mock=True, theme='light',
                  isolation='MSIGN_QA_NO_HARDWARE + md.esemnbun.qa.* isolated preferences + MSIGN_SCREENSHOT_CAPTURE',
                  method=('Native simctl PNG after MSIGN_DEMO_READY, 09:41 status bar override. '
                          'binarySha256 identifies the executable or Debug dylib with the compiled app code.'
                          if native else 'Legacy guide captures with declared iPad crops.'),
                  limitations=['Fictional cards, documents and verification results. No hardware or live portal validation.',
                               'Portrait only. No landscape, split view or drag-and-drop validation.'],
                  records=[r for r in records if r['locale'] != 'landing'])
    (ROOT / 'docs/user-guide/apple-mobile-evidence.json').write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n')
    print('Validated', len(records), 'native images and recorded hashes.')


if __name__ == '__main__':
    main()

#!/usr/bin/env python3
"""Find where the numbered steps of the app guides point to, and write docs/user-guide/callouts.json.

macOS only: reads each picture with website/scripts/label-boxes.swift (Vision). A button or a text is found by its
name in the picture's language. A #named place needs an entry in docs/user-guide/callout-places.json:
  "<asset>/<scene>" or "*/<scene>" or "*": {"#name": rule}
A rule is {"label": "English button name"}, {"text": "seen in the picture"} or {"box": [x, y, w, h]} in percent, each
with optional "pick" (first, last, or a number), "pad" [left, top, right, bottom] in percent (not for a box), and
per-language overrides under "en", "ro", "ru". The same rules may be given for a visible text or button.
Every picture that changes must be looked at again: --sheet DIR writes the pictures with their frames.
"""
import argparse
import difflib
import hashlib
import json
import subprocess
import sys
import unicodedata
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
import app_guides as guides

ROOT = guides.ROOT
IMAGES = ROOT / 'website/static/img/guide'
VISION = {'en': 'en-US', 'ro': 'ro-RO,en-US', 'ru': 'ru-RU,en-US'}


def fold(text):
    text = ''.join(c for c in unicodedata.normalize('NFKD', text.lower()) if not unicodedata.combining(c))
    return ' '.join(text.replace('…', '').replace('...', '').split())


def read(tool, cache, lang, picture):
    key = cache / (hashlib.sha256(picture.read_bytes()).hexdigest()[:24] + f'-{lang}.json')
    if not key.exists():
        out = subprocess.run([tool, '--languages', VISION[lang], str(picture)], capture_output=True, text=True, check=True)
        key.write_text(json.dumps(next(iter(json.loads(out.stdout).values()))))
    return json.loads(key.read_text())


def find(boxes, words, pick):
    wanted, scored = fold(words), []
    for box in boxes:
        seen = fold(box['text'])
        if not seen or not wanted:
            continue
        score = 1 if seen == wanted else difflib.SequenceMatcher(None, seen, wanted).ratio()
        at = seen.find(wanted)
        if score < .8 and at >= 0:
            score = .75 + .1 * len(wanted) / len(seen)
            left = box['x'] + box['w'] * at / len(seen)
            box = {**box, 'x': left, 'w': box['w'] * len(wanted) / len(seen)}
        if score >= .74:
            scored.append((score, box))
    if not scored:
        return None
    best = max(score for score, _ in scored)
    same = sorted((box for score, box in scored if score >= best - .04), key=lambda box: (box['y'], box['x']))
    index = {'first': 0, 'last': -1}.get(pick, pick)
    return same[index] if -len(same) <= index < len(same) else None


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--tool', required=True, help='compiled label-boxes')
    parser.add_argument('--cache', required=True, type=Path)
    parser.add_argument('--asset', nargs='+')
    parser.add_argument('--sheet', type=Path)
    options = parser.parse_args()
    options.cache.mkdir(parents=True, exist_ok=True)
    places = json.loads((ROOT / 'docs/user-guide/callout-places.json').read_text())
    target = ROOT / 'docs/user-guide/callouts.json'
    result = json.loads(target.read_text()) if target.exists() else {}
    labels, jobs = guides.Labels(), {}
    for platform, (catalog, asset, _) in guides.PLATFORMS.items():
        if options.asset and asset not in options.asset:
            continue
        for lang in guides.LOCALES:
            for _, scene, steps in guides.panels(platform, lang, guides.read_topics(lang), labels, []):
                picture = IMAGES / asset / lang / f'{scene}.png'
                if picture.exists() and steps:
                    job = jobs.setdefault((asset, lang, scene), (catalog, picture, []))
                    job[2].extend(name for name, _ in steps if name not in job[2])
    for key in [key for key in result if not options.asset or key.split('/')[0] in options.asset]:
        del result[key]
    with ThreadPoolExecutor(3) as pool:
        seen = dict(zip(jobs, pool.map(lambda key: read(options.tool, options.cache, key[1], jobs[key][1]), jobs)))
    missing = []
    for (asset, lang, scene), (catalog, picture, targets) in jobs.items():
        found = {}
        for name in targets:
            rule = {}
            for scope in ('*', f'*/{scene}', f'{asset}/{scene}'):
                rule = {**rule, **places.get(scope, {}).get(name, {})}
            rule = {**rule, **rule.get(lang, {})}
            if 'box' in rule:
                box = dict(zip('xywh', rule['box']))
            else:
                words = [rule['text']] if 'text' in rule else []
                names = rule.get('label') or (name[1:-1] if name[0] == '{' else None)
                if not words and names:
                    words = [value for item in names.split('|') if (value := labels.find(catalog, item, lang))]
                if not words and name[0] != '#':
                    words = [name]
                box = next((box for word in words if (box := find(seen[asset, lang, scene], word, rule.get('pick', 'first')))), None)
            if not box:
                missing.append(f'{asset}/{lang}/{scene}: {name}')
                continue
            left, top, right, bottom = (0, 0, 0, 0) if 'box' in rule else rule.get('pad', (0, 0, 0, 0))
            x, y = max(0, box['x'] - left), max(0, box['y'] - top)
            found[name] = [round(value, 2) for value in (x, y, min(100, box['x'] + box['w'] + right) - x,
                                                         min(100, box['y'] + box['h'] + bottom) - y)]
        result[f'{asset}/{lang}/{scene}'] = found
        if options.sheet:
            from PIL import Image, ImageDraw, ImageFont
            image = Image.open(picture).convert('RGB')
            draw, width, height = ImageDraw.Draw(image), *image.size
            size = max(18, width // 45)
            for number, name in enumerate(targets, 1):
                if name in found:
                    x, y, w, h = found[name]
                    corner = (x * width / 100 - 6, y * height / 100 - 6)
                    draw.rectangle((*corner, (x + w) * width / 100 + 6, (y + h) * height / 100 + 6), outline='#b62816', width=max(3, width // 400))
                    draw.text((corner[0] - size * .8, corner[1] - size), str(number), fill='#b62816', font=ImageFont.load_default(size * 1.4))
            options.sheet.mkdir(parents=True, exist_ok=True)
            image.save(options.sheet / f'{asset}-{scene}-{lang}.png')
    target.write_text(json.dumps(dict(sorted(result.items())), ensure_ascii=False, indent=1) + '\n')
    print(f'{len(jobs)} pictures, {len(missing)} targets not found')
    print('\n'.join(missing))


if __name__ == '__main__':
    main()

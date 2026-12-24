#!/usr/bin/env python3
"""Draft Android callout positions from native UI dumps, preserving the canonical guides."""
import json
from pathlib import Path
import re
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[2]
LAYOUTS = ROOT / '.local/guide-layouts/android'
CONTENT = ROOT / 'docs/user-guide/content'
DRAFTS = ROOT / '.local/guide-drafts/android'

# Keys identify the actual Android string for each numbered instruction.
# None keeps an editorial marker or a text-only instruction.
TARGETS = {
    'connect': ('action_allow',),
    'nfc-sign': ('guided_choose',),
    'reader-sign': ('cardface',),
    'sign': ('cardface', 'guided_add', 'batch_expand', 'guided_continue'),
    'format': (None, 'stamp_add'),
    'stamp': (None, 'stamp_single', 'stamp_save'),
    'pin': ('pin_field_description', 'action_sign'),
    'sign-progress': ('step_signing',),
    'sign-failure': ('error_network',),
    'results': ('signed_view_signatures', 'action_share', 'results_documents'),
    'verify-current': ('verdict_valid', 'sig_details', None, 'clear_results'),
    'verify-invalid': ('verdict_invalid', 'sig_details'),
    'verify-unconfirmed': ('verdict_unconfirmed', 'sig_certificate_details'),
    'verify-none': ('verdict_none',),
    'certificate': ('sig_certificate_details',),
    'verify-technical': ('sig_details',),
    'original': ('verify_add_document',),
    'documents': ('signed_view_signatures', 'action_share'),
    'details': ('sig_details', 'action_share'),
    'history': ('saved_history', 'activity_clear'),
    'browser-authentication': ('browser_nfc_method', None, 'browser_nfc_read'),
    'bookmark': ('browser_bookmark_title', 'browser_bookmark_icon'),
    'browser-data': ('browser_cache', 'browser_clear_selected'),
    'cards-current': ('eidui_card_saved_identities_title',),
    'identity': ('eidui_expiry',),
    'settings': ('diag_title',),
    'protect-menu-light': ('protect_title',),
    'protect-certificate-light': (None, 'protect_choose_certificate'),
    'protect-rsa-decrypt-light': (None, 'protect_read_card'),
    'protect-complete-light': (None, 'action_save_as'),
    'protect-decrypt-complete-light': (None, 'action_save_as'),
}
PANEL = re.compile(r'<GuideScreenshot\b[^>]*?src="/img/guide/[^"]+/([^/"]+)\.png"[^>]*?steps=\{(\[.*?\])\}\s*/>')


def matches(value, key, label):
    if key == 'cardface':
        # The overview page dot can also contain the holder's name.
        return 'ION POPESCU' in value and not re.search(r'2 (cards|carduri|карт)', value)
    if key == 'pin_field_description':
        prefix = label.split('%')[0].rstrip(', ')
        return bool(prefix) and value.startswith(prefix)
    return bool(label) and value == label


def marker(nodes, strings, key, width, height):
    if not key:
        return None
    label = strings.get(key, '').replace('%1$s', 'TSA')
    candidates = []
    for node in nodes:
        value = node.get('text') or node.get('content-desc') or ''
        if not matches(value, key, label):
            continue
        bounds = re.fullmatch(r'\[(\d+),(\d+)\]\[(\d+),(\d+)\]', node.get('bounds', ''))
        if bounds:
            left, top, right, bottom = map(int, bounds.groups())
            if left < right <= width and top < bottom <= height:
                candidates.append((left, top, right, bottom))
    if not candidates:
        return None
    left, top, _, bottom = max(candidates, key=lambda b: (b[2]-b[0]) * (b[3]-b[1]))
    x, y = left * 100 / width - 2, (top+bottom) * 50 / height
    if key == 'cardface':
        x, y = left * 100 / width + 4, top * 100 / height + 5
    return dict(x=round(max(3, min(97, x)), 1), y=round(max(3, min(97, y)), 1))


def align(panel, platform, locale, strings):
    name, raw = panel.groups()
    layout = LAYOUTS / f'{platform}-{locale}-{name}.xml'
    if name not in TARGETS or not layout.exists() or not layout.stat().st_size:
        return panel[0]
    nodes = list(ET.parse(layout).iter('node'))
    # Dialog windows and popup menus can be smaller than the screenshot.
    width, height = (1080, 2400) if platform == 'android-phone' else (1600, 1100)
    image = ROOT / 'website/static/img/guide' / platform / locale / f'{name}.png'
    if image.exists():
        with image.open('rb') as file:
            header = file.read(24)
        width, height = int.from_bytes(header[16:20], 'big'), int.from_bytes(header[20:24], 'big')
    steps = json.loads(raw)
    for step, key in zip(steps, TARGETS[name]):
        position = marker(nodes, strings, key, width, height)
        if position:
            step.update(position)
    return panel[0].replace(raw, json.dumps(steps, ensure_ascii=False))


def main():
    for locale, folder in [('en', 'values-en'), ('ro', 'values'), ('ru', 'values-ru')]:
        path = ROOT / 'android/app/src/main/res' / folder / 'strings.xml'
        strings = {node.get('name'): ''.join(node.itertext()) for node in ET.parse(path).getroot()}
        for platform, slug in [('android-phone', 'android'), ('android-tablet', 'android-tablet')]:
            source = (CONTENT / locale / f'{slug}.md').read_text()
            draft = PANEL.sub(lambda match: align(match, platform, locale, strings), source)
            output = DRAFTS / locale / f'{slug}.md'
            output.parent.mkdir(parents=True, exist_ok=True)
            output.write_text(draft)
    print(f'Review suggested callouts in {DRAFTS}. The canonical guides are unchanged.')


if __name__ == '__main__':
    main()

"""Build the app guides from one shared text per language.

Source: docs/user-guide/tasks/<en|ro|ru>.md. Format:
  === topic            a page; then title:, desc:, need: (items split by " | "), only:, anim:
  :::if tag tag … :::  text for some platforms (a platform id, `desktop` or `mobile`)
  {Label|Other label}  a button, by its English name in localization/catalog.json
  @shot scene          a picture; the lines below it, "target | text", are its numbered steps
A target is a button in braces, a text seen in the picture, or a #named place.
Positions come from docs/user-guide/callouts.json (scripts/docs/place-guide-callouts.py).
"""
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / 'docs/user-guide/tasks'
LOCALES = ('en', 'ro', 'ru')
# id: catalog platform, picture folder, tags
PLATFORMS = {
    'macos': ('apple', 'macos', ('desktop',)),
    'ios': ('apple', 'iphone', ('mobile',)),
    'ipad': ('apple', 'ipad', ('mobile',)),
    'android': ('android', 'android-phone', ('mobile',)),
    'android-tablet': ('android', 'android-tablet', ('mobile',)),
    'windows': ('windows', 'windows', ('desktop',)),
    'windows7': ('windows', 'windows7', ('desktop',)),
    'linux': ('linux', 'linux', ('desktop',)),
}
ORDER = ('setup', 'signing', 'usb-tokens', 'phone', 'computer', 'stamp', 'verification', 'browser', 'pin',
         'saved-cards', 'documents', 'protect', 'preferences', 'automation', 'approval', 'help')
MOVED = {'results': 'verification', 'encrypt-password': 'protect', 'decrypt-file': 'protect', 'remove-file': 'protect'}
NEED = {'en': 'You need', 'ro': 'Ai nevoie de', 'ru': 'Что понадобится'}
NOTHING = {'Nothing', 'Nimic', 'Ничего'}


class Labels:
    def __init__(self):
        self.names = {}
        for entry in json.loads((ROOT / 'localization/catalog.json').read_text())['entries']:
            english = entry['translations'].get('en')
            if isinstance(english, str):
                self.names.setdefault((entry['platform'], english.strip()), []).append(entry['translations'])

    def find(self, catalog, names, lang):
        for name in names.split('|'):
            found = [item[lang].strip() for item in self.names.get((catalog, name), []) if item.get(lang)]
            if found:
                return max(dict.fromkeys(found), key=found.count)
        return None


def applies(tags, platform):
    return platform in tags or any(tag in tags for tag in PLATFORMS[platform][2])


def read_topics(lang):
    topics = {}
    for block in re.split(r'^=== ', (SOURCE / f'{lang}.md').read_text(), flags=re.M)[1:]:
        lines = block.rstrip().split('\n')
        topic = {'id': lines.pop(0).strip()}
        while lines and (field := re.match(r'(title|desc|need|only|anim): (.+)', lines[0])):
            topic[field[1]] = field[2]
            lines.pop(0)
        topic['lines'] = lines
        topics[topic['id']] = topic
    assert set(topics) == set(ORDER), (lang, set(topics) ^ set(ORDER))
    return topics


def select(lines, platform):
    keep, result = True, []
    for line in lines:
        if line.startswith(':::if '):
            keep = applies(line.split()[1:], platform)
        elif line == ':::':
            keep = True
        elif keep:
            result.append(line)
    return result


def platform_topics(topics, platform):
    return [topics[name] for name in ORDER
            if 'only' not in topics[name] or applies(topics[name]['only'].split(), platform)]


def panels(platform, lang, topics, labels, problems):
    """Every picture of a platform: (topic, scene, steps); used by the page builder and the placement tool."""
    for topic in platform_topics(topics, platform):
        lines = select(topic['lines'], platform)
        for index, line in enumerate(lines):
            if line.startswith('@shot '):
                yield topic['id'], line[6:].strip(), read_steps(lines, index + 1, platform, lang, labels, problems)[0]


def read_steps(lines, index, platform, lang, labels, problems):
    steps = []
    while index < len(lines) and (row := re.match(r'(\{[^}]+\}|#[\w-]+|[\w.-]+) \| (.+)', lines[index])):
        steps.append((row[1], buttons(row[2], platform, lang, labels, problems)))
        index += 1
    return steps, index


def buttons(text, platform, lang, labels, problems):
    def name(match):
        found = labels.find(PLATFORMS[platform][0], match[1], lang)
        if not found:
            problems.append(f'{platform}/{lang}: no button named {match[1]}')
        return found or match[1].split('|')[0]
    return re.sub(r'\{([^}]+)\}', name, text)


def plain(text):
    return re.sub(r'`|\[([^\]]+)\]\([^)]*\)', lambda match: match[1] or '', text)


def body(topic, platform, lang, topics, labels, callouts, problems):
    names = {item['id'] for item in platform_topics(topics, platform)}
    asset, lines = PLATFORMS[platform][1], select(topic['lines'], platform)
    result, index, count, heading = [], 0, 0, topic['title']

    def text(value):
        value = buttons(value, platform, lang, labels, problems)

        def link(match):
            target = match[2]
            if target.startswith(('/', 'http')):
                return match[0]
            if target not in names:
                problems.append(f'{platform}/{lang}/{topic["id"]}: link to missing page {target}')
            return f'[{match[1]}](./{target}.md)'
        return re.sub(r'\[([^\]]+)\]\(([^)]+)\)', link, value)

    while index < len(lines):
        line = lines[index]
        index += 1
        if line.startswith('## '):
            heading = line[3:]
        if not line.startswith('@shot '):
            result.append(text(line))
            continue
        scene = line[6:].strip()
        steps, index = read_steps(lines, index, platform, lang, labels, problems)
        source = f'/img/guide/{asset}/{lang}/{scene}.png'
        if (ROOT / 'website/static' / source[1:]).exists():
            values = []
            for target, words in steps:
                box = callouts.get(f'{asset}/{lang}/{scene}', {}).get(target)
                values.append({**(dict(zip('xywh', box)) if box else {}), 'text': plain(words)})
                if not box:
                    problems.append(f'{asset}/{lang}/{scene}: no position for {target}')
            result += ['', f'<GuideScreenshot src="{source}" alt={json.dumps(plain(heading).replace('*', ''), ensure_ascii=False)} '
                       f'steps={{{json.dumps(values, ensure_ascii=False)}}} />', '']
            count += 1
        else:
            problems.append(f'{asset}/{lang}/{scene}: no picture')
            result += ['', *(f'{number}. {text(words)}' for number, (_, words) in enumerate(steps, 1)), '']
    return re.sub(r'\n{3,}', '\n\n', '\n'.join(result)).strip() + '\n', count


def needs(topic, platform, lang, links):
    items = []
    for item in topic['need'].split(' | '):
        if scoped := re.match(r':([\w -]+): (.+)', item):
            if not applies(scoped[1].split(), platform):
                continue
            item = scoped[2]
        items.append(links(item))
    if items[0] in NOTHING:
        return ''
    return f'<div className="guide-needs">\n\n**{NEED[lang]}**\n\n' + '\n'.join(f'- {item}' for item in items) + '\n\n</div>\n\n'


def build(names, frontmatter, doc_root):
    """Return ({path: text}, navigation entries, coverage rows, problems)."""
    labels = Labels()
    callouts_file = ROOT / 'docs/user-guide/callouts.json'
    callouts = json.loads(callouts_file.read_text()) if callouts_file.exists() else {}
    bookmarks = json.loads((SOURCE / 'old-bookmarks.json').read_text())
    texts = {lang: read_topics(lang) for lang in LOCALES}
    outputs, entries, coverage, problems = {}, [], [], []
    for platform, (_, asset, _) in PLATFORMS.items():
        chosen = [topic['id'] for topic in platform_topics(texts['en'], platform)]
        entry = {'id': platform, 'labels': names[platform], 'assetPlatform': asset, 'kind': 'app', 'anchors': {}, 'topics': [
            {'id': name, 'labels': {l: texts[l][name]['title'] for l in LOCALES},
             'descriptions': {l: texts[l][name]['desc'] for l in LOCALES}, 'headings': {}, 'panels': {}} for name in chosen]}
        for lang in LOCALES:
            total = 0
            folder = doc_root(lang) / 'platforms' / platform
            for position, name in enumerate(chosen):
                topic = texts[lang][name]
                content, count = body(topic, platform, lang, texts[lang], labels, callouts, problems)
                total += count
                item = entry['topics'][position]
                item['panels'][lang] = count
                item['headings'][lang] = re.findall(r'^## (.+)$', content, re.M)
                page = frontmatter({
                    'title': f'{topic["title"]} — {names[platform][lang]}', 'sidebar_label': topic['title'],
                    'sidebar_position': position + 1, 'description': topic['desc'],
                    'pagination_prev': f'platforms/{platform}/{chosen[position - 1]}' if position else f'platforms/{platform}',
                    'pagination_next': f'platforms/{platform}/{chosen[position + 1]}' if position + 1 < len(chosen) else None})
                if count:
                    page += "import GuideScreenshot from '@site/src/components/GuideScreenshot';\n"
                animation = ''
                if 'anim' in topic:
                    source = f'/img/guide/{asset}/{lang}/{topic["anim"]}.gif'
                    if (ROOT / 'website/static' / source[1:]).exists():
                        page += "import GuideAnimation from '@site/src/components/GuideAnimation';\n"
                        animation = f'<GuideAnimation src="{source}" alt={json.dumps(topic["desc"], ensure_ascii=False)} />\n\n'
                    else:
                        problems.append(f'{asset}/{lang}: no animation {topic["anim"]}')
                links = lambda value: re.sub(r'\]\(([a-z-]+)\)', r'](./\1.md)', value)
                page += f'\n# {topic["title"]}\n\n{topic["desc"]}\n\n{needs(topic, platform, lang, links)}{animation}{content}'
                outputs[folder / f'{name}.md'] = page
            if platform in bookmarks:
                for old, new in MOVED.items():
                    if old == 'remove-file' and 'mobile' in PLATFORMS[platform][2] or old == 'results' and platform == 'windows':
                        continue
                    outputs[folder / f'{old}.md'] = frontmatter({
                        'title': texts[lang][new]['title'], 'unlisted': True, 'pagination_prev': None, 'pagination_next': None}) + (
                        "import GuideMoved from '@site/src/components/GuideMoved';\n\n"
                        f'<GuideMoved to="/docs/platforms/{platform}/{new}/" />\n\n[{texts[lang][new]["title"]}](./{new}.md)\n')
            entry['anchors'][lang] = {anchor: MOVED.get(topic, topic) + '/' for anchor, topic in
                                      bookmarks.get(platform, {}).get(lang, {}).items()}
            coverage.append({'platform': platform, 'locale': lang, 'topics': len(chosen), 'panels': total,
                             'redirects': len(entry['anchors'][lang])})
        entries.append(entry)
    return outputs, entries, coverage, problems

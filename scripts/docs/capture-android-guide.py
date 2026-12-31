#!/usr/bin/env python3
"""Capture the Android scenes of docs/user-guide/capture-contract.md on an explicit, rooted emulator.

Every scene starts a fresh process of the Debug app with fictional data (DemoMode, src/debug) and is checked before
its picture is written. GUIDE_ANDROID_SERIAL chooses the emulator; GUIDE_CAPTURE_PLATFORM, GUIDE_CAPTURE_LANGUAGE and
GUIDE_CAPTURE_STATES (comma separated) limit the run.
"""
import hashlib, io, json, os, pathlib, re, subprocess, time
import xml.etree.ElementTree as ET
from PIL import Image

ROOT = pathlib.Path(__file__).resolve().parents[2]
ADB = os.environ.get('GUIDE_ADB', str(pathlib.Path.home() / 'Library/Android/sdk/platform-tools/adb'))
SERIAL = os.environ.get('GUIDE_ANDROID_SERIAL', 'emulator-5562')
if not re.fullmatch(r'emulator-\d+', SERIAL):
    raise SystemExit('Choose an explicit Android emulator serial.')
APP = 'md.esemnbun.app'
APK = ROOT / 'android/app/build/outputs/apk/debug/app-debug.apk'
FIXTURES = ROOT / 'scripts/docs/android-guide'
OUT = ROOT / 'website/static/img/guide'
XML = ROOT / '.local/guide-layouts/android'
XML.mkdir(parents=True, exist_ok=True, mode=0o700)
LAYOUTS = [('android-phone', 1080, 2400, 420), ('android-tablet', 1920, 1200, 240)]
# The sample contract is dated 15 December 2026; the documents are signed on the 28th.
CLOCK = '122809412026.00'
FORBIDDEN = ('demo', 'fictional', 'fictiv', 'фиктив', 'not-signed')


def scene(name, scenario, page, keys, dialog=None, expand=None, method='reader', step=None, stamp=False, pairing=None,
          ready=None, texts=(), only=None):
    """[keys]: string resources that must be visible, [texts]: plain texts that must be."""
    return dict(name=name, scenario=scenario, page=page, keys=keys, dialog=dialog, expand=expand, method=method, step=step,
                stamp=stamp, pairing=pairing, ready=ready or 'ready:' + page, texts=texts, only=only)


SCENES = [
    scene('connect', 'noreader', 'sign', ['guided_choose']),
    scene('sign-empty', 'one', 'sign', ['guided_choose']),
    scene('sign', 'one-document', 'sign', ['guided_continue', 'file_no_signature'], texts=('contract.pdf',)),
    scene('sign-signers', 'signers', 'sign', ['guided_continue', 'file_signatures_existing'], texts=('contract.pdf', 'RUSU ANA')),
    scene('sign-token', 'epass-tokens', 'sign', ['guided_continue'], texts=('contract.pdf',)),
    scene('nfc-sign', 'noreader', 'sign', ['guided_contactless'], method='nfc', only='android-phone'),
    scene('stamp', 'one-document', 'sign', ['stamp_title'], stamp=True),
    scene('pin', 'pin-one', 'sign', ['pin_title', 'pin_remember', 'action_sign'], texts=('contract.pdf',)),
    scene('progress', 'one-document', 'sign', ['step_signing'], step='Signing', ready='capture-scroll-ready:sign', texts=('contract.pdf',)),
    scene('success', 'one-result', 'sign', ['results_documents'], texts=('contract-semnat.pdf',)),
    scene('sign-failure', 'one-failure', 'sign', ['guided_continue'], texts=('contract.pdf',)),
    scene('verify-empty', 'one', 'verify', ['guided_choose']),
    scene('verify', 'verify-valid', 'verify', ['verdict_valid'], ready='capture-scroll-ready:verify'),
    scene('verify-details', 'verify-valid', 'verify', ['sig_certificate_details'], expand='certificate', texts=('MDQSign',)),
    scene('verify-invalid', 'verify-invalid', 'verify', ['verdict_invalid'], ready='capture-scroll-ready:verify'),
    scene('documents', 'saved-documents', 'activity', ['saved_signed'], texts=('contract-semnat.pdf', 'cerere-semnat.pdf')),
    scene('details', 'saved-documents', 'activity', ['saved_details', 'verdict_valid'], dialog='document-details',
          ready='capture-ready:activity'),
    scene('browser', 'browser-on', 'browser', ['browser_bookmarks', 'browser_service']),
    scene('browser-consent', 'pin-browser', 'browser', ['pin_title', 'pin_remember', 'action_sign'], texts=('contract.pdf',)),
    scene('browser-settings', 'browser-on', 'browser', ['browser_authentication_method']),
    scene('cards', 'card-records', 'settings', ['eidui_card_saved_identities_title', 'eidui_default_badge'], dialog='saved-cards',
          texts=('POPESCU ION', 'RUSU ANA')),
    scene('card-details', 'card-records', 'settings', ['card_details_title', 'eidui_photo_filename'], dialog='saved-cards',
          texts=('POPESCU ION',)),
    scene('tokens', 'epass-tokens', 'settings', ['token_list_title', 'card_pin_saved'], dialog='tokens'),
    scene('pin-change', 'one', 'sign', ['pin_rule_match']),
    scene('pin-changed', 'one', 'sign', ['action_close']),
    scene('protect-password', 'one', 'activity', ['protect_title', 'protect_confirm_password'], dialog='protect-encrypt',
          texts=('contract.pdf',)),
    scene('protect-decrypt', 'one', 'activity', ['protect_title', 'protect_decrypt'], dialog='protect-decrypt'),
    scene('protect-remove', 'saved-documents', 'activity', ['saved_delete', 'saved_delete_warning']),
    scene('settings', 'one', 'settings', ['settings_card_reader']),
    scene('stamp-settings', 'one', 'settings', ['stamp_title', 'stamp_browser']),
    scene('phone-scan', 'card-records', 'settings', ['computer_scan_title', 'computer_scan_hint'], dialog='computer', method='nfc'),
    scene('phone-code', 'card-records', 'settings', ['computer_pair_code_body'], texts=('Laptop',), dialog='computer', method='nfc', pairing='code'),
]
if os.environ.get('GUIDE_CAPTURE_STATES'):
    selected = set(os.environ['GUIDE_CAPTURE_STATES'].split(','))
    SCENES = [item for item in SCENES if item['name'] in selected]


def run(*args, timeout=60):
    return subprocess.check_output([ADB, '-s', SERIAL, *map(str, args)], stderr=subprocess.STDOUT, timeout=timeout)


def sh(*args):
    return run('shell', *args, timeout=120)


def layout():
    for _ in range(4):
        try:
            sh('uiautomator', 'dump', '/sdcard/esb-guide.xml')
            return sh('cat', '/sdcard/esb-guide.xml')
        except subprocess.CalledProcessError:
            time.sleep(.5)
    raise RuntimeError('The screen never settled')


def nodes(xml):
    """Visible texts and descriptions of the app's windows with their pixel boxes, clipped to the screen."""
    found = []
    for node in ET.fromstring(xml).iter('node'):
        value = node.get('text') or node.get('content-desc')
        box = list(map(int, re.findall(r'-?\d+', node.get('bounds') or '')))
        if node.get('package') != APP or not value or len(box) != 4:
            continue
        box = [max(box[0], 0), max(box[1], 0), min(box[2], w), min(box[3], h)]
        if box[2] > box[0] and box[3] > box[1]:
            found.append((value, box, node))
    return found


def center(box):
    return (box[0] + box[2]) // 2, (box[1] + box[3]) // 2


def tap(value, last=False, partial=False):
    for _ in range(4):
        hits = [box for text, box, _ in nodes(layout()) if text == value or (partial and value in text)]
        if hits:
            sh('input', 'tap', *center(hits[-1 if last else 0]))
            time.sleep(.6)
            return
        time.sleep(.4)
    raise RuntimeError('Cannot find ' + value)


def swipe(start, end, x=.5):
    sh('input', 'swipe', int(w * x), int(h * start), int(w * x), int(h * end), '1800')
    time.sleep(.5)


def hide_keyboard():
    # Back closes an open sheet too, so it is sent only while the keyboard is there.
    if b'mInputShown=true' in sh('dumpsys', 'input_method'):
        sh('input', 'keyevent', '4')
        time.sleep(.6)


strings = {}


def label(key):
    return strings[key]


def load_strings(language):
    folder = 'values' if language == 'ro' else 'values-' + language
    root = ET.parse(ROOT / f'android/app/src/main/res/{folder}/strings.xml').getroot()
    strings.clear()
    strings.update({node.get('name'): re.sub(r"\\(['\"@?])", r'\1', ''.join(node.itertext()).strip('"')).replace('\\n', '\n')
                    for node in root.iter('string')})


def type_new_pin():
    """Example digits in the change sheet, shown as dots. The fake card in the reader accepts any of them."""
    tap(label('card_options'))
    tap(label('pin_change_title'))
    fields = [box for _, box, node in nodes(layout()) if node.get('class') == 'android.widget.EditText']
    if len(fields) != 3:
        fields = [list(map(int, re.findall(r'\d+', node.get('bounds')))) for node in ET.fromstring(layout()).iter('node')
                  if node.get('class') == 'android.widget.EditText']
    sh('input', 'tap', *center(fields[0]))
    time.sleep(.6)
    for index, digits in enumerate(('13572468', '24681357', '24681357')):
        sh('input', 'text', digits)
        time.sleep(.3)
        if index < 2:
            sh('input', 'keyevent', '61')
            time.sleep(.3)
    hide_keyboard()


def prepare(name):
    """What a person taps between the opened page and the picture."""
    if name in ('pin', 'browser-consent', 'phone-code'):
        wanted = label('computer_pair_code_body' if name == 'phone-code' else 'pin_title')
        for _ in range(12):
            if any(text == wanted for text, _, _ in nodes(layout())):
                break
            time.sleep(1)
        time.sleep(.8)
        if name != 'phone-code':
            # Made-up digits, shown as dots, so the Sign button is active. They are never submitted.
            sh('input', 'text', '135724')
            time.sleep(.5)
            tap(label('pin_title'))
        hide_keyboard()
    elif name == 'browser-settings':
        tap(label('browser_reader_short'))
    elif name == 'card-details':
        tap('POPESCU ION')
        time.sleep(1.2)
    elif name == 'pin-change':
        type_new_pin()
    elif name == 'pin-changed':
        type_new_pin()
        tap(label('pin_change_title'), last=True)
        time.sleep(4)
    elif name == 'protect-remove':
        tap(label('action_more'), last=False)
        tap(label('saved_delete'))
    elif name == 'stamp-settings':
        for _ in range(8):
            top = next((box[1] for text, box, _ in nodes(layout()) if text == label('stamp_title')), None)
            if top is not None and top < h * .3:
                break
            distance = .3 if top is None else min(.4, top / h - .2)
            swipe(.75, .75 - distance)
        else:
            raise RuntimeError('The stamp section is not in view')
    elif name == 'phone-scan':
        tap(label('computer_connect'))
        time.sleep(1)


def system_server():
    return sh('getprop', 'sys.boot_completed').strip(), sh('pidof', 'system_server').strip()


def settle():
    """A busy computer can restart Android's own processes: wait, then hide the clock and dialogs again."""
    global server
    if (current := system_server()) == server:
        return
    for _ in range(180):
        if current[0] == b'1' and b'mCurrentFocus=Window' in sh('dumpsys', 'window'):
            break
        time.sleep(1)
        current = system_server()
    time.sleep(8)
    server = current
    sh('wm', 'dismiss-keyguard')
    quiet_status_bar()


def start(item):
    settle()
    # Typed text leaves touch mode, which marks a focused control on the next pages; a tap on the status bar restores it.
    sh('input', 'tap', w // 2, 10)
    sh('am', 'force-stop', APP)
    sh('date', CLOCK)
    run('logcat', '-c')
    args = ['am', 'start', '-W', '--activity-single-top', '-n', f'{APP}/md.moldsign.app.MainActivity', '--es', 'demo', item['scenario'],
            '--es', 'demo_page', item['page'], '--ez', 'store_capture', 'true', '--es', 'capture_method', item['method']]
    for key, extra in (('dialog', 'capture_dialog'), ('expand', 'capture_expand'), ('step', 'capture_step'), ('pairing', 'capture_pairing')):
        if item[key]:
            args += ['--es', extra, item[key]]
    if item['stamp']:
        args += ['--ez', 'stamp_preview', 'true']
    sh(*args)
    for _ in range(100):
        if item['ready'] in run('logcat', '-d', '-s', 'MoldSignDemo:I').decode(errors='replace'):
            break
        time.sleep(.15)
    else:
        raise RuntimeError(f"Not ready: {platform}/{lang}/{item['name']}")
    time.sleep(1.2)


def check(item, xml):
    where = f"{platform}/{lang}/{item['name']}"
    if f'package="{APP}"'.encode() not in xml:
        raise RuntimeError('Unexpected foreground window: ' + where)
    shown = [text for text, _, _ in nodes(xml)]
    everything = '\n'.join(shown)
    for wanted in [label(key) for key in item['keys']] + list(item['texts']):
        if wanted.split('%')[0].strip() not in everything:
            raise RuntimeError(f'Missing "{wanted}": {where}')
    if item['name'] in ('pin', 'browser-consent') and not any(re.fullmatch('[•●]{6}', text) for text in shown):
        raise RuntimeError('The typed digits are not shown as six dots: ' + where)
    if any(word in everything.lower() for word in FORBIDDEN):
        raise RuntimeError('Demo wording in guide capture: ' + where)


def capture():
    """The picture, once two in a row are the same."""
    previous = None
    for _ in range(8):
        data = run('exec-out', 'screencap', '-p')
        image = Image.open(io.BytesIO(data)).convert('RGB')
        if image.size != (w, h):
            raise RuntimeError(f'Unexpected size {image.size}')
        if previous is not None and image.tobytes() == previous:
            break
        previous = image.tobytes()
        time.sleep(.4)
    output = io.BytesIO()
    image.save(output, 'PNG', optimize=True)
    return output.getvalue()


def labels(xml):
    percent = lambda value, whole: round(value * 100 / whole, 2)
    found = []
    for text, box, _ in nodes(xml):
        entry = {'text': text, 'x': percent(box[0], w), 'y': percent(box[1], h),
                 'w': percent(box[2] - box[0], w), 'h': percent(box[3] - box[1], h)}
        if entry not in found:
            found.append(entry)
    return found


def quiet_status_bar():
    # Reset Android's demo clock after a density switch or status icons can duplicate.
    demo = ['am', 'broadcast', '--user', '0', '-a', 'com.android.systemui.demo', '--es', 'command']
    sh('settings', 'put', 'system', 'time_12_24', '24')
    sh('settings', 'put', 'global', 'sysui_demo_allowed', '1')
    sh(*demo, 'exit')
    time.sleep(.5)
    for command, options in [('enter', []), ('clock', ['--es', 'hhmm', '0941']), ('notifications', ['--es', 'visible', 'false']),
                             ('battery', ['--es', 'level', '100', '--es', 'plugged', 'false']),
                             ('network', ['--es', 'mobile', 'hide', '--es', 'wifi', 'show', '--es', 'level', '4', '--es', 'fully', 'true'])]:
        sh(*demo, command, *options)


def push(source, name):
    run('push', source, '/data/local/tmp/esb-guide-file')
    sh('chmod', '644', '/data/local/tmp/esb-guide-file')
    sh('run-as', APP, 'cp', '/data/local/tmp/esb-guide-file', name)


run('wait-for-device', timeout=120)
for _ in range(120):
    if sh('getprop', 'sys.boot_completed').strip() == b'1':
        break
    time.sleep(1)
else:
    raise RuntimeError('Android emulator boot did not complete')
run('root')
time.sleep(1.5)
run('wait-for-device', timeout=120)
run('install', '-r', APK, timeout=180)
sh('pm', 'clear', APP)
for permission in ('CAMERA', 'POST_NOTIFICATIONS', 'BLUETOOTH_ADVERTISE', 'BLUETOOTH_CONNECT'):
    sh('pm', 'grant', APP, 'android.permission.' + permission)
sh('wm', 'dismiss-keyguard')
sh('run-as', APP, 'mkdir', '-p', 'cache/qa-capture', 'shared_prefs')
for fixture in ('card-1.der', 'card-2.der', 'scanner.jpg'):
    push(FIXTURES / fixture, 'cache/qa-capture/' + fixture)
notice = XML / 'notice.xml'
notice.write_text('<?xml version="1.0" encoding="utf-8"?><map><boolean name="independence_notice_v1" value="true" /></map>')
push(notice, 'shared_prefs/public_information.xml')
# Pages that hide from screenshots hold only fictional data here; Android's own switch for test builds shows them.
sh('settings', 'put', 'secure', 'disable_secure_windows', '1')
sh('settings', 'put', 'global', 'hide_error_dialogs', '1')
sh('settings', 'put', 'global', 'auto_time', '0')
sh('settings', 'put', 'global', 'auto_time_zone', '0')
sh('cmd', 'alarm', 'set-timezone', 'Europe/Chisinau')
sh('settings', 'put', 'system', 'accelerometer_rotation', '0')
sh('wm', 'user-rotation', 'lock', '0')
sh('cmd', 'uimode', 'night', 'no')
for key in ['window_animation_scale', 'transition_animation_scale', 'animator_duration_scale']:
    sh('settings', 'put', 'global', key, '0')
# Let AppCompat complete its one-time stored-language migration before choosing
# the first capture locale; migration can otherwise overwrite that first choice.
sh('am', 'start', '-W', '-n', f'{APP}/md.moldsign.app.MainActivity', '--es', 'demo', 'cards', '--ez', 'store_capture', 'true')
time.sleep(2)
sh('am', 'force-stop', APP)

apk_sha = hashlib.sha256(APK.read_bytes()).hexdigest()
source_commit = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=ROOT, text=True).strip()
source_dirty = bool(subprocess.check_output(['git', 'status', '--porcelain', '--', 'android'], cwd=ROOT, text=True).strip())
android = sh('getprop', 'ro.build.version.release').decode().strip()
problems = []
for platform, w, h, density in LAYOUTS:
    if os.environ.get('GUIDE_CAPTURE_PLATFORM', platform) != platform:
        continue
    evidence = ROOT / f'docs/user-guide/evidence/{platform}.json'
    evidence.parent.mkdir(parents=True, exist_ok=True)
    summary = json.loads(evidence.read_text()) if evidence.exists() else {'screenshots': []}
    summary.update({'asset': platform, 'build': 'Debug build of the source commit', 'android': android, 'layout': f'{w}x{h} at {density} dpi',
                    'data': 'fictional', 'hardwareUsed': False, 'realPinEntered': False})
    sh('wm', 'size', f'{w}x{h}')
    sh('wm', 'density', density)
    time.sleep(3)
    server = None
    for lang in ['en', 'ro', 'ru']:
        if os.environ.get('GUIDE_CAPTURE_LANGUAGE', lang) != lang:
            continue
        load_strings(lang)
        sh('am', 'force-stop', APP)
        sh('cmd', 'locale', 'set-app-locales', APP, '--locales', lang)
        push(ROOT / f'docs/user-guide/samples/contract-{lang}.pdf', 'cache/qa-capture/contract.pdf')
        folder = OUT / platform / lang
        folder.mkdir(parents=True, exist_ok=True)
        for item in SCENES:
            if item['only'] not in (None, platform):
                continue
            for attempt in range(3):
                try:
                    start(item)
                    prepare(item['name'])
                    data = capture()
                    xml = layout()
                    check(item, xml)
                    break
                except (RuntimeError, IndexError, ET.ParseError, subprocess.SubprocessError) as error:
                    failure = f"{platform}/{lang}/{item['name']}: {error}"
            else:
                problems.append(str(failure))
                print('PROBLEM', failure, flush=True)
                (XML / f"{platform}-{lang}-{item['name']}-problem.png").write_bytes(run('exec-out', 'screencap', '-p'))
                continue
            (XML / f"{platform}-{lang}-{item['name']}.xml").write_bytes(xml)
            path = folder / (item['name'] + '.png')
            path.write_bytes(data)
            record = {'file': str(path.relative_to(ROOT)), 'language': lang, 'scene': item['name'], 'pixels': [w, h],
                      'sha256': hashlib.sha256(data).hexdigest(), 'sourceCommit': source_commit, 'sourceHasLocalChanges': source_dirty,
                      'apkSha256': apk_sha, 'scenario': item['scenario'], 'labels': labels(xml)}
            summary['screenshots'] = sorted([r for r in summary['screenshots'] if r['file'] != record['file']] + [record],
                                            key=lambda r: r['file'])
            evidence.write_text(json.dumps(summary, ensure_ascii=False, indent=1) + '\n')
            print(platform, lang, item['name'], flush=True)
sh('am', 'force-stop', APP)
sh('settings', 'delete', 'secure', 'disable_secure_windows')
sh('wm', 'size', 'reset')
sh('wm', 'density', 'reset')
if problems:
    raise SystemExit('\n'.join(problems))

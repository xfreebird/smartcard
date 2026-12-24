"""Guide generators and capture drivers for Linux, Apple mobile and the CLI, without devices or VMs."""
import json
import os
from pathlib import Path
import re
from types import SimpleNamespace
from unittest.mock import patch

from PIL import Image

from support import TempCase, completed, image_size, load, png, run


class LinuxGuideTests(TempCase):
    def test_numbered_panels_use_recorded_coordinates(self):
        guide = load('scripts/documentation/generate-linux-guide.py')
        guide.ROOT = self.tmp
        guide.main()
        english = (self.tmp / 'docs/user-guide/content/en/linux.md').read_text()
        self.assertTrue(english.startswith('---\ntitle: "Linux — illustrated desktop guide"\nsidebar_position: 7\n---'))
        first = re.search(r'<GuideScreenshot src="/img/guide/linux/en/connect.png" alt="Connect a reader" steps=\{(.+)\} />', english)
        self.assertEqual([(step['x'], step['y']) for step in json.loads(first.group(1))], guide.COORDS[0])
        self.assertIn('<GuideScreenshot src="/img/guide/linux/en/history-confirm.png"', english)
        self.assertIn('start={3}', english)
        self.assertEqual(english.count('<GuideScreenshot '), len(guide.NAMES) + 1)
        for lang in ('ro', 'ru'):
            self.assertIn(f'/img/guide/linux/{lang}/details.png', (self.tmp / f'docs/user-guide/content/{lang}/linux.md').read_text())


class AppleMobileGuideTests(TempCase):
    def setUp(self):
        super().setUp()
        self.guide = load('scripts/documentation/generate-apple-mobile-guides.py')
        self.guide.ROOT = self.tmp

    def test_ipad_markers_are_mapped_into_cropped_captures(self):
        name, (left, top, right, bottom) = next(iter(self.guide.IPAD_CROPS.items()))
        x, y = self.guide.IPAD_COORDS[name][0]
        panel = self.guide.shot('ipad', 'en', name, 'signSteps' if name == 'sign' else 'cardsSteps')
        steps = json.loads(re.search(r'steps=\{(.+)\} />', panel).group(1))
        self.assertEqual((steps[0]['x'], steps[0]['y']),
                         (round((x - 100 * left) / (right - left), 1), round((y - 100 * top) / (bottom - top), 1)))
        self.assertIn('caption="Native iPad portrait capture', panel)
        phone = self.guide.shot('iphone', 'ru', 'sign', 'signSteps')
        self.assertIn('"x": 50, "y": 71', phone)
        self.assertNotIn('caption=', phone)

    def test_build_and_targeted_refresh_preserve_prose(self):
        settings = list(self.guide.COORDS['settings'])
        for form in ('iphone', 'ipad'):
            for lang in ('en', 'ro', 'ru'):
                self.guide.build(form, lang)
        guide = self.tmp / 'docs/user-guide/content/en/ios.md'
        text = guide.read_text()
        self.assertIn('[iPhone](./ios.md) · [iPad](./ipad.md)', text)
        self.assertIn('1. Open Shortcuts, add an action and search for eSemnBun.', text)
        self.assertEqual(self.guide.COORDS['settings'], settings)
        self.assertIn('"x": 86, "y": 65', text)  # discovery panel uses its own settings marker
        edited = re.sub(r'<GuideScreenshot src="/img/guide/iphone/en/pin\.png"[^\n]* />', '<GuideScreenshot src="/img/guide/iphone/en/pin.png" old />',
                        text).replace('# iPhone', '# iPhone (edited prose)')
        guide.write_text(edited)
        self.guide.refresh_screenshots(['pin'])
        refreshed = guide.read_text()
        self.assertIn('# iPhone (edited prose)', refreshed)
        self.assertNotIn(' old />', refreshed)
        with self.assertRaisesRegex(ValueError, 'Unknown screenshot names: nope'):
            self.guide.refresh_screenshots(['nope'])
        guide.write_text('no panels')
        with self.assertRaisesRegex(ValueError, 'Expected one pin panel'):
            self.guide.refresh_screenshots(['pin'])

    def test_command_line_builds_all_guides_or_refreshes_selected_panels(self):
        self.assertEqual(run('scripts/documentation/generate-apple-mobile-guides.py', root=self.tmp).code, 0)
        self.assertEqual(len(list((self.tmp / 'docs/user-guide/content').glob('*/i*.md'))), 6)
        result = run('scripts/documentation/generate-apple-mobile-guides.py', '--only-screenshots', 'sign,stamp', root=self.tmp)
        self.assertEqual(result.code, 0)


class CliGuideTests(TempCase):
    script = 'scripts/documentation/generate-cli-guides.py'

    def test_delegates_to_canonical_guides_without_overwriting_sources_or_examples(self):
        guide = self.tmp / 'docs/user-guide/content/ro/macos-cli.md'
        panel = self.tmp / 'website/static/img/guide/linux-cli/ru/mcp.svg'
        for file in (guide, panel):
            file.parent.mkdir(parents=True)
            file.write_text('reviewed content')
        for args, code in (([], 0), (['--check'], 1)):
            with patch('subprocess.run', return_value=completed([], code)) as organize:
                result = run(self.script, *args, root=self.tmp)
            self.assertEqual(result.code, code)
            organize.assert_called_once()
            self.assertEqual(organize.call_args.args[0][1:],
                             [str(self.tmp.resolve() / 'scripts/docs/organize-user-guides.py'), *args])
            self.assertEqual(organize.call_args.kwargs['cwd'], self.tmp.resolve())
            self.assertEqual([file.read_text() for file in (guide, panel)], ['reviewed content'] * 2)

    def test_opt_in_evidence_uses_only_read_only_cli_commands(self):
        binary = self.tmp / 'swift/MoldSignKit/.build/debug/esemnbun'
        binary.parent.mkdir(parents=True)
        binary.write_bytes(b'cli')
        (self.tmp / 'docs/user-guide').mkdir(parents=True)
        responses = [completed([], stdout='{"ok":true}', stderr=""),
                     completed([], 2, stdout='{"status":"no_recognized_signature"}', stderr="")]
        with patch('subprocess.run', side_effect=responses) as probes, patch('subprocess.check_output', return_value='abc\n'):
            result = run(self.script, '--record-evidence', root=self.tmp)
        self.assertEqual(result.code, 0, result.stderr)
        evidence = json.loads((self.tmp / 'docs/user-guide/cli-evidence.json').read_text())
        self.assertEqual(evidence['commit'], 'abc')
        self.assertEqual([item['exit'] for item in evidence['observations']], [0, 2])
        self.assertEqual([call.args[0][1:] for call in probes.call_args_list], [
            ['capabilities', '--json'], ['verify', '--json', 'swift/MoldSignKit/Tests/MoldSignKitTests/Fixtures/unsigned.pdf']])

    def test_failed_probe_does_not_replace_evidence(self):
        with patch('subprocess.run', return_value=completed([], 1)):
            result = run(self.script, '--record-evidence', root=self.tmp)
        self.assertIn('Unexpected exit code', result.code)
        self.assertFalse((self.tmp / 'docs/user-guide/cli-evidence.json').exists())


class Console:
    """A launched simulator console that reports readiness on a real pipe."""

    def __init__(self, ready=True):
        read, write = os.pipe()
        os.write(write, b'launching\nMSIGN_DEMO_READY\n' if ready else b'starting\n')
        os.close(write)
        self.stdout = os.fdopen(read, 'rb', buffering=0)
        self.ready = ready
        self.terminated = False

    def poll(self):
        return None if self.ready else 1

    def terminate(self):
        self.terminated = True

    def wait(self, timeout=None):
        self.stdout.close()
        return 0


class AppleMobileCaptureTests(TempCase):
    def setUp(self):
        super().setUp()
        self.app = self.tmp / 'eSemnBun.app'
        self.app.mkdir()
        (self.app / 'eSemnBun').write_bytes(b'binary')
        (self.app / 'eSemnBun.debug.dylib').write_bytes(b'..MSIGN_DEMO_SCENARIO..MSIGN_CAPTURE_METHOD..')
        self.output = self.tmp / 'out'

    def capture(self, *extra, ready=True):
        consoles, launched = [], []
        self.commands = []

        def popen(command, **kwargs):
            launched.append((command, kwargs['env']))
            consoles.append(Console(ready))
            return consoles[-1]

        def simctl(command, **kwargs):
            self.commands.append(command)
            if 'screenshot' in command:
                png(command[-1])
            return completed(command)
        with patch('subprocess.Popen', popen), patch('subprocess.run', simctl), patch('time.sleep'):
            result = run('scripts/documentation/capture-apple-mobile-guides.py', 'SIM-1', self.app, self.output, *extra, env={})
        return result, launched, consoles

    def test_selected_scenarios_are_captured_per_language(self):
        result, launched, consoles = self.capture('--only', 'stamp,settings')
        self.assertEqual(result.code, 0, result.stderr)
        self.assertEqual(len(launched), 6)
        stamp_env = launched[0][1]
        self.assertEqual(stamp_env['SIMCTL_CHILD_MSIGN_QA_STAMP_PREVIEW'], '1')
        self.assertEqual(stamp_env['SIMCTL_CHILD_MSIGN_DEMO_FILES'], 'fixture-single')
        self.assertEqual(launched[1][1]['SIMCTL_CHILD_MSIGN_DEMO_TAB'], 'settings')
        self.assertIn('-bridgeEnabled', launched[0][0])
        evidence = json.loads((self.output / 'capture.json').read_text())
        self.assertEqual([(r['locale'], r['name']) for r in evidence['records']][-1], ('ru', 'settings'))
        self.assertTrue((self.output / 'ro/stamp.png').is_file())
        self.assertEqual(stamp_env.get('DEVELOPER_DIR'), os.environ.get('DEVELOPER_DIR'))
        self.assertTrue(all(c.terminated and c.stdout.closed for c in consoles))
        self.assertTrue(any('status_bar' in cmd and '09:41' in cmd for cmd in self.commands))

    def test_each_published_screen_has_a_native_scenario(self):
        module = load('scripts/documentation/capture-apple-mobile-guides.py')
        base = Path(__file__).resolve().parents[2] / 'website/static/img/guide'
        for form in ['iphone', 'ipad']:
            cases = module.scenarios(form)
            for lang in module.LANGUAGES:
                published = {p.stem for p in (base / form / lang).glob('*.png')}
                self.assertTrue(published)
                self.assertFalse(published - cases.keys())
            self.assertEqual(cases['saved-cards']['options']['MSIGN_CAPTURE_SHEET'], 'pins')
            self.assertEqual(cases['identity']['options']['MSIGN_CAPTURE_SHEET'], 'identity')
            self.assertEqual(cases['help']['options']['MSIGN_CAPTURE_SHEET'], 'help')
            self.assertEqual(cases['technical']['options']['MSIGN_CAPTURE_EXPAND'], 'technical')

    def test_tablet_captures_are_reader_only_and_resumable(self):
        arguments = ['--form', 'ipad', '--only', 'identity,saved-cards', '--language', 'ro']
        with patch.dict(os.environ, {'SIMCTL_CHILD_MSIGN_DEMO_FILES': '/not-a-fixture',
                                     'SIMCTL_CHILD_MSIGN_DEMO_PAIRING': 'scan'}):
            result, launches, _ = self.capture(*arguments, '--install')
        self.assertEqual(result.code, 0, result.stderr)
        self.assertEqual(len(launches), 2)
        self.assertTrue(any('install' in cmd for cmd in self.commands))
        for command, env in launches:
            self.assertEqual(env['SIMCTL_CHILD_MSIGN_QA_NO_HARDWARE'], '1')
            self.assertEqual(env['SIMCTL_CHILD_MSIGN_SCREENSHOT_CAPTURE'], '1')
            self.assertEqual(env['SIMCTL_CHILD_MSIGN_CAPTURE_METHOD'], 'reader')
            self.assertEqual(env['SIMCTL_CHILD_MSIGN_STORE_READER_ONLY'], '1')
            self.assertEqual(env['SIMCTL_CHILD_MSIGN_DEMO_FILES'], ':')
            self.assertNotIn('SIMCTL_CHILD_MSIGN_DEMO_PAIRING', env)
            self.assertIn('ro', command)
        self.assertFalse(self.capture(*arguments, '--resume')[1])
        (self.output / 'ro/identity.png').unlink()
        self.assertEqual(len(self.capture(*arguments, '--resume')[1]), 1)
        self.assertIn('configuration changed', self.capture('--only', 'identity')[0].code)

    def test_landing_captures_every_stage_in_two_appearances(self):
        result, launches, _ = self.capture('--landing', '--only', 'nfc-sign', '--language', 'en')
        self.assertEqual(result.code, 0, result.stderr)
        self.assertEqual(len(launches), 11)
        self.assertEqual(launches[0][1]['SIMCTL_CHILD_MSIGN_CAPTURE_METHOD'], 'nfc')
        self.assertNotIn('SIMCTL_CHILD_MSIGN_STORE_READER_ONLY', launches[0][1])
        for appearance in ['dark', 'light']:
            for stage in ['ready', 'card', 'disconnected', 'nfc', 'reader']:
                self.assertTrue((self.output / 'landing' / f'{stage}-{appearance}.png').is_file())
        self.assertNotEqual(self.capture('--landing', '--form', 'ipad')[0].code, 0)

    def test_native_preparation_preserves_full_images_and_stages_hashes(self):
        (self.tmp / 'docs/user-guide').mkdir(parents=True)
        phone = self.output
        self.assertEqual(self.capture('--landing')[0].code, 0)
        tablet = self.output = self.tmp / 'tablet'
        self.assertEqual(self.capture('--form', 'ipad')[0].code, 0)
        metadata = self.tmp / 'metadata'

        def prepare():
            return run('scripts/documentation/prepare-apple-mobile-guide-images.py', tablet,
                       phone / 'capture.json', tablet / 'capture.json', '--metadata-output', metadata,
                       '--source-commit', 'abc', '--capture-host', 'fixture', '--runtime', 'simulator',
                       '--configuration', 'Debug', root=self.tmp)

        tablet_manifest = tablet / 'capture.json'
        original = json.loads(tablet_manifest.read_text())
        tablet_manifest.write_text(json.dumps(dict(original, records=original['records'][1:])))
        with self.assertRaisesRegex(ValueError, 'Incomplete'):
            prepare()
        self.assertFalse((self.tmp / 'website').exists())
        tablet_manifest.write_text(json.dumps(original))
        result = prepare()
        self.assertEqual(result.code, 0, result.stderr)
        evidence = json.loads((self.tmp / 'docs/user-guide/apple-mobile-evidence.json').read_text())
        self.assertEqual(evidence['sourceCommit'], 'abc')
        self.assertTrue(all(row['cropPixels'] is None and row['sha256'] == row['assetSha256']
                            for row in evidence['records']))
        self.assertEqual((self.tmp / 'website/static/img/guide/ipad/en/pin.png').read_bytes(),
                         (tablet / 'en/pin.png').read_bytes())
        self.assertEqual(len(json.loads((metadata / 'landing.json').read_text())), 10)
        self.assertEqual(len(json.loads((metadata / 'clocks.json').read_text())), len(evidence['records']) + 10)

    def test_invalid_inputs_and_unready_launches_stop(self):
        self.assertEqual(self.capture('--only', 'stamp,unknown')[0].code, 'Unknown capture names: unknown')
        with self.assertRaisesRegex(RuntimeError, 'not ready stamp'):
            self.capture('--only', 'stamp', ready=False)
        (self.app / 'eSemnBun.debug.dylib').write_bytes(b'release')
        self.assertIn('isolated Debug build', self.capture()[0].code)


class LinuxCaptureTests(TempCase):
    def test_binary_path_must_be_explicit(self):
        result = run('scripts/documentation/capture-linux-guide.py', env={'GUIDE_LINUX_BINARY': 'relative/esemnbun-gnome'})
        self.assertIn('GUIDE_LINUX_BINARY', str(result.code))

    def test_capture_uses_private_directories_and_records_crops(self):
        records = self.tmp / 'docs/user-guide/linux-capture-records.json'
        records.parent.mkdir(parents=True)
        records.write_text(json.dumps([{'path': 'website/static/img/guide/linux/en/connect.png', 'stale': True}]))
        for lang in ('en', 'ro', 'ru'):
            folder = self.tmp / f'website/static/img/guide/linux/{lang}'
            folder.mkdir(parents=True)
        commands = []

        def ssh(command, text=True):
            commands.append(command)
            remote = command[-1]
            if remote.startswith('mktemp -d'):
                return '/home/user/esemnbun-guide.ABC\n' if '-J' in command else '/Users/user/esemnbun-guide.XYZ\n'
            if remote.startswith('cat '):
                name = re.search(r'/(\w\w)-([\w-]+)\.json', remote)
                scenario = next((row[1] for row in self.scenarios if row[0] == name.group(2)), None)
                return json.dumps({'run': self.namespace['RUN'], 'language': name.group(1), 'scenario': scenario or 'baseline'})
            return ''

        def scp(command, check):
            Image.new('RGB', (1600, 1000), 'navy').save(command[-1])
            return completed(command)
        with patch('subprocess.check_output', ssh), patch('subprocess.run', scp), patch('time.sleep'), \
                patch('uuid.uuid4', return_value=SimpleNamespace(hex='feedface')):
            self.namespace = {'RUN': 'guide-linux-20261108-feedface'}
            source = Path(__file__).resolve().parents[2] / 'scripts/documentation/capture-linux-guide.py'
            self.scenarios = [row for row in self.read_scenarios(source)]
            result = run('scripts/documentation/capture-linux-guide.py', root=self.tmp,
                         env={'GUIDE_LINUX_BINARY': '/home/user/src/linux/.build/debug/esemnbun-gnome'})
        self.assertEqual(result.code, 0, result.stderr)
        evidence = json.loads(records.read_text())
        self.assertEqual(len(evidence), 3 * len(self.scenarios))
        self.assertFalse(any(entry.get('stale') for entry in evidence))
        menu = next(entry for entry in evidence if entry['path'].endswith('ru/menu.png'))
        self.assertEqual(menu['dimensions'], [1396 - 1185, 333 - 178])
        connect = next(entry for entry in evidence if entry['path'].endswith('en/connect.png'))
        self.assertEqual(connect['dimensions'], [1100, 780])
        remote = [command[-1] for command in commands]
        self.assertIn('mkdir -p /home/user/esemnbun-guide.ABC/config', '\n'.join(remote))
        self.assertTrue(any("MSIGN_DEMO_SCENARIO=verify-valid" in command for command in remote))
        self.assertTrue(any('scroll.py 5901 5 10' in command for command in remote))
        self.assertFalse(any('/tmp/' in command for command in remote))

    @staticmethod
    def read_scenarios(source):
        namespace = {}
        text = source.read_text()
        block = text[text.index('SCENARIOS=['):text.index('def main():')]
        exec(block.replace('SCENARIOS +=', 'SCENARIOS +='), namespace)
        return namespace['SCENARIOS']


class AppleGuideImageTests(TempCase):
    def test_ipad_captures_are_cropped_and_hashed(self):
        guide = load('scripts/documentation/generate-apple-mobile-guides.py')
        name = next(iter(guide.IPAD_CROPS))
        raw = self.tmp / 'raw'
        ipad_raw = png(raw / 'en' / f'{name}.png', (200, 100))
        phone = png(self.tmp / f'website/static/img/guide/iphone/en/{name}.png', (50, 100))
        png(self.tmp / 'website/static/img/guide/ipad/en/placeholder.png')
        (self.tmp / 'docs/user-guide').mkdir(parents=True)
        hashed = lambda path: __import__('hashlib').sha256(path.read_bytes()).hexdigest()
        manifests = {}
        for form, path in (('iphone', phone), ('ipad', ipad_raw)):
            manifests[form] = self.tmp / f'{form}.json'
            manifests[form].write_text(json.dumps({'device': form, 'binarySha256': 'b',
                                                   'records': [{'locale': 'en', 'name': name, 'sha256': hashed(path)}]}))
        result = run('scripts/documentation/prepare-apple-mobile-guide-images.py', raw, manifests['iphone'], manifests['ipad'],
                     root=self.tmp)
        self.assertEqual(result.code, 0, result.stderr)
        evidence = json.loads((self.tmp / 'docs/user-guide/apple-mobile-evidence.json').read_text())
        left, top, right, bottom = guide.IPAD_CROPS[name]
        ipad = next(item for item in evidence['records'] if item['platform'] == 'ipad')
        self.assertEqual(ipad['cropPixels'], [round(left * 200), round(top * 100), round(right * 200), round(bottom * 100)])
        self.assertEqual(image_size(self.tmp / f'website/static/img/guide/ipad/en/{name}.png'),
                         (ipad['cropPixels'][2] - ipad['cropPixels'][0], ipad['cropPixels'][3] - ipad['cropPixels'][1]))
        self.assertIn('Validated 2 native images', result.stdout)
        manifests['ipad'].write_text(json.dumps({'device': 'ipad', 'binarySha256': 'b',
                                                 'records': [{'locale': 'en', 'name': name, 'sha256': 'wrong'}]}))
        with self.assertRaisesRegex(ValueError, "Unexpected capture"):
            run('scripts/documentation/prepare-apple-mobile-guide-images.py', raw, manifests['iphone'], manifests['ipad'],
                root=self.tmp)

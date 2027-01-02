"""Website data generators: release downloads, update channels, diagrams and clock normalisation."""
import hashlib
import io
import json
from pathlib import Path
import subprocess
from unittest.mock import patch
from xml.etree import ElementTree

from PIL import Image, ImageDraw

from support import REPO, TempCase, completed, load, run

GITHUB = 'https://github.com/xfreebird/smartcard/releases/download/'
TAGS = 'https://github.com/xfreebird/smartcard/releases/tag/'


def asset(tag, name, size=10, identifier=1, digest=None):
    return {'name': name, 'size': size, 'id': identifier, 'state': 'uploaded', 'browser_download_url': f'{GITHUB}{tag}/{name}',
            'digest': digest or 'sha256:' + hashlib.sha256(b'x' * size).hexdigest()}


def kept(tag, name, size=10):
    """A checked-in entry, as the generator writes one."""
    return {'name': name, 'url': f'{GITHUB}{tag}/{name}', 'size': size, 'sha256': hashlib.sha256(b'x' * size).hexdigest()}


def published(tag, names, **extra):
    return {'tag_name': tag, 'html_url': TAGS + tag, 'draft': False, 'prerelease': False,
            'assets': [asset(tag, name, identifier=i) for i, name in enumerate(names)], **extra}


class DownloadsTests(TempCase):
    NAMES = ['eSemnBun-1.5.0.dmg', 'eSemnBun-1.5.0-x64.msi', 'esemnbun-cli-1.5.0-windows-x64.zip', 'eSemnBun-1.5.0.apk',
             'md.moldsign.MoldSign-1.5.0-x86_64.flatpak', 'esemnbun_1.5.0_amd64.deb', 'esemnbun-1.5.0-1.aarch64.rpm',
             'esemnbun-1.5.0-macos-universal.tar.gz', 'esemnbun-1.5.0-linux-x86_64.tar.gz', 'esemnbun-cli_1.5.0_amd64.deb',
             'esemnbun-cli-1.5.0-1.x86_64.rpm', 'SHA256SUMS.txt', 'eSemnBun-self-signed.cer', 'notes.txt',
             'esemnbun-cli.1.5.0.nupkg', 'esemnbun-package-definitions.zip', 'esemnbun-package-repositories.tar.gz']

    def generate(self, release, *flags, previous=None, earlier=()):
        """Run the generator. `earlier` are the releases GitHub answers with; a file body is never served."""
        source = self.tmp / 'release.json'
        source.write_text(json.dumps(release))
        out = self.tmp / 'out/release.json'
        if previous is not None:
            out.parent.mkdir(parents=True, exist_ok=True)
            out.write_text(json.dumps(previous))
        self.asked = []
        by_tag = earlier if isinstance(earlier, dict) else {item['tag_name']: item for item in earlier}
        answers = {'repos/xfreebird/smartcard/releases/tags/' + tag: item for tag, item in by_tag.items()}

        def gh(command):
            self.asked.append(command[2])
            self.assertEqual(command[:2], ['gh', 'api'])
            if command[2] not in answers:
                raise subprocess.CalledProcessError(1, command)
            return json.dumps(answers[command[2]]).encode()
        with patch('subprocess.check_output', gh), patch('subprocess.run', side_effect=AssertionError('no file may be fetched')):
            return run('website/scripts/generate-downloads.py', source, '--out', out, *flags), out

    def refused(self, release, previous=None, earlier=()):
        result, out = self.generate(release, previous=previous or {'assets': []}, earlier=earlier)
        self.assertEqual(result.code, 2)
        self.assertEqual(json.loads(out.read_text()), previous or {'assets': []}, 'refused data must not be written')
        return result.stderr

    def test_every_offered_file_is_its_release_asset_on_github(self):
        previous = {'version': '1.4.0', 'platforms': ['kept'], 'assets': [
            kept('v1.4.0', 'eSemnBun-1.4.0-arm64.msi', 7), kept('v1.3.0', 'eSemnBun-1.3.0-arm64.msi'),
            kept('v1.4.0', 'eSemnBun-1.4.0.dmg'), {'name': 'readme.txt', 'url': 'https://esemnbun.md/readme.txt', 'size': 1}]}
        older = published('v1.4.0', ['eSemnBun-1.4.0.dmg'])
        older['assets'].append(asset('v1.4.0', 'eSemnBun-1.4.0-arm64.msi', 7))
        result, out = self.generate(published('v1.5.0', self.NAMES), previous=previous, earlier=[older])
        self.assertEqual(result.code, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), 'Linked 14 release files on GitHub from v1.4.0, v1.5.0; nothing was copied')
        data = json.loads(out.read_text())
        self.assertEqual((data['version'], data['url'], data['platforms']), ('1.5.0', TAGS + 'v1.5.0', ['kept']))
        assets = {item['name']: item for item in data['assets']}
        for name in ('notes.txt', 'esemnbun-cli.1.5.0.nupkg', 'esemnbun-package-definitions.zip', 'esemnbun-package-repositories.tar.gz'):
            self.assertNotIn(name, assets)
        # The package feeds on the website are no longer the address of any file, the CLI packages included.
        self.assertNotIn('esemnbun.md', out.read_text())
        for name, item in assets.items():
            tag = 'v1.4.0' if '1.4.0' in name else 'v1.5.0'
            self.assertEqual(item['url'], f'{GITHUB}{tag}/{name}')
            self.assertEqual((item['size'], item['sha256']), (7 if 'arm64' in name else 10, hashlib.sha256(b'x' * item['size']).hexdigest()))
        self.assertEqual((assets['eSemnBun-1.5.0.dmg']['platform'], assets['eSemnBun-1.5.0.dmg']['architecture']),
                         ('macos', 'Apple silicon / Intel'))
        self.assertEqual(assets['esemnbun-1.5.0-1.aarch64.rpm']['architecture'], 'ARM64')
        self.assertEqual(assets['esemnbun-1.5.0-linux-x86_64.tar.gz']['platform'], 'linux-cli')
        self.assertEqual(assets['esemnbun-1.5.0-linux-x86_64.tar.gz']['format'], 'TAR.GZ')
        self.assertEqual(assets['esemnbun-cli_1.5.0_amd64.deb']['platform'], 'linux-cli')
        self.assertEqual(assets['md.moldsign.MoldSign-1.5.0-x86_64.flatpak']['platform'], 'linux')
        self.assertEqual(sorted(assets['SHA256SUMS.txt']), ['name', 'sha256', 'size', 'url'])
        # Only the newest missing ARM64 MSI is carried forward; the replaced macOS package is dropped.
        self.assertEqual((assets['eSemnBun-1.4.0-arm64.msi']['version'], assets['eSemnBun-1.4.0-arm64.msi']['platform']), ('1.4.0', 'windows'))
        self.assertNotIn('eSemnBun-1.3.0-arm64.msi', assets)
        self.assertNotIn('eSemnBun-1.4.0.dmg', assets)
        # One question about the earlier release, and nothing but release descriptions was read.
        self.assertEqual(self.asked, ['repos/xfreebird/smartcard/releases/tags/v1.4.0'])

    def test_checked_in_data_is_confirmed_by_the_releases_it_names(self):
        target = REPO / 'website/src/data/release.json'
        checked_in = json.loads(target.read_text())
        self.assertEqual(checked_in['url'], TAGS + 'v' + checked_in['version'])
        tags = {}
        for item in checked_in['assets']:
            tag = item['url'][len(GITHUB):].split('/')[0]
            self.assertEqual(item['url'], f'{GITHUB}{tag}/{item["name"]}')
            self.assertRegex(item['sha256'], r'^[0-9a-f]{64}$')
            self.assertEqual(item.get('version', tag[1:]), tag[1:])
            tags.setdefault(tag, []).append({'name': item['name'], 'size': item['size'], 'state': 'uploaded',
                                             'browser_download_url': item['url'], 'digest': 'sha256:' + item['sha256']})
        self.assertIn('v' + checked_in['version'], tags)
        earlier = [{'tag_name': tag, 'html_url': TAGS + tag, 'draft': False, 'prerelease': False, 'assets': assets}
                   for tag, assets in tags.items()]
        # The newest release as GitHub lists it reproduces the checked-in file: its own files, and the kept ones.
        newest = next(item for item in earlier if item['tag_name'] == 'v' + checked_in['version'])
        result, out = self.generate(newest, previous=checked_in, earlier=earlier)
        self.assertEqual(result.code, 0, result.stderr)
        self.assertEqual(out.read_text(), target.read_text())
        self.assertEqual(self.asked, ['repos/xfreebird/smartcard/releases/tags/' + tag for tag in tags if tag != newest['tag_name']])

    def test_compatibility_packages_have_their_own_family_and_architectures(self):
        names = ['eSemnBun-1.5.0-x64.msi', 'esemnbun-cli-1.5.0-windows-x64.zip',
                 'eSemnBun-Windows7-1.5.0-x86.msi', 'eSemnBun-Windows7-1.5.0-x64.msi',
                 'eSemnBun-Windows7-1.5.0.zip', 'eSemnBun-Windows7-1.5.0-arm64.msi']
        result, out = self.generate(published('v1.5.0', names), previous={'assets': []})
        self.assertEqual(result.code, 0, result.stderr)
        assets = {item['name']: item for item in json.loads(out.read_text())['assets']}
        self.assertEqual(assets[names[0]]['platform'], 'windows')
        self.assertEqual(assets[names[1]]['platform'], 'windows')
        for name, architecture in zip(names[2:5], ['x86', 'x64', 'x86 / x64']):
            self.assertEqual((assets[name]['platform'], assets[name]['architecture']), ('windows-legacy', architecture))
        self.assertNotIn(names[5], assets, 'an unsupported compatibility name must not become a modern installer')
        explicit = 'eSemnBun-Windows7-8-8.1-1.6.0-x86.msi'
        result, out = self.generate(published('v1.6.0', [explicit]), previous={'assets': []})
        self.assertEqual(result.code, 0, result.stderr)
        self.assertEqual(json.loads(out.read_text())['assets'][0]['platform'], 'windows-legacy')

    def test_compatibility_assets_must_match_their_own_release_tag(self):
        for name in ('eSemnBun-Windows7-0.2.24-x64.msi', 'eSemnBun-Windows7-0.2.24.zip',
                     'eSemnBun-Windows7-8-8.1-0.2.24-x86.msi'):
            with self.subTest(name=name):
                self.assertIn('Unexpected release asset host or tag', self.refused(published('v0.2.25', [name])))

    def test_each_windows_edition_is_carried_forward_independently(self):
        modern = ['eSemnBun-1.4.0-x64.msi', 'esemnbun-cli-1.4.0-windows-x64.zip']
        legacy = ['eSemnBun-Windows7-1.4.0-x86.msi', 'eSemnBun-Windows7-1.4.0-x64.msi', 'eSemnBun-Windows7-1.4.0.zip']
        previous = {'assets': [kept('v1.4.0', name) for name in modern + legacy]}
        earlier = [published('v1.4.0', modern + legacy)]
        for current, carried in (([name.replace('1.4.0', '1.5.0') for name in legacy], modern),
                                 ([name.replace('1.4.0', '1.5.0') for name in modern], legacy)):
            result, out = self.generate(published('v1.5.0', current), previous=previous, earlier=earlier)
            self.assertEqual(result.code, 0, result.stderr)
            self.assertEqual({item['name'] for item in json.loads(out.read_text())['assets']}, set(current + carried))

    def test_default_output_seeds_from_the_published_snapshot(self):
        source = self.tmp / 'release.json'
        names = [item['name'].replace(item['version'], '9.0.0') if 'version' in item else item['name'] for item in
                 json.loads((REPO / 'website/src/data/release.json').read_text())['assets']]
        source.write_text(json.dumps(published('v9.0.0', names)))
        written = {}
        with patch.object(Path, 'write_text', lambda path, text, *a, **k: written.__setitem__(path, text)), \
                patch.object(Path, 'mkdir'), patch('subprocess.check_output', side_effect=AssertionError('nothing is kept')):
            result = run('website/scripts/generate-downloads.py', source)
        self.assertEqual(result.code, 0, result.stderr)
        target = REPO / 'website/src/data/release.json'
        generated = json.loads(written[target])
        self.assertEqual(generated['platforms'], json.loads(target.read_text())['platforms'])
        self.assertEqual((generated['version'], len(generated['assets'])), ('9.0.0', len(names)))

    def test_unstable_or_foreign_releases_are_rejected(self):
        for change in ({'prerelease': True}, {'draft': True}, {'draft': None}, {'tag_name': 'v1.5'}, {'tag_name': '1.5.0'},
                       {'tag_name': 'v1.5.0-rc1'}, {'tag_name': 'v1.5.0.1.2'}, {'tag_name': 'v1.5.0.x'},
                       {'html_url': 'https://github.com/other/smartcard/releases/tag/v1.5.0'}, {'html_url': TAGS + 'v1.4.0'}):
            release = published('v1.5.0', ['eSemnBun-1.5.0.apk'], **change)
            self.assertIn('Expected a published stable x.y.z or x.y.z.r release', self.refused(release), change)
        unlisted = published('v1.5.0', ['eSemnBun-1.5.0.apk'])
        del unlisted['prerelease']
        self.assertIn('Expected a published stable x.y.z or x.y.z.r release', self.refused(unlisted))

    def test_a_package_revision_replaces_the_linux_packages_and_keeps_every_other_file(self):
        """v1.5.0.1 holds Linux packages alone: x86-64 and ARM64. The apps stay the files of v1.5.0."""
        earlier_names = ['eSemnBun-1.5.0.dmg', 'eSemnBun-1.5.0-x64.msi', 'eSemnBun-1.5.0.apk', 'eSemnBun-1.5.0.flatpak',
                         'esemnbun_1.5.0-1_amd64.deb', 'esemnbun-1.5.0-1.x86_64.rpm', 'esemnbun-cli_1.5.0-1_amd64.deb',
                         'esemnbun-cli-1.5.0-1.x86_64.rpm', 'esemnbun-1.5.0-linux-x86_64.tar.gz', 'esemnbun-1.5.0-macos-universal.tar.gz']
        previous = {'version': '1.5.0', 'platforms': ['kept'], 'assets': [kept('v1.5.0', name) for name in earlier_names]}
        linux = [name for architecture, debian in (('x86_64', 'amd64'), ('aarch64', 'arm64')) for name in (
            f'esemnbun_1.5.0.1-1_{debian}.deb', f'esemnbun-1.5.0.1-1.{architecture}.rpm', f'esemnbun-cli_1.5.0.1-1_{debian}.deb',
            f'esemnbun-cli-1.5.0.1-1.{architecture}.rpm', f'esemnbun-1.5.0.1-linux-{architecture}.tar.gz')]
        revision = published('v1.5.0.1', linux + ['SHA256SUMS.txt', 'esemnbun-package-repositories.tar.gz'])
        result, out = self.generate(revision, previous=previous, earlier=[published('v1.5.0', earlier_names)])
        self.assertEqual(result.code, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), 'Linked 16 release files on GitHub from v1.5.0, v1.5.0.1; nothing was copied')
        data = json.loads(out.read_text())
        self.assertEqual((data['version'], data['url']), ('1.5.0.1', TAGS + 'v1.5.0.1'))
        assets = {item['name']: item for item in data['assets']}
        for name in linux:
            self.assertEqual((assets[name]['url'], assets[name]['version']), (f'{GITHUB}v1.5.0.1/{name}', '1.5.0.1'), name)
            self.assertEqual(assets[name]['architecture'], 'ARM64' if 'aarch64' in name or 'arm64' in name else 'x64', name)
        # The packages of 1.5.0 are gone from the page; the apps of the other platforms and the Flatpak stay.
        kept_names = ['eSemnBun-1.5.0.dmg', 'eSemnBun-1.5.0-x64.msi', 'eSemnBun-1.5.0.apk', 'eSemnBun-1.5.0.flatpak',
                      'esemnbun-1.5.0-macos-universal.tar.gz']
        self.assertEqual(sorted(assets), sorted(linux + kept_names + ['SHA256SUMS.txt']))
        for name in kept_names:
            self.assertEqual((assets[name]['url'], assets[name]['version']), (f'{GITHUB}v1.5.0/{name}', '1.5.0'), name)
        # A file of x.y.z inside the release x.y.z.r is a mistake of the release, and is refused.
        stray = published('v1.5.0.1', linux + ['eSemnBun-1.5.0.dmg'])
        self.assertIn('Unexpected release asset host or tag', self.refused(stray, previous=previous))

        name = 'eSemnBun-1.5.0.apk'
        for url in ('https://example.invalid/' + name, f'https://github.com/other/smartcard/releases/download/v1.5.0/{name}',
                    f'{GITHUB}v1.4.0/{name}', f'http://github.com/xfreebird/smartcard/releases/download/v1.5.0/{name}',
                    f'{GITHUB}v1.5.0/{name}?token=1', f'{GITHUB}v1.5.0/other.apk', f'https://esemnbun.md/release-downloads/v1.5.0/{name}'):
            foreign = published('v1.5.0', [name])
            foreign['assets'][0]['browser_download_url'] = url
            self.assertIn('Unexpected release asset host or tag', self.refused(foreign), url)
        # A file whose name carries another version than its release is not offered under that release.
        self.assertIn('Unexpected release asset host or tag', self.refused(published('v1.5.0', ['eSemnBun-1.4.0.apk'])))
        for unsafe in ('../eSemnBun-1.5.0.apk', 'folder/eSemnBun-1.5.0.apk', '.hidden.apk', 'eSemnBun 1.5.0.apk', 'x' * 201 + '.apk'):
            self.assertIn('Invalid download path for', self.refused(published('v1.5.0', [unsafe])), unsafe)
        self.assertIn('A release asset is listed twice', self.refused(published('v1.5.0', [name, name])))

    def test_incomplete_asset_descriptions_are_rejected(self):
        name = 'eSemnBun-1.5.0.apk'
        for field, value, message in (('size', 0, 'Incomplete release asset'), ('size', True, 'Incomplete release asset'),
                                      ('size', '10', 'Incomplete release asset'), ('size', 2 * 1024 ** 3 + 1, 'Incomplete release asset'),
                                      ('state', 'starter', 'Incomplete release asset'), ('digest', None, 'No SHA-256 digest'),
                                      ('digest', 'sha256:' + 'A' * 64, 'No SHA-256 digest'), ('digest', 'sha1:' + '0' * 40, 'No SHA-256 digest'),
                                      ('digest', 'sha256:' + '0' * 63, 'No SHA-256 digest')):
            release = published('v1.5.0', [name])
            release['assets'][0][field] = value
            self.assertIn(f'{message} for v1.5.0/{name}' if 'digest' in message else f'{message} v1.5.0/{name}',
                          self.refused(release), (field, value))

    def test_a_kept_file_must_still_be_what_its_release_publishes(self):
        current = published('v1.5.0', ['eSemnBun-1.5.0.apk'])
        name = 'eSemnBun-1.4.0.msi'
        older = published('v1.4.0', [name])
        previous = {'assets': [kept('v1.4.0', name), kept('v1.3.0', 'eSemnBun-1.3.0.apk')]}
        result, out = self.generate(current, previous=previous, earlier=[older])
        self.assertEqual(result.code, 0, result.stderr)
        assets = {item['name']: item for item in json.loads(out.read_text())['assets']}
        self.assertEqual(sorted(assets), ['eSemnBun-1.4.0.msi', 'eSemnBun-1.5.0.apk'])
        self.assertEqual(assets[name], {**kept('v1.4.0', name), 'platform': 'windows', 'version': '1.4.0', 'format': 'MSI', 'architecture': None})
        # The replaced Android file was never asked about.
        self.assertEqual(self.asked, ['repos/xfreebird/smartcard/releases/tags/v1.4.0'])

        def refused(entry, earlier=(older,)):
            return self.refused(current, {'assets': [entry]}, earlier)
        self.assertIn(f'No matching stable release asset for v1.4.0/{name}', refused(kept('v1.4.0', name), [dict(older, assets=[])]))
        self.assertIn('Could not read the published release v1.4.0', refused(kept('v1.4.0', name), []))
        for change in ({'draft': True}, {'prerelease': True}, {'tag_name': 'v1.4.1'}, {'html_url': TAGS + 'v1.5.0'}):
            self.assertIn('No stable release v1.4.0', refused(kept('v1.4.0', name), {'v1.4.0': dict(older, **change)}), change)
        moved = published('v1.4.0', [name])
        moved['assets'][0]['browser_download_url'] = f'https://example.invalid/v1.4.0/{name}'
        self.assertIn('Unexpected release asset host or tag', refused(kept('v1.4.0', name), [moved]))
        for field, value in (('size', 11), ('sha256', '0' * 64), ('sha256', None)):
            self.assertIn(f'Checked-in size or SHA-256 differs from the published asset v1.4.0/{name}',
                          refused({**kept('v1.4.0', name), field: value}), (field, value))
        for url in (f'https://esemnbun.md/release-downloads/v1.4.0/{name}', f'https://esemnbun.md/packages/downloads/v1.4.0/{name}',
                    f'https://github.com/other/smartcard/releases/download/v1.4.0/{name}', f'{GITHUB}v1.4/{name}',
                    f'{GITHUB}latest/{name}', f'{GITHUB}v1.4.0/{name}/', f'{GITHUB}v1.4.0/other.msi', None):
            self.assertIn(f'Invalid download path for {name}', refused({**kept('v1.4.0', name), 'url': url}), url)
        self.assertEqual(self.asked, [], 'a refused address is never looked up')
        self.assertIn('Invalid download path for ../x.msi', refused({**kept('v1.4.0', name), 'name': '../x.msi'}))

    def test_installers_can_no_longer_be_staged_for_the_website(self):
        with patch('sys.stderr', io.StringIO()):
            result, out = self.generate(published('v1.5.0', ['eSemnBun-1.5.0.apk']), '--public-dir', self.tmp / 'public',
                                        previous={'assets': []})
        self.assertEqual(result.code, 2)
        self.assertFalse((self.tmp / 'public').exists())
        self.assertNotIn('copyfileobj', (REPO / 'website/scripts/generate-downloads.py').read_text())


class UpdateManifestTests(TempCase):
    def test_legacy_only_releases_keep_the_modern_windows_feed_unchanged(self):
        data = self.tmp / 'release.json'
        out = self.tmp / 'updates'
        out.mkdir()
        original = json.dumps({'version': '1.4.0', 'downloadURL': 'https://esemnbun.md/downloads/'}) + '\n'
        (out / 'windows.json').write_text(original)
        legacy = [{'name': 'eSemnBun-Windows7-1.6.0-x86.msi'},
                  {'name': 'eSemnBun-Windows7-8-8.1-1.6.0-x64.msi', 'platform': 'windows-legacy'},
                  {'name': 'other-1.9.0.msi', 'platform': 'windows-legacy'}]
        data.write_text(json.dumps({'assets': legacy}))
        result = run('website/scripts/generate-update-manifests.py', '--version', '1.6.0', '--release-data', data, '--out', out)
        self.assertEqual(result.code, 0, result.stderr)
        self.assertEqual((out / 'windows.json').read_text(), original)
        data.write_text(json.dumps({'assets': legacy + [{'name': 'eSemnBun-1.5.0-x64.msi', 'platform': 'windows'}]}))
        result = run('website/scripts/generate-update-manifests.py', '--version', '1.6.0', '--release-data', data, '--out', out)
        self.assertEqual(result.code, 0, result.stderr)
        self.assertEqual(json.loads((out / 'windows.json').read_text())['version'], '1.5.0')

    def test_published_channels_match_release_data(self):
        version = json.loads((REPO / 'website/src/data/release.json').read_text())['version']
        result = run('website/scripts/generate-update-manifests.py', '--version', 'v' + version,
                     '--release-data', REPO / 'website/src/data/release.json', '--out', self.tmp)
        self.assertEqual(result.code, 0)
        for platform in ('macos', 'windows', 'linux'):
            self.assertEqual((self.tmp / f'{platform}.json').read_text(),
                             (REPO / f'website/static/updates/{platform}.json').read_text())

    def test_each_platform_uses_its_newest_installer(self):
        data = self.tmp / 'release.json'
        data.write_text(json.dumps({'assets': [{'name': 'eSemnBun-1.10.0.msi'}, {'name': 'eSemnBun-1.9.3.msi'},
                                               {'name': 'esemnbun-cli_1.3.0-1_amd64.deb'},
                                               {'name': 'esemnbun-cli-1.3.0-1.x86_64.rpm'},
                                               {'name': 'esemnbun_1.2.0_amd64.deb'}, {'name': 'notes-1.11.0.txt'}]}))
        run('website/scripts/generate-update-manifests.py', '--version', '2.0.0', '--release-data', data, '--out', self.tmp / 'u')
        self.assertEqual(json.loads((self.tmp / 'u/windows.json').read_text())['version'], '1.10.0')
        self.assertEqual(json.loads((self.tmp / 'u/linux.json').read_text())['version'], '1.2.0')
        self.assertFalse((self.tmp / 'u/macos.json').exists())
        run('website/scripts/generate-update-manifests.py', '--version', '2.0.1', '--out', self.tmp / 'plain')
        self.assertEqual(json.loads((self.tmp / 'plain/macos.json').read_text()),
                         {'version': '2.0.1', 'downloadURL': 'https://esemnbun.md/downloads/'})
        with patch('sys.stderr', io.StringIO()):
            self.assertEqual(run('website/scripts/generate-update-manifests.py', '--version', '2.0-beta').code, 2)
            self.assertEqual(run('website/scripts/generate-update-manifests.py', '--version', '2.0.1.1.1').code, 2)

    def test_a_package_revision_leaves_the_app_version_of_every_channel(self):
        """Apps up to 0.2.28 read three parts: a fourth in the channel would fail their update check."""
        data = self.tmp / 'release.json'
        data.write_text(json.dumps({'assets': [
            {'name': 'esemnbun_2.0.1.1-1_amd64.deb'}, {'name': 'esemnbun_2.0.1.1-1_arm64.deb'}, {'name': 'esemnbun-2.0.1.1-1.aarch64.rpm'},
            {'name': 'esemnbun-cli-2.0.1.1-1.x86_64.rpm'}, {'name': 'eSemnBun-2.0.1.flatpak'}, {'name': 'eSemnBun-2.0.1.dmg'},
            {'name': 'eSemnBun-2.0.1-x64.msi', 'platform': 'windows'}]}))
        result = run('website/scripts/generate-update-manifests.py', '--version', 'v2.0.1.1', '--release-data', data, '--out', self.tmp / 'u')
        self.assertEqual(result.code, 0, result.stderr)
        for platform in ('macos', 'windows', 'linux'):
            self.assertEqual(json.loads((self.tmp / f'u/{platform}.json').read_text()),
                             {'version': '2.0.1', 'downloadURL': 'https://esemnbun.md/downloads/'}, platform)
        run('website/scripts/generate-update-manifests.py', '--version', '2.0.1.1', '--out', self.tmp / 'plain')
        self.assertEqual(json.loads((self.tmp / 'plain/linux.json').read_text())['version'], '2.0.1')


class DeveloperDiagramTests(TempCase):
    def test_diagrams_are_reproducible(self):
        written = {}
        with patch.object(Path, 'mkdir'), \
                patch.object(Path, 'write_text', lambda path, text, encoding=None: written.__setitem__(path.name, text)):
            run('website/scripts/generate-developer-diagrams.py')
        protocols = json.loads((REPO / 'website/src/data/protocols.json').read_text(encoding='utf-8'))
        self.assertLessEqual({f'seq-{name}.svg' for name in protocols}, set(written))
        folder = REPO / 'website/static/img/developers'
        drawn_by_hand = {'nfc-android-sequence.svg', 'nfc-ios-sequence.svg'}
        self.assertEqual(set(written) | drawn_by_hand, {path.name for path in folder.glob('*.svg')})
        for name, text in written.items():
            with self.subTest(name):
                self.assertEqual(text, (folder / name).read_text(encoding='utf-8'))
                self.assertGreater(len(ElementTree.fromstring(text).findtext('{http://www.w3.org/2000/svg}desc')), 40)
        self.assertIn('role="img" aria-labelledby="title description"', written['architecture.svg'])
        diagrams = load('website/scripts/generate-developer-diagrams.py')
        self.assertEqual(diagrams.text(1, 2, ['a', 'b<c']).count('<tspan'), 2)
        self.assertIn('stroke-dasharray="7 5"', diagrams.arrow(0, 0, 1, 1, reply=True))


class ScreenshotClockTests(TempCase):
    def setUp(self):
        super().setUp()
        self.clocks = load('website/scripts/normalize-screenshot-clocks.py')

    def test_published_screenshots_match_the_reviewed_manifest(self):
        with patch('sys.argv', ['normalize', '--check']), patch('sys.stdout', io.StringIO()) as out:
            self.clocks.main()
        self.assertRegex(out.getvalue(), r'^\d+ clock records verified; 0 images normalized')

    def fixture(self, status_bar=False, alpha=False):
        image = Image.new('RGBA' if alpha else 'RGB', (60, 30), (240, 240, 250, 255) if alpha else (240, 240, 250))
        ImageDraw.Draw(image).text((5, 5), '13:33', fill=(0, 0, 0))
        screenshot = self.tmp / 'shot.png'
        image.save(screenshot)
        donor = Image.new('RGB', (20, 10), (255, 255, 255))
        ImageDraw.Draw(donor).rectangle((4, 2, 15, 7), fill=(10, 10, 10))
        donor.save(self.tmp / 'donor.png')
        strip = self.tmp / 'strip.png'
        Image.new('RGB', (40, 4), (1, 2, 3)).save(strip)
        row = {'path': 'shot.png', 'originalSha256': self.clocks.sha(screenshot), 'rectangle': [2, 2, 40, 20],
               'clockCrop': 'donor.png', 'clockPosition': [4, 4], 'clockSize': [24, 12]}
        if status_bar:
            row['statusBar'] = {'source': 'strip.png', 'sourceSha256': self.clocks.sha(strip),
                                'rectangle': [0, 0, 60, 22], 'crop': [0, 0, 40, 4]}
        manifest = self.tmp / 'clocks.json'
        manifest.write_text(json.dumps({'images': [row]}))
        self.clocks.ROOT, self.clocks.MANIFEST = self.tmp, manifest
        return screenshot, manifest

    def normalize(self, *argv):
        with patch('sys.argv', ['normalize', *argv]), patch('sys.stdout', io.StringIO()) as out:
            self.clocks.main()
        return out.getvalue()

    def test_native_capture_never_applies_legacy_clock_edits(self):
        screenshot, manifest = self.fixture()
        data = json.loads(manifest.read_text())
        data['images'][0].update(edited=False, sha256='changed')
        manifest.write_text(json.dumps(data))
        before = screenshot.read_bytes()
        with self.assertRaisesRegex(SystemExit, 'changed without clock review'):
            self.normalize()
        self.assertEqual(screenshot.read_bytes(), before)

    def test_clock_and_status_bar_edits_stay_inside_their_rectangles(self):
        screenshot, manifest = self.fixture(status_bar=True, alpha=True)
        with Image.open(screenshot) as original:
            before = original.convert('RGB')
        self.assertIn('1 images normalized', self.normalize())
        with Image.open(screenshot) as after:
            self.assertEqual(after.mode, 'RGBA')
            self.assertEqual(after.convert('RGB').getpixel((50, 2)), (1, 2, 3))
            self.assertEqual(after.convert('RGB').getpixel((59, 29)), before.getpixel((59, 29)))
        row = json.loads(manifest.read_text())['images'][0]
        self.assertEqual(row['sha256'], self.clocks.sha(screenshot))
        self.assertIn('0 images normalized', self.normalize('--check'))

    def test_unexpected_inputs_are_refused(self):
        screenshot, manifest = self.fixture()
        with self.assertRaisesRegex(SystemExit, 'changed without clock review'):
            self.normalize('--check')
        screenshot.write_bytes(screenshot.read_bytes() + b'x')
        with self.assertRaisesRegex(SystemExit, 'Unexpected source screenshot'):
            self.normalize()
        screenshot, manifest = self.fixture(status_bar=True)
        data = json.loads(manifest.read_text())
        data['images'][0]['statusBar']['sourceSha256'] = '0'
        manifest.write_text(json.dumps(data))
        with self.assertRaisesRegex(SystemExit, 'Status-bar donor changed'):
            self.normalize()
        screenshot, manifest = self.fixture(status_bar=True)
        data = json.loads(manifest.read_text())
        data['images'][0]['statusBar']['rectangle'] = [42, 0, 58, 4]
        manifest.write_text(json.dumps(data))
        with self.assertRaisesRegex(SystemExit, 'Edit escaped the status-bar band'):
            self.normalize()
        data['images'][0]['clockPosition'] = [30, 4]
        manifest.write_text(json.dumps(data))
        with self.assertRaisesRegex(SystemExit, 'Edit escaped the clock rectangle'):
            self.normalize()

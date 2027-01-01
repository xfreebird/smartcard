"""Package checks, traceability, screenshot indexes, icon rendering and package-manager definitions."""
import hashlib
import io
import json
from pathlib import Path
import struct
import subprocess
import tarfile
from unittest.mock import patch
import zipfile

from PIL import Image

from support import REPO, TempCase, completed, copy_into, image_size, load, png, run


def elf(machine, bits=2, little=True):
    order = '<' if little else '>'
    header = b'\x7fELF' + bytes([bits, 1 if little else 2]) + b'\0' * 12
    return header + struct.pack(order + 'H', machine) + b'\0' * 32


class AndroidAbiTests(TempCase):
    def package(self, entries):
        path = self.tmp / 'app.aab'
        with zipfile.ZipFile(path, 'w') as archive:
            for name, data in entries.items():
                archive.writestr(name, data)
        return path

    def libraries(self, name='libmoldsign.so', prefix='base/', **overrides):
        expected = {'armeabi-v7a': (1, 40), 'arm64-v8a': (2, 183), 'x86': (1, 3), 'x86_64': (2, 62)}
        entries = {f'{prefix}lib/{abi}/{name}': elf(machine, bits) for abi, (bits, machine) in expected.items()}
        entries.update({'lib/mips/libx.so': b'ignored', 'assets/readme.txt': b'not native'})
        entries.update(overrides)
        return entries

    def test_matching_libraries_for_every_abi_pass(self):
        result = run('scripts/check-android-abis.py', self.package(self.libraries()))
        self.assertEqual(result.code, 0)
        self.assertIn('Native libraries verified for armeabi-v7a, arm64-v8a, x86, x86_64: libmoldsign.so', result.stdout)

    def test_wrong_headers_and_mismatched_sets_fail(self):
        cases = [
            ({'lib/x86/libmoldsign.so': b'not an elf'}, 'Invalid native library: lib/x86/libmoldsign.so'),
            ({'lib/x86_64/libmoldsign.so': elf(183, little=False)}, 'Wrong ELF architecture'),
            ({'lib/x86/extra.so': elf(3, 1)}, 'Native library mismatch for x86'),
        ]
        for override, message in cases:
            with self.subTest(message=message):
                result = run('scripts/check-android-abis.py', self.package(self.libraries(prefix='', **override)))
                self.assertIn(message, str(result.code))
        result = run('scripts/check-android-abis.py', self.package({'lib/x86/libmoldsign.so': elf(3, 1)}))
        self.assertEqual(result.code, 'ARM64 native libraries missing')


class JourneyCoverageTests(TempCase):
    def test_repository_catalog_is_traceable(self):
        result = run('scripts/check-journey-coverage.py')
        self.assertEqual(result.code, 0, result.stderr)
        self.assertIn('No tests executed.', result.stdout)
        catalog = json.loads((REPO / 'tests/journeys/catalog.json').read_text())
        incomplete = [row['id'] for row in catalog['journeys']
                      if row['coverage'] != 'automated' or set(row['platforms']) != {
                          platform for name in row['suites'] if catalog['suites'][name]['execution'] != 'manual'
                          for platform in catalog['suites'][name]['platforms']
                          if platform in row['platforms']}]
        gate = run('scripts/check-journey-coverage.py', '--require-full-automation')
        if incomplete:
            self.assertIn('Full automation gate not met: ' + ', '.join(incomplete), gate.code)
        else:
            self.assertEqual(gate.code, 0)

    def fixture(self):
        copy_into(self.tmp, 'tests/journeys/catalog.json', '.github/workflows/ci.yml',
                  'apple/scripts/run-ios-ui-batch.sh', 'apple/scripts/run-mock-ui-tests.sh',
                  'android/scripts/test-journeys.sh',
                  'android/app/src/androidTest/kotlin/md/moldsign/app/FileProtectionInstrumentation.kt')
        catalog = json.loads((self.tmp / 'tests/journeys/catalog.json').read_text())
        source = self.tmp / catalog['source']
        source.parent.mkdir(parents=True)
        source.write_text('| G01 | Install |\n')
        catalog['journeys'] = [row for row in catalog['journeys'] if row['id'] in ('G01', 'P01', 'P02', 'P03')]
        for suite in catalog['suites'].values():
            path = self.tmp / suite['path']
            path.parent.mkdir(parents=True, exist_ok=True)
            path.touch()
        (self.tmp / 'tests/journeys/catalog.json').write_text(json.dumps(catalog))
        self.assertEqual(run('scripts/check-journey-coverage.py', root=self.tmp).code, 0)
        return catalog

    def test_inconsistent_catalogs_are_rejected(self):
        catalog = self.fixture()
        catalog['journeys'][0]['suites'] = ['missing-suite']
        (self.tmp / 'tests/journeys/catalog.json').write_text(json.dumps(catalog))
        with self.assertRaises(AssertionError):
            run('scripts/check-journey-coverage.py', root=self.tmp)

    def test_ci_step_name_invocation_and_condition_are_checked(self):
        self.fixture()
        workflow = self.tmp / '.github/workflows/ci.yml'
        source = workflow.read_text()
        for before, after, error in [
            ('Native Windows first launch', 'Obsolete launch step', 'Expected one CI step'),
            ('& windows/scripts/test-demo-mode.ps1', '# & windows/scripts/test-demo-mode.ps1', 'Missing CI invocation'),
            ("if: vars.APPLE_UI_TESTS == 'true'", 'if: false', 'Changed CI condition'),
        ]:
            with self.subTest(change=before):
                workflow.write_text(source.replace(before, after))
                with self.assertRaisesRegex(AssertionError, error):
                    run('scripts/check-journey-coverage.py', root=self.tmp)

    def test_a_step_a_variable_can_pause_is_not_unconditional_coverage(self):
        self.fixture()
        for path in ('.github/workflows/ci.yml', 'tests/journeys/catalog.json'):
            file = self.tmp / path
            source = file.read_text()
            self.assertIn("matrix.family == 'iPhone'\n" if path.endswith('.yml') else "matrix.family == 'iPhone'", source)
            file.write_text(source.replace("if: matrix.family == 'iPhone'", "if: vars.UNIT == 'true'")
                            .replace('"matrix.family == \'iPhone\'"', '"vars.UNIT == \'true\'"'))
        with self.assertRaisesRegex(AssertionError, 'CI selection mismatch'):
            run('scripts/check-journey-coverage.py', root=self.tmp)

    def test_compiled_suite_must_be_selected_by_the_runner(self):
        self.fixture()
        for path, selection, error in [
            ('apple/scripts/run-ios-ui-batch.sh', 'MobileIdentityUITests', 'iOS batch omits'),
            ('apple/scripts/run-mock-ui-tests.sh', 'MacBrowserUITests', 'macOS batch omits'),
            ('android/scripts/test-journeys.sh', 'identity-rotation', 'Android runner omits'),
        ]:
            with self.subTest(path=path):
                runner = self.tmp / path
                source = runner.read_text()
                runner.write_text(source.replace(selection, ''))
                with self.assertRaisesRegex(AssertionError, error):
                    run('scripts/check-journey-coverage.py', root=self.tmp)
                runner.write_text(source)

    def test_manual_capture_is_not_automatic_coverage(self):
        catalog = self.fixture()
        catalog['journeys'][0].update(platforms=['ios'], coverage='automated', suites=['apple-presentation'])
        (self.tmp / 'tests/journeys/catalog.json').write_text(json.dumps(catalog))
        gate = run('scripts/check-journey-coverage.py', '--require-full-automation', root=self.tmp)
        self.assertIn('Full automation gate not met: G01', gate.code)


class ScreenshotIndexTests(TempCase):
    def test_index_lists_dimensions_and_hashes_per_platform(self):
        png(self.tmp / 'ios/2026-11-01/a/one.png', (3, 7))
        png(self.tmp / 'linux/2026-11-01/two.png', (5, 2))
        png(self.tmp / 'linux/2026-10-30/old.png')
        result = run('scripts/index-screenshots.py', self.tmp, '--date', '2026-11-01')
        index = json.loads((self.tmp / '2026-11-01-index.json').read_text())
        self.assertEqual(json.loads(result.stdout.splitlines()[0]),
                         {'macos': 0, 'ios': 1, 'android': 0, 'windows': 0, 'linux': 1})
        self.assertEqual([(i['path'], i['width'], i['height']) for i in index['images']],
                         [('ios/2026-11-01/a/one.png', 3, 7), ('linux/2026-11-01/two.png', 5, 2)])
        (self.tmp / 'ios/2026-11-01/bad.png').write_bytes(b'GIF89a')
        self.assertIn('Invalid PNG', str(run('scripts/index-screenshots.py', self.tmp, '--date', '2026-11-01').code))


def fake_rsvg(command, check=True):
    """rsvg-convert stand-in: rasterise an RGBA PNG of the requested size."""
    size = int(command[command.index('-w') + 1])
    output = command[command.index('-o') + 1]
    Path(output).parent.mkdir(parents=True, exist_ok=True)
    Image.new('RGBA', (size, size), (63, 110, 245, 128)).save(output)
    return completed(command)


class AppIconTests(TempCase):
    def setUp(self):
        super().setUp()
        self.icons = load('scripts/make-app-icons.py')

    def test_masters_are_valid_svg_with_the_signature_mask(self):
        import xml.etree.ElementTree as ET
        for text in (self.icons.full_bleed(), self.icons.rounded(1024, 100, 185, (14, 12, 0.32)),
                     self.icons.rounded(256, 0, 56, None), self.icons.android_foreground()):
            root = ET.fromstring(text)
            self.assertEqual(root.tag, '{http://www.w3.org/2000/svg}svg')
        self.assertIn('filter="url(#sh)"', self.icons.rounded(128, 8, 26, (2, 2, 0.25)))
        self.assertNotIn('filter=', self.icons.rounded(256, 0, 56, None))
        # The 88-unit disc is scaled into the 30 dp radius of the adaptive icon's centred safe zone.
        scale = 30 / 88
        self.assertIn(f'translate({54 - 128 * scale} {54 - 128 * scale}) scale({scale})', self.icons.android_foreground())

    def test_every_platform_asset_is_written_from_one_design(self):
        self.icons.ROOT = str(self.tmp)
        self.icons.RSVG = str(self.tmp / 'rsvg-convert')
        Path(self.icons.RSVG).touch()
        commands = []

        def subprocess_run(command, check=True):
            commands.append(command)
            return fake_rsvg(command) if command[0] == self.icons.RSVG else completed(command)
        with patch.object(self.icons.subprocess, 'run', subprocess_run), patch('sys.stdout', io.StringIO()) as out:
            self.icons.main()
        with Image.open(self.tmp / 'apple/Apps/iOS/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png') as ios:
            self.assertEqual((ios.size, ios.mode), ((1024, 1024), 'RGB'))
        mac = json.loads((self.tmp / 'apple/Apps/macOS/Assets.xcassets/AppIcon.appiconset/Contents.json').read_text())
        self.assertEqual(len(mac['images']), 10)
        self.assertEqual(image_size(self.tmp / 'apple/Apps/macOS/Assets.xcassets/AppIcon.appiconset/icon_512x512@2x.png'),
                         (1024, 1024))
        self.assertEqual(image_size(self.tmp / 'android/app/src/main/res/drawable-xxxhdpi/ic_launcher_foreground.png'),
                         (432, 432))
        self.assertIn('android:color="#FF3F6EF5"', (self.tmp / 'android/app/src/main/res/drawable/ic_launcher_background.xml').read_text())
        self.assertEqual(commands[-1][1], str(self.tmp / 'windows/scripts/make-icons.py'))
        self.assertTrue((self.tmp / 'linux/data/icons/hicolor/scalable/apps/md.moldsign.MoldSign.svg').is_file())
        self.assertIn('wrote design/app-icon/macos.svg', out.getvalue())
        self.assertFalse(any(Path(c[-1]).exists() for c in commands if c[0] == self.icons.RSVG))

    def test_missing_converter_stops(self):
        self.icons.RSVG = str(self.tmp / 'missing')
        with self.assertRaisesRegex(SystemExit, 'rsvg-convert not found'):
            self.icons.main()

    def test_launch_assets_use_the_same_mark(self):
        copy_into(self.tmp, 'scripts/make-app-icons.py')
        (self.tmp / 'design/app-icon').mkdir(parents=True)
        (self.tmp / 'design/app-icon/android-foreground.svg').write_text('<svg/>')
        with patch('shutil.which', return_value='/usr/bin/rsvg-convert'), patch('subprocess.run', fake_rsvg):
            result = run('scripts/make-launch-assets.py', root=self.tmp)
        self.assertEqual(result.code, 0, result.stderr)
        self.assertIn('eSemnBun</text>', (self.tmp / 'design/launch-screen/AndroidLaunchBranding.svg').read_text())
        self.assertEqual(image_size(self.tmp / 'apple/Apps/iOS/LaunchResources/LaunchMark.png'), (384, 384))
        self.assertEqual(image_size(self.tmp / 'android/app/src/main/res/drawable-xxxhdpi/launch_icon.png'), (1152, 1152))
        with patch('shutil.which', return_value=None):
            self.assertIn('Install librsvg', run('scripts/make-launch-assets.py', root=self.tmp).code)


def release(version='1.4.2', **extra):
    names = [f'esemnbun-{version}-macos-universal.tar.gz', f'esemnbun-cli-{version}-windows-x64.zip',
             f'esemnbun-{version}-linux-x86_64.tar.gz']
    return {'tag_name': f'v{version}', 'draft': False, 'prerelease': False, 'assets': [
        {'name': name, 'browser_download_url': f'https://github.com/xfreebird/smartcard/releases/download/v{version}/{name}',
         'digest': 'sha256:' + hashlib.sha256(name.encode()).hexdigest()} for name in names], **extra}


class MacDistributionTests(TempCase):
    def test_both_app_distributions_reject_a_stale_mcp_helper(self):
        app = self.tmp / 'eSemnBun.app'
        helper = app / 'Contents/Helpers/esemnbun-mcp'
        helper.parent.mkdir(parents=True)
        helper.touch()
        for variant in ('desktop', 'store'):
            with self.subTest(variant=variant):
                result = subprocess.run(['bash', REPO / 'apple/scripts/verify-macos-distribution.sh', variant, app],
                                        capture_output=True, text=True)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn('Stale standalone MCP executable', result.stderr)

    def test_macos_cli_tarball_excludes_stale_build_products(self):
        # Stub out Xcode, signing and DMG creation. Exercise the real archive command
        # with both binaries left in the SwiftPM output directory.
        copy_into(self.tmp, 'scripts/package-macos.sh', 'apple/scripts/require-siri-sdk.sh')
        binaries = self.tmp / 'swift/MoldSignKit/release'
        binaries.mkdir(parents=True)
        (binaries / 'esemnbun').write_bytes(b'cli')
        resources = binaries / 'MoldSign_MoldSignKit.bundle/Contents/Resources/PDFStamp'
        resources.mkdir(parents=True)
        for name in ('LiberationSerif-Regular.ttf', 'metrics.txt', 'coat-of-arms.txt', 'coat-of-arms.svg', 'LICENSE.txt'):
            (resources / name).write_bytes(b'stamp')
        (binaries / 'esemnbun-mcp').write_bytes(b'old helper')
        tools = self.tmp / 'bin'
        tools.mkdir()

        def stub(path, body='exit 0'):
            path.write_text('#!/bin/sh\n' + body + '\n')
            path.chmod(0o755)

        stub(self.tmp / 'apple/scripts/verify-macos-distribution.sh')
        stub(tools / 'xcodebuild', 'echo " MARKETING_VERSION = 1.4.2"')
        stub(tools / 'xcrun', 'case "$1" in --sdk) echo 27.0;; lipo) echo arm64 x86_64;; esac')
        stub(tools / 'swift', 'case " $* " in *" --product esemnbun "*) echo "$PWD/release";; *) exit 1;; esac')
        for name in ('sips', 'iconutil', 'codesign', 'dmgbuild'):
            stub(tools / name)
        result = subprocess.run(['bash', self.tmp / 'scripts/package-macos.sh'], cwd=self.tmp,
                                env={'PATH': f'{tools}:/usr/bin:/bin', 'DMGBUILD': 'dmgbuild'},
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        with tarfile.open(self.tmp / 'dist/macos/esemnbun-1.4.2-macos-universal.tar.gz') as archive:
            self.assertEqual({name.split('/')[0] for name in archive.getnames()},
                             {'esemnbun', 'MoldSign_MoldSignKit.bundle'})
            self.assertIn('MoldSign_MoldSignKit.bundle/Contents/Resources/PDFStamp/LiberationSerif-Regular.ttf',
                          archive.getnames())
            self.assertEqual(archive.extractfile('esemnbun').read(), b'cli')


class PackageDefinitionTests(TempCase):
    def test_linux_cli_stages_its_own_resources_and_ignores_a_stale_helper(self):
        copy_into(self.tmp, 'linux/packaging/install.sh', 'linux/packaging/systemd/esemnbun-server.service.in')
        kit = self.tmp / 'swift/MoldSignKit'
        binaries = kit / '.build/release'
        binaries.mkdir(parents=True)
        (binaries / 'esemnbun').write_bytes(b'cli')
        (binaries / 'esemnbun-mcp').write_bytes(b'old helper')
        (kit / 'Resources').mkdir()
        (kit / 'Resources/localhost.p12').write_bytes(b'fixture')
        resources = kit / 'Sources/MoldSignKit/Resources/PDFStamp'
        resources.mkdir(parents=True)
        (resources / 'metrics.txt').write_bytes(b'stamp')
        # macOS install lacks GNU -D. Implement only that switch for this staging test.
        stub = binaries / 'install'
        stub.write_text('#!/bin/bash\nset -eu\nif [[ "$1" == -d ]]; then exec mkdir -p "$2"; fi\n'
                        'mkdir -p "$(dirname "$3")"\nexec /usr/bin/install "-${1#-D}" "$2" "$3"\n')
        stub.chmod(0o755)
        dest = self.tmp / 'stage'
        subprocess.run(['bash', self.tmp / 'linux/packaging/install.sh', dest, '/usr', 'cli'], check=True,
                       env={'PATH': f'{binaries}:/usr/bin:/bin', 'HOME': str(self.tmp)})
        self.assertEqual(list((dest / 'usr/bin').iterdir()), [dest / 'usr/bin/esemnbun'])
        self.assertEqual((dest / 'usr/share/moldsign-cli/PDFStamp/metrics.txt').read_bytes(), b'stamp')
        self.assertEqual((dest / 'usr/share/moldsign-cli/localhost.p12').read_bytes(), b'fixture')
        unit = (dest / 'usr/lib/systemd/user/esemnbun-server.service').read_text().splitlines()
        self.assertEqual([line for line in unit if line.startswith('ExecStart=')],
                         ['ExecStart=/usr/bin/esemnbun server --unattended'])
        self.assertCountEqual([line for line in unit if line.startswith('LoadCredential=')],
                              [f'LoadCredential={name}:%h/.config/esemnbun/{name}'
                               for name in ('bridge-clients', 'bridge-pin', 'bridge-card.der')])
        self.assertIn('UMask=0077', unit)
        self.assertEqual([line for line in unit if line.startswith('Restart=')], ['Restart=no'])
        self.assertFalse(any(line.startswith(('Environment=', 'EnvironmentFile=', 'SetCredential=')) for line in unit))
        self.assertIn('UnsetEnvironment=MSIGN_PIN', unit)


    def test_definitions_reference_the_public_mirror_and_release_digests(self):
        data = self.tmp / 'release.json'
        data.write_text(json.dumps(release()))
        result = run('scripts/packages/generate.py', data, '--out', self.tmp / 'out')
        self.assertEqual(result.stdout.strip(), 'Generated Homebrew, Scoop, Chocolatey and Arch definitions for 1.4.2')
        formula = (self.tmp / 'out/esemnbun-cli.rb').read_text()
        self.assertIn('url "https://esemnbun.md/packages/downloads/v1.4.2/esemnbun-1.4.2-macos-universal.tar.gz"', formula)
        self.assertIn('sha256 "' + hashlib.sha256(b'esemnbun-1.4.2-macos-universal.tar.gz').hexdigest(), formula)
        for definition in [formula, (REPO / 'distribution/packages/generated/esemnbun-cli.rb').read_text()]:
            self.assertIn('libexec.install "MoldSign_MoldSignKit.bundle"', definition)
            self.assertIn('bin.install_symlink libexec/"esemnbun"', definition)
            self.assertNotIn('esemnbun-mcp', definition)
        scoop = json.loads((self.tmp / 'out/bucket/esemnbun-cli.json').read_text())
        self.assertEqual(scoop['architecture']['64bit']['hash'], hashlib.sha256(b'esemnbun-cli-1.4.2-windows-x64.zip').hexdigest())
        self.assertIn('<version>1.4.2</version>', (self.tmp / 'out/chocolatey/esemnbun-cli.nuspec').read_text())
        self.assertIn(hashlib.sha256((REPO / 'LICENSE').read_bytes()).hexdigest(), (self.tmp / 'out/arch/PKGBUILD').read_text())
        arch = (self.tmp / 'out/arch/PKGBUILD').read_text()
        self.assertIn('usr/bin/esemnbun"', arch)
        self.assertNotIn('esemnbun-mcp', arch)

    def test_untrusted_or_unstable_releases_are_rejected(self):
        data = self.tmp / 'release.json'
        data.write_text(json.dumps(release(prerelease=True)))
        with patch('sys.stderr', io.StringIO()):
            self.assertEqual(run('scripts/packages/generate.py', data, '--out', self.tmp / 'out').code, 2)
        tampered = release()
        tampered['assets'][0]['browser_download_url'] = 'https://example.invalid/x.tar.gz'
        data.write_text(json.dumps(tampered))
        with self.assertRaisesRegex(ValueError, 'Untrusted asset URL or missing digest'):
            run('scripts/packages/generate.py', data, '--out', self.tmp / 'out')


def tarball(members):
    buffer = io.BytesIO()
    with tarfile.open(fileobj=buffer, mode='w:gz') as archive:
        for name, data in members.items():
            info = tarfile.TarInfo(name)
            if data is None:
                info.type = tarfile.DIRTYPE
                archive.addfile(info)
            else:
                info.size = len(data)
                archive.addfile(info, io.BytesIO(data))
    return buffer.getvalue()


class SiteRepositoryTests(TempCase):
    def setUp(self):
        super().setUp()
        copy_into(self.tmp, 'distribution/packages/index.html', 'spec/cli.md', 'spec/mcp.md')
        (self.tmp / 'distribution/packages/signing-key.asc').write_text('key')
        (self.tmp / 'website/src/data').mkdir(parents=True)
        self.blobs = {}

    def published(self, tag, complete=True, draft=False, extra=None):
        version = tag[1:]
        definitions = io.BytesIO()
        with zipfile.ZipFile(definitions, 'w') as archive:
            archive.writestr('arch/PKGBUILD', f'pkgver={tag}')
        stated = {'version': version, 'definitions_sha256': hashlib.sha256(definitions.getvalue()).hexdigest()}
        repositories = tarball({'packages': None, 'packages/apt/dists/stable/Release': b'r',
                                'packages/apt/dists/stable/Release.gpg': b's', 'packages/rpm/x86_64/repodata/repomd.xml': b'x',
                                'packages/rpm/x86_64/repodata/repomd.xml.asc': b'y',
                                'packages/version.json': json.dumps(stated).encode(),
                                f'packages/downloads/{tag}/esemnbun-{version}-macos-universal.tar.gz': b'cli',
                                f'packages/downloads/{tag}/LICENSE': b'MIT',
                                f'packages/downloads/{tag}/nested/skip.txt': b'no', **(extra or {})})
        files = {'esemnbun-package-repositories.tar.gz': repositories,
                 'esemnbun-package-definitions.zip': definitions.getvalue(), f'esemnbun-cli.{version}.nupkg': b'nupkg'}
        if not complete:
            files.pop(f'esemnbun-cli.{version}.nupkg')
        assets = []
        for name, data in files.items():
            identifier = len(self.blobs) + 1
            self.blobs[identifier] = (name, data)
            assets.append({'name': name, 'id': identifier, 'size': len(data), 'digest': 'sha256:' + hashlib.sha256(data).hexdigest(),
                           'url': f'https://api.example.invalid/{tag}/{name}',
                           'browser_download_url': f'https://github.com/xfreebird/smartcard/releases/download/{tag}/{name}'})
        return {'tag_name': tag, 'draft': draft, 'prerelease': False, 'assets': assets}

    def fetch(self, current, releases):
        data = self.tmp / 'release.json'
        data.write_text(json.dumps(current))
        self.fetched = []

        def gh(command):
            self.assertEqual(command[:2], ['gh', 'api'])
            if command[2] == 'repos/xfreebird/smartcard/releases?per_page=100':
                return json.dumps(releases).encode()
            # A file is asked for by its number in this repository, never by an address the description supplied.
            prefix = 'repos/xfreebird/smartcard/releases/assets/'
            self.assertTrue(command[2].startswith(prefix), command[2])
            name, body = self.blobs[int(command[2][len(prefix):])]
            self.fetched.append(name)
            return body
        with patch('subprocess.check_output', gh), patch('subprocess.run') as gpg:
            result = run('scripts/packages/fetch-site-repositories.py', data, root=self.tmp)
        return result, gpg

    def test_signed_feeds_and_two_previous_versions_are_staged(self):
        current, older, oldest, ancient = (self.published(tag) for tag in ('v1.3.0', 'v1.2.0', 'v1.1.0', 'v1.0.0'))
        result, gpg = self.fetch(current, [current, older, oldest, ancient])
        self.assertEqual(result.code, 0, result.stderr)
        packages = self.tmp / 'website/static/packages'
        self.assertEqual((packages / 'apt/dists/stable/Release').read_bytes(), b'r')
        self.assertEqual((packages / 'PKGBUILD').read_text(), 'pkgver=v1.3.0')
        # Published definitions name these files on the website; the two versions before stay for package-manager caches.
        self.assertEqual((packages / 'downloads/v1.3.0/esemnbun-1.3.0-macos-universal.tar.gz').read_bytes(), b'cli')
        self.assertEqual((packages / 'downloads/v1.3.0/LICENSE').read_bytes(), b'MIT')
        self.assertTrue((packages / 'downloads/v1.3.0/esemnbun-package-definitions.zip').is_file())
        self.assertTrue((packages / 'downloads/v1.1.0/esemnbun-1.1.0-macos-universal.tar.gz').is_file())
        self.assertTrue((packages / 'downloads/v1.2.0/LICENSE').is_file())
        self.assertFalse((packages / 'downloads/v1.0.0').exists())
        self.assertFalse((packages / 'downloads/v1.2.0/skip.txt').exists())
        self.assertFalse((packages / 'downloads/v1.2.0/esemnbun-package-definitions.zip').exists())
        self.assertNotIn('@VERSION@', (packages / 'index.html').read_text())
        verified = [call.args[0][0] for call in gpg.call_args_list]
        self.assertEqual(verified, ['gpg', 'gpgv', 'gpgv'])

    def test_the_chocolatey_package_is_linked_on_github_and_never_copied(self):
        current, older = self.published('v1.3.0'), self.published('v1.2.0')
        result, _ = self.fetch(current, [current, older])
        self.assertEqual(result.code, 0, result.stderr)
        packages = self.tmp / 'website/static/packages'
        self.assertEqual([path.name for path in packages.rglob('*.nupkg')], [])
        self.assertEqual(self.fetched, ['esemnbun-package-repositories.tar.gz', 'esemnbun-package-definitions.zip',
                                        'esemnbun-package-repositories.tar.gz'])
        self.assertEqual(json.loads((self.tmp / 'website/src/data/package-release.json').read_text()), {'version': '1.3.0', 'chocolatey': {
            'name': 'esemnbun-cli.1.3.0.nupkg', 'size': 5, 'sha256': hashlib.sha256(b'nupkg').hexdigest(),
            'url': 'https://github.com/xfreebird/smartcard/releases/download/v1.3.0/esemnbun-cli.1.3.0.nupkg'}})
        # The checked-in data is of the same form and names a release file of its own version.
        checked_in = json.loads((REPO / 'website/src/data/package-release.json').read_text())
        version = checked_in['version']
        self.assertEqual(checked_in['chocolatey']['url'],
                         f'https://github.com/xfreebird/smartcard/releases/download/v{version}/esemnbun-cli.{version}.nupkg')
        self.assertEqual(sorted(checked_in['chocolatey']), ['name', 'sha256', 'size', 'url'])
        self.assertRegex(checked_in['chocolatey']['sha256'], r'^[0-9a-f]{64}$')

    def test_partial_release_falls_back_or_keeps_existing_feeds(self):
        partial = self.published('v2.0.0', complete=False)
        good = self.published('v1.9.0')
        result, _ = self.fetch(partial, [partial, good])
        self.assertEqual(result.code, 0, result.stderr)
        chosen = json.loads((self.tmp / 'website/src/data/package-release.json').read_text())
        self.assertEqual((chosen['version'], chosen['chocolatey']['name']), ('1.9.0', 'esemnbun-cli.1.9.0.nupkg'))
        for unusable in (self.published('v1.8.0', draft=True), dict(self.published('v1.8.0'), prerelease=True),
                         dict(self.published('v1.8.0'), tag_name='nightly'), dict(self.published('v1.8.0'), tag_name='v1.8.1')):
            result, gpg = self.fetch(partial, [partial, unusable])
            self.assertEqual((result.code, result.stdout.strip()), (0, 'No complete package release is available yet.'))
            gpg.assert_not_called()
            self.assertEqual(self.fetched, [])

    def test_digest_mismatch_stops_before_staging(self):
        current = self.published('v1.3.0')
        current['assets'][0]['digest'] = 'sha256:' + '0' * 64
        result, gpg = self.fetch(current, [current])
        self.assertEqual(result.code, 'Repository archive digest mismatch')
        self.assertFalse((self.tmp / 'website/static/packages').exists())
        gpg.assert_not_called()
        current = self.published('v1.3.0')
        current['assets'][1]['size'] += 1
        self.assertEqual(self.fetch(current, [current])[0].code, 'Package definitions digest mismatch')
        self.assertFalse((self.tmp / 'website/static/packages').exists())

    def test_foreign_or_incomplete_asset_descriptions_stop_before_any_download(self):
        for index, field, value in ((0, 'browser_download_url', 'https://example.invalid/esemnbun-package-repositories.tar.gz'),
                                    (0, 'browser_download_url', 'https://github.com/other/smartcard/releases/download/v1.3.0/esemnbun-package-repositories.tar.gz'),
                                    (0, 'digest', None), (0, 'digest', 'sha1:' + '0' * 40), (0, 'size', 0), (0, 'id', '1/../../x'),
                                    (1, 'browser_download_url', 'https://github.com/xfreebird/smartcard/releases/download/v1.2.0/esemnbun-package-definitions.zip'),
                                    (2, 'browser_download_url', 'https://esemnbun.md/packages/downloads/v1.3.0/esemnbun-cli.1.3.0.nupkg'),
                                    (2, 'digest', 'sha256:xyz'), (2, 'size', '5')):
            current = self.published('v1.3.0')
            current['assets'][index][field] = value
            result, gpg = self.fetch(current, [current])
            self.assertEqual(result.code, 'Invalid release asset metadata: v1.3.0/' + current['assets'][index]['name'], (index, field))
            self.assertEqual(self.fetched, [], (index, field))
            self.assertFalse((self.tmp / 'website/static/packages').exists())
            gpg.assert_not_called()

    def test_definitions_must_belong_to_the_repository_archive(self):
        current = self.published('v1.3.0')
        stranger = io.BytesIO()
        with zipfile.ZipFile(stranger, 'w') as archive:
            archive.writestr('arch/PKGBUILD', 'pkgver=other')
        asset = current['assets'][1]
        self.blobs[asset['id']] = (asset['name'], stranger.getvalue())
        asset.update(size=len(stranger.getvalue()), digest='sha256:' + hashlib.sha256(stranger.getvalue()).hexdigest())
        result, _ = self.fetch(current, [current])
        self.assertEqual(result.code, 'Package definitions do not belong to the repository archive')
        self.assertFalse((self.tmp / 'website/static/packages').exists())
        outside = self.published('v1.3.0', extra={'elsewhere/esemnbun.msi': b'no'})
        self.assertEqual(self.fetch(outside, [outside])[0].code, 'Unexpected file in the repository archive')
        self.assertFalse((self.tmp / 'website/static/packages').exists())

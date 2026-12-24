"""Exercise publishing boundaries without contacting Huawei."""
import json
import os
from pathlib import Path
import struct
import tempfile
import unittest
from unittest.mock import Mock, patch
import zipfile

import android_edition
import appgallery


def dex(method=b'loadUrl', owner=android_edition.WEB_VIEW):
    """Construct only the tables used by the package check. Both names appear even in sandbox-only code."""
    names = [owner, b'getCurrentWebViewPackage', b'loadUrl']
    data = bytearray(112)
    data[:8] = b'dex\n038\0'

    def table(header, rows):
        struct.pack_into('<II', data, header, len(rows), len(data))
        data.extend(b''.join(rows))

    table(56, [bytes(4)] * len(names))
    table(64, [struct.pack('<I', 0)])
    table(88, [struct.pack('<HHI', 0, 0, names.index(method))])
    for i, name in enumerate(names):
        struct.pack_into('<I', data, 112 + 4 * i, len(data))
        data.extend(bytes([len(name)]) + name + b'\0')
    struct.pack_into('<III', data, 32, len(data), 112, 0x12345678)
    return bytes(data)


def write_apk(path, marker=b'appgallery\n', code=None, skip=None):
    bundle = path.suffix == '.aab'
    resources = 'base/root/' if bundle else ''
    entries = {
        ('base/manifest/' if bundle else '') + 'AndroidManifest.xml': b'fixture manifest',
        ('base/dex/' if bundle else '') + 'classes.dex': dex() if code is None else code,
        resources + 'md/moldsign/core/localhost.p12': b'fixture identity',
        resources + 'md/moldsign/core/allowed-origins.properties': b'fixture origins',
        ('base/' if bundle else '') + 'assets/esemnbun-edition.txt': marker,
    }
    with zipfile.ZipFile(path, 'w') as archive:
        for name, value in entries.items():
            if name != skip:
                archive.writestr(name, value)


class PublishingTests(unittest.TestCase):
    def run_publish(self, api, draft=False, defer=False, marker=b'appgallery\n', code=None):
        with tempfile.TemporaryDirectory() as folder:
            apk = Path(folder) / 'app.apk'
            if marker is None:
                apk.write_bytes(b'not a package')
            else:
                write_apk(apk, marker, code)
            with patch.dict(os.environ, {'HUAWEI_APPGALLERY_SERVICE_ACCOUNT_JSON': '{}'}), \
                 patch('sys.argv', ['appgallery.py', '--apk', str(apk), '--version-code', '112'] + (['--draft'] if draft else []) + (['--defer-if-reviewing'] if defer else [])), \
                 patch.object(appgallery, 'Gallery', return_value=api):
                appgallery.main()

    def test_draft_upload_never_submits(self):
        api = Mock()
        api.call.side_effect = [
            {'appInfo': {'versionCode': 111, 'releaseState': 1}},
            {'uploadUrl': 'https://example.invalid/upload', 'authCode': 'fixture'},
            {'ret': {'code': 0}},
            {'appInfo': {'versionCode': 112}},
        ]
        response = Mock()
        response.json.return_value = {'result': {'UploadFileRsp': {'fileInfoList': [
            {'fileDestUlr': 'fixture'}], 'ifSuccess': 1}}}
        with patch.object(appgallery.requests, 'post', return_value=response), patch.object(appgallery.time, 'sleep'):
            self.run_publish(api, draft=True)
        self.assertFalse(any(call.args[1] == 'app-submit' for call in api.call.call_args_list))
        attached = [call.kwargs['body'] for call in api.call.call_args_list if call.args[1] == 'app-file-info']
        self.assertEqual(attached[0]['files'][0]['fileName'], 'app.apk')

    def test_existing_draft_is_not_submitted(self):
        api = Mock()
        api.call.return_value = {'appInfo': {'versionCode': 112, 'releaseState': 1}}
        self.run_publish(api, draft=True)
        self.assertEqual(api.call.call_count, 1)

    def test_already_submitted_version_does_not_upload(self):
        api = Mock()
        api.call.return_value = {'appInfo': {'versionCode': 112, 'releaseState': 4}}
        self.run_publish(api)
        self.assertEqual(api.call.call_count, 1)

    def test_active_review_is_never_cancelled(self):
        api = Mock()
        api.call.return_value = {'appInfo': {'versionCode': 111, 'releaseState': 4}}
        with self.assertRaisesRegex(RuntimeError, 'active review'):
            self.run_publish(api)
        self.assertEqual(api.call.call_count, 1)

    def test_draft_automation_defers_during_active_review(self):
        for state in (4, 5, 12):
            with self.subTest(state=state):
                api = Mock()
                api.call.return_value = {'appInfo': {'versionCode': 111, 'releaseState': state}}
                self.run_publish(api, draft=True, defer=True)
                self.assertEqual(api.call.call_count, 1)

    def test_parsed_binary_must_match_before_submit(self):
        api = Mock()
        api.call.side_effect = [
            {'appInfo': {'versionCode': 111, 'releaseState': 1}},
            {'uploadUrl': 'https://example.invalid/upload', 'authCode': 'fixture'},
            {'ret': {'code': 0}},
        ] + [{'appInfo': {'versionCode': 111}}] * 16
        response = Mock()
        response.json.return_value = {'result': {'UploadFileRsp': {'fileInfoList': [
            {'fileDestUlr': 'fixture'}], 'ifSuccess': 1}}}
        with patch.object(appgallery.requests, 'post', return_value=response), \
             patch.object(appgallery.time, 'sleep'), \
             self.assertRaisesRegex(RuntimeError, 'expected version code'):
            self.run_publish(api)
        self.assertFalse(any(call.args[1] == 'app-submit' for call in api.call.call_args_list))

    def test_only_marked_huawei_packages_with_the_browser_reach_upload(self):
        for marker, code, message in (
            (b'standard\n', dex(), 'standard edition'),
            (b'appgallery\n', dex(b'getCurrentWebViewPackage'), 'missing in-app browser'),
            (b'', dex(), 'invalid distribution marker'),
            (None, None, 'cannot read app.apk'),
        ):
            with self.subTest(message=message):
                api = Mock()
                api.call.return_value = {'appInfo': {'versionCode': 111, 'releaseState': 1}}
                with patch.object(appgallery.requests, 'post') as post, self.assertRaisesRegex(RuntimeError, message):
                    self.run_publish(api, draft=True, marker=marker, code=code)
                post.assert_not_called()
                self.assertEqual(api.call.call_count, 1)


class EditionTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.apk = Path(folder.name) / 'app.apk'

    def test_marker_is_independent_of_filename_and_browser_code(self):
        for filename, label in [('standard.apk', 'appgallery'), ('appgallery.apk', 'standard'), ('app.aab', 'standard')]:
            path = self.apk.with_name(filename)
            write_apk(path, (label + '\n').encode('ascii'))
            self.assertEqual(android_edition.edition(path), label)

    def test_require_one_exact_marker_in_the_right_location(self):
        for marker in (b'', b'APPGALLERY\n', b'appgallery', b'appgallery\nstandard\n', b' ' * 50):
            write_apk(self.apk, marker)
            with self.assertRaisesRegex(ValueError, 'invalid distribution marker'):
                android_edition.edition(self.apk)
        bundle = self.apk.with_suffix('.aab')
        write_apk(bundle)
        with self.assertRaisesRegex(ValueError, 'invalid distribution marker'):
            android_edition.edition(bundle)
        for path, marker in [(self.apk, 'assets/esemnbun-edition.txt'), (bundle, 'base/assets/esemnbun-edition.txt')]:
            write_apk(path, b'standard\n', skip=marker)
            with self.assertRaisesRegex(ValueError, 'missing or ambiguous'):
                android_edition.edition(path)
            write_apk(path, b'standard\n')
            with zipfile.ZipFile(path, 'a') as archive:
                archive.writestr('feature/assets/esemnbun-edition.txt', b'appgallery\n')
            with self.assertRaisesRegex(ValueError, 'missing or ambiguous'):
                android_edition.edition(path)
        write_apk(self.apk)
        with zipfile.ZipFile(self.apk, 'a') as archive, self.assertWarns(UserWarning):
            archive.writestr('assets/esemnbun-edition.txt', b'standard\n')
        with self.assertRaisesRegex(ValueError, 'duplicate package entries'):
            android_edition.edition(self.apk)

    def test_require_browser_in_actual_code_even_with_portrait_decoder(self):
        for path in (self.apk, self.apk.with_suffix('.aab')):
            write_apk(path, b'standard\n', dex(b'getCurrentWebViewPackage'))
            with zipfile.ZipFile(path, 'a') as archive:
                archive.writestr('assets/classes.dex', dex())
            with self.assertRaisesRegex(ValueError, 'missing in-app browser'):
                android_edition.edition(path)
            with zipfile.ZipFile(path, 'a') as archive:
                archive.writestr(('base/dex/' if path.suffix == '.aab' else '') + 'classes16.dex', dex())
            self.assertEqual(android_edition.edition(path), 'standard')
        write_apk(self.apk, code=dex(owner=b'Landroid/webkit/WebViewClient;'))
        with self.assertRaisesRegex(ValueError, 'missing in-app browser'):
            android_edition.edition(self.apk)

    def test_reject_broken_packages_and_missing_bridge_files(self):
        for name in ('classes.dex', 'AndroidManifest.xml', 'md/moldsign/core/localhost.p12',
                     'md/moldsign/core/allowed-origins.properties'):
            with self.subTest(name=name):
                write_apk(self.apk, skip=name)
                with self.assertRaises(ValueError):
                    android_edition.edition(self.apk)
        damaged = bytearray(dex())
        struct.pack_into('<I', damaged, 92, 0xffffffff)
        bad_reference = bytearray(dex())
        method_start = struct.unpack_from('<I', bad_reference, 92)[0]
        struct.pack_into('<I', bad_reference, method_start + 4, 0xffffffff)
        for code in (dex()[:-1], damaged, bad_reference):
            write_apk(self.apk, code=code)
            with self.assertRaisesRegex(ValueError, 'invalid DEX'):
                android_edition.edition(self.apk)
        write_apk(self.apk)
        self.apk.write_bytes(self.apk.read_bytes().replace(b'fixture origins', b'corrupt origins'))
        with self.assertRaisesRegex(ValueError, 'corrupt package entry'):
            android_edition.edition(self.apk)

    def test_cli_reports_the_edition_and_fails_on_another_one(self):
        with tempfile.TemporaryDirectory() as folder:
            apk = Path(folder) / 'app.apk'
            write_apk(apk)
            for expected, code in (('appgallery', 0), ('standard', 1)):
                with self.subTest(expected=expected), patch('sys.argv', ['android_edition.py', '--expect', expected, str(apk)]), \
                        patch('sys.stdout'), patch('sys.stderr'):
                    try:
                        status = android_edition.main() or 0
                    except SystemExit as stop:
                        status = stop.code
                    self.assertEqual(status, code)
            broken = Path(folder) / 'broken.apk'
            broken.write_bytes(b'not a package')
            with patch('sys.argv', ['android_edition.py', '--expect', 'appgallery', str(broken)]), \
                    patch('sys.stderr'), self.assertRaises(SystemExit) as stop:
                android_edition.main()
            self.assertEqual(stop.exception.code, 1)


if __name__ == '__main__':
    unittest.main()

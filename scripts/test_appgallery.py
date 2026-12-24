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


def write_apk(path, code=b'dex fixture'):
    with zipfile.ZipFile(path, 'w') as archive:
        archive.writestr('classes.dex', code)


class PublishingTests(unittest.TestCase):
    def run_publish(self, api, draft=False, defer=False, code=b'dex fixture'):
        with tempfile.TemporaryDirectory() as folder:
            apk = Path(folder) / 'app.apk'
            if code is None:
                apk.write_bytes(b'not a package')
            else:
                write_apk(apk, code)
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

    def test_only_the_edition_without_the_in_app_browser_is_uploaded(self):
        for code, message in ((b'\x18' + android_edition.WEB_VIEW + b'\x00', 'has the in-app browser'),
                              (None, 'cannot read app.apk')):
            with self.subTest(message=message):
                api = Mock()
                api.call.return_value = {'appInfo': {'versionCode': 111, 'releaseState': 1}}
                with patch.object(appgallery.requests, 'post') as post, self.assertRaisesRegex(RuntimeError, message):
                    self.run_publish(api, draft=True, code=code)
                post.assert_not_called()
                self.assertEqual(api.call.call_count, 1)


class EditionTests(unittest.TestCase):
    @staticmethod
    def sandbox_dex(extra_method=None, result=b'Landroid/content/pm/PackageInfo;', parameters=0):
        """Small DEX table fixture for the isolated portrait decoder's package lookup."""
        names = [android_edition.WEB_VIEW, result, b'getCurrentWebViewPackage',
                 android_edition.SANDBOX_SERVICE, b'loadUrl', b'<init>']
        dex = bytearray(112)
        dex[:8] = b'dex\n038\0'

        def table(header, rows):
            struct.pack_into('<II', dex, header, len(rows), len(dex))
            dex.extend(b''.join(rows))

        table(56, [bytes(4)] * len(names))
        table(64, [struct.pack('<I', i) for i in (0, 1)])
        table(72, [struct.pack('<III', 0, 1, parameters)])
        methods = [struct.pack('<HHI', 0, 0, 2)]
        if extra_method:
            methods.append(struct.pack('<HHI', 0, 0, names.index(extra_method)))
        table(88, methods)
        for i, name in enumerate(names):
            struct.pack_into('<I', dex, 112 + 4 * i, len(dex))
            dex.extend(bytes([len(name)]) + name + b'\0')
        struct.pack_into('<III', dex, 32, len(dex), 112, 0x12345678)
        return bytes(dex)

    def test_only_the_sandbox_package_lookup_is_allowed(self):
        with tempfile.TemporaryDirectory() as folder:
            apk = Path(folder) / 'app.apk'
            lookup = self.sandbox_dex()
            write_apk(apk, lookup)
            self.assertEqual('appgallery', android_edition.edition(apk))
            with zipfile.ZipFile(apk, 'a') as archive:
                archive.writestr('classes2.dex', self.sandbox_dex(b'loadUrl'))
            self.assertEqual('standard', android_edition.edition(apk))

            damaged = bytearray(lookup)
            struct.pack_into('<I', damaged, 92, 0xffffffff)
            for label, code in [
                ('browser constructor', self.sandbox_dex(b'<init>')),
                ('browser method', self.sandbox_dex(b'loadUrl')),
                ('wrong return type', self.sandbox_dex(result=b'V')),
                ('wrong parameters', self.sandbox_dex(parameters=120)),
                ('no sandbox', lookup.replace(android_edition.SANDBOX_SERVICE, b'x' * len(android_edition.SANDBOX_SERVICE))),
                ('invalid method table', damaged),
                ('truncated', lookup[:-1]),
            ]:
                with self.subTest(label=label):
                    write_apk(apk, code)
                    self.assertEqual('standard', android_edition.edition(apk))

    def test_edition_follows_the_web_view_in_any_dex_of_an_apk_or_a_bundle(self):
        with tempfile.TemporaryDirectory() as folder:
            package = Path(folder) / 'app.aab'
            with zipfile.ZipFile(package, 'w') as archive:
                archive.writestr('base/dex/classes.dex', b'Landroid/webkit/WebViewClient;Landroid/webkit/MimeTypeMap;')
                archive.writestr('base/dex/classes2.dex', b'plain')
                archive.writestr('base/assets/classes-notes.txt', android_edition.WEB_VIEW)
            self.assertEqual(android_edition.edition(package), 'appgallery')
            with zipfile.ZipFile(package, 'a') as archive:
                archive.writestr('base/dex/classes3.dex', b'\x18' + android_edition.WEB_VIEW + b'\x00')
            self.assertEqual(android_edition.edition(package), 'standard')
            empty = Path(folder) / 'empty.apk'
            with zipfile.ZipFile(empty, 'w') as archive:
                archive.writestr('AndroidManifest.xml', b'')
            with self.assertRaisesRegex(ValueError, 'no DEX code'):
                android_edition.edition(empty)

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

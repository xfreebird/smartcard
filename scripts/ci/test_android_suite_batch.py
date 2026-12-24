"""Instrumentation's shell exit code does not establish suite completion."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


PHASES = ['journeys', 'storage', 'prepare', 'verify', 'saved-identities', 'browser-authentication',
          'edge-to-edge', 'identity-portrait', 'identity-scan', 'identity-rotation']


class AndroidSuiteBatchTests(unittest.TestCase):
    def run_batch(self, failure=None, wrong_marker=None, cached_capture=False):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            adb = root / 'adb'
            adb.write_text('''#!/usr/bin/env python3
import os, sys
from pathlib import Path
args = sys.argv[1:]
if 'exec-out' in args:
    if 'screencap' in args:
        sys.stdout.buffer.write(b'\\x89PNG\\r\\n\\x1a\\nlive')
    elif os.environ.get('CACHED_CAPTURE') == '1':
        sys.stdout.buffer.write(b'\\x89PNG\\r\\n\\x1a\\ncached')
    else:
        print('cat: cache/native-ui-failure.png: No such file or directory')
    sys.exit(0)
if 'instrument' not in args:
    sys.exit(0)
if 'phase' in args:
    phase = args[args.index('phase') + 1]
else:
    suite = args[args.index('suite') + 1]
    phase = 'storage' if suite == 'protection' else suite
with Path(os.environ['CALLS']).open('a') as stream:
    stream.write(phase + '\\n')
if os.environ.get('FAIL_PHASE') == phase:
    print('INSTRUMENTATION_CODE: 0')
elif phase not in ('journeys', 'storage', 'prepare', 'verify'):
    marker = 'storage' if os.environ.get('WRONG_MARKER') == phase else phase
    print('INSTRUMENTATION_RESULT: result=PASS: ' + marker)
    print('INSTRUMENTATION_CODE: -1')
elif phase == 'journeys':
    print('INSTRUMENTATION_RESULT: result=' + '\\n'.join(f'case-{i}:pass' for i in range(34)))
    print('INSTRUMENTATION_CODE: -1')
else:
    print('INSTRUMENTATION_RESULT: result=PASS: complete')
    print('INSTRUMENTATION_CODE: -1')
''')
            adb.chmod(0o700)
            calls = root / 'calls'
            result = subprocess.run(['bash', str(ROOT / 'android/scripts/test-journeys.sh'),
                                     'emulator-5554', 'app.apk', 'tests.apk', str(root / 'evidence')],
                                    env=dict(os.environ, ADB=str(adb), CALLS=str(calls), FAIL_PHASE=failure or '',
                                             WRONG_MARKER=wrong_marker or '', CACHED_CAPTURE='1' if cached_capture else '0'),
                                    capture_output=True, text=True)
            if failure or wrong_marker:
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual((root / 'evidence/failure.png').read_bytes(),
                                 b'\x89PNG\r\n\x1a\n' + (b'cached' if cached_capture else b'live'))
            return result.returncode, calls.read_text().splitlines()

    def test_failure_uses_cached_png_or_falls_back_when_adb_returns_error_text_as_success(self):
        for cached in (True, False):
            with self.subTest(cached=cached):
                status, calls = self.run_batch(failure='journeys', cached_capture=cached)
                self.assertNotEqual(status, 0)
                self.assertEqual(calls, ['journeys'])

    def test_all_suites_are_required_including_both_restart_phases(self):
        status, calls = self.run_batch()
        self.assertEqual(status, 0)
        self.assertEqual(calls, PHASES)

    def test_named_suites_cannot_pass_with_another_suites_result(self):
        for phase in PHASES[4:]:
            with self.subTest(phase=phase):
                status, calls = self.run_batch(wrong_marker=phase)
                self.assertNotEqual(status, 0)
                self.assertEqual(calls[-1], phase)

    def test_instrumentation_failure_fails_even_when_adb_returns_success(self):
        for phase in PHASES:
            with self.subTest(phase=phase):
                status, calls = self.run_batch(phase)
                self.assertNotEqual(status, 0)
                self.assertEqual(calls[-1], phase)

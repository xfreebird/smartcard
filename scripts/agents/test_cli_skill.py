"""The command-line skill: its helper with stand-ins for esemnbun and the PIN window. No card, no window, no real PIN."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SKILL = ROOT / 'distribution/agents/skills/esemnbun-cli'
CERTIFICATE = 'AB' * 32
PIN = 'made-up-pin'

ESEMNBUN = r'''#!/bin/bash
printf '%s\n' "$@" >> "$FAKE/arguments"; echo -- >> "$FAKE/arguments"
[ -z "${MSIGN_PIN+set}" ] || echo leaked >> "$FAKE/environment"
if [ "$1" = cert ]; then
  printf 'Holder:   OTHER PERSON\nSHA-256:  %s\n\nHolder:   POPESCU ION <b>&\nSHA-256:  %s\n' "$(printf 'cd%.0s' {1..32})" "$(printf 'ab%.0s' {1..32})"
  exit "${CERT_EXIT:-0}"
fi
IFS= read -r line; printf '%s' "$line" > "$FAKE/pin"
[ "${SIGN_EXIT:-0}" = 0 ] || exit "$SIGN_EXIT"
{ cat "$2"; echo signed; } > "$3"
'''
WINDOW = r'''#!/bin/bash
printf '%s\n' "$@" > "$FAKE/window"
[ -z "${CHANGE:-}" ] || echo changed >> "$CHANGE"
[ -z "${DECLINE:-}" ] || exit 1
printf '%s\n' "$FAKE_PIN"
'''


@unittest.skipIf(os.name == 'nt', 'the shell helper is for macOS and Linux')
class SignHelperTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.tmp = Path(folder.name)
        self.fake, self.work, self.temporary = (self.tmp / name for name in ('fake', 'work folder', 'temporary'))
        for path in (self.fake, self.work, self.temporary):
            path.mkdir()
        self.programs('esemnbun', 'zenity')
        self.pdf = self.work / 'Agreement & "annex".pdf'
        self.pdf.write_bytes(b'%PDF-1.7 made up\n')
        self.out = self.work / 'signed.pdf'

    def programs(self, *names):
        for name in ('esemnbun', 'zenity', 'kdialog', 'uname'):
            (self.fake / name).unlink(missing_ok=True)
        for name in (*names, 'uname'):
            path = self.fake / name
            path.write_text({'esemnbun': ESEMNBUN, 'uname': '#!/bin/bash\necho Linux\n'}.get(name, WINDOW))
            path.chmod(0o755)

    def sign(self, *arguments, trace=False, **environment):
        command = ['/bin/bash', *(['-x'] if trace else []), str(SKILL / 'scripts/sign.sh')]
        if not arguments:
            arguments = ('--certificate', CERTIFICATE, '--in', self.pdf, '--out', self.out)
        env = {'PATH': f'{self.fake}:/usr/bin:/bin', 'FAKE': str(self.fake), 'FAKE_PIN': PIN, 'DISPLAY': ':0',
               'TMPDIR': str(self.temporary), 'MSIGN_PIN': 'must not be used', **environment}
        return subprocess.run([*command, *map(str, arguments)], cwd=self.work, env=env, capture_output=True, text=True, timeout=30)

    def calls(self):
        path = self.fake / 'arguments'
        return [call.strip().split('\n') for call in path.read_text().split('--\n') if call.strip()] if path.exists() else []

    def assert_clean(self, result):
        self.assertNotIn(PIN, result.stdout + result.stderr)
        self.assertEqual(list(self.temporary.iterdir()), [])
        self.assertFalse((self.fake / 'environment').exists())
        self.assertFalse(any(PIN in argument for call in self.calls() for argument in call))

    def test_the_person_sees_the_request_and_only_esemnbun_gets_the_pin(self):
        result = self.sign(trace=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assert_clean(result)
        self.assertEqual((self.fake / 'pin').read_text(), PIN)
        window = (self.fake / 'window').read_text()
        for shown in ('Agreement &amp; ', 'POPESCU ION &lt;b&gt;&amp;', str(self.out), hashlib.sha256(self.pdf.read_bytes()).hexdigest()):
            self.assertIn(shown, window)
        self.assertNotIn('OTHER PERSON', window)
        read, sign = self.calls()
        self.assertEqual(read, ['cert'])
        self.assertEqual(sign[2:], [str(self.out), '--signing-certificate', CERTIFICATE, '--pin-stdin'])
        self.assertIn(hashlib.sha256(self.out.read_bytes()).hexdigest(), result.stdout)

    def test_the_signed_bytes_are_the_ones_that_were_shown(self):
        before = self.pdf.read_bytes()
        self.assertEqual(self.sign(CHANGE=str(self.pdf)).returncode, 0)
        self.assertNotEqual(self.pdf.read_bytes(), before)
        self.assertEqual(self.out.read_bytes(), before + b'signed\n')

    def test_tokens_stamps_and_the_second_window_program(self):
        self.programs('esemnbun', 'kdialog')
        result = self.sign('--certificate', CERTIFICATE.lower(), '--in', self.pdf.name, '--out', 'signed.pdf',
                           '--token', 'safenet', '--reader', 'Reader 1 (USB)', '--stamp', '1,3-4')
        self.assertEqual(result.returncode, 0, result.stderr)
        read, sign = self.calls()
        self.assertEqual(read, ['cert', '--safenet', '--reader', 'Reader 1 (USB)'])
        self.assertEqual(sign[2:], [str(self.out.resolve()), '--safenet', '--reader', 'Reader 1 (USB)',
                                    '--signing-certificate', CERTIFICATE.lower(), '--stamp', '1,3-4', '--pin-stdin'])

    def test_a_refusal_an_empty_pin_or_an_error_never_signs_twice(self):
        for environment, code, calls in (({'DECLINE': '1'}, 10, 1), ({'FAKE_PIN': ''}, 10, 1), ({'CERT_EXIT': '5'}, 5, 1),
                                         ({'SIGN_EXIT': '3'}, 3, 2), ({'SIGN_EXIT': '4'}, 4, 2), ({'SIGN_EXIT': '6'}, 6, 2)):
            with self.subTest(environment):
                (self.fake / 'arguments').unlink(missing_ok=True)
                result = self.sign(**environment)
                self.assertEqual(result.returncode, code)
                self.assertEqual(len(self.calls()), calls)
                self.assertFalse(self.out.exists())
                self.assertNotIn(PIN, result.stdout + result.stderr)

    def test_without_a_window_it_stops_before_the_device_is_used(self):
        for environment in ({'DISPLAY': ''}, {}):
            if not environment:
                self.programs('esemnbun')
                if any(shutil.which(name, path='/usr/bin:/bin') for name in ('zenity', 'kdialog')):
                    continue
            self.assertEqual(self.sign(**environment).returncode, 11)
            self.assertEqual(self.calls(), [])

    def test_wrong_requests_stop_before_the_device_is_used(self):
        self.out.write_text('mine')
        base = {'--certificate': CERTIFICATE, '--in': self.pdf, '--out': self.work / 'new.pdf'}
        for change in ({'--certificate': 'AB'}, {'--in': self.work / 'missing.pdf'}, {'--in': self.work}, {'--out': self.out}, {'--out': ''},
                       {'--out': self.work / 'missing/new.pdf'}, {'--token': 'safenet'}, {'--token': 'other', '--reader': 'R'}, {'--pin': '1'}):
            with self.subTest(change):
                result = self.sign(*(value for pair in {**base, **change}.items() for value in pair))
                self.assertEqual(result.returncode, 12, result.stderr)
        self.assertEqual(self.out.read_text(), 'mine')
        self.assertEqual(self.calls(), [])

    def test_a_device_with_another_certificate_never_gets_a_pin(self):
        result = self.sign('--certificate', 'EF' * 32, '--in', self.pdf, '--out', self.out)
        self.assertEqual(result.returncode, 12)
        self.assertFalse((self.fake / 'window').exists())
        self.assertEqual(len(self.calls()), 1)


class SkillTextTests(unittest.TestCase):
    def setUp(self):
        self.text = (SKILL / 'SKILL.md').read_text(encoding='utf-8')
        self.contract = (ROOT / 'spec/cli.md').read_text(encoding='utf-8')

    def test_commands_and_states_exist_in_the_contract(self):
        for command in ('capabilities --json', 'verify --json', 'readers', 'cert --epass2003', 'cert --safenet'):
            self.assertIn(f'esemnbun {command}', self.text)
        for state in ('valid', 'unconfirmed', 'incomplete', 'invalid', 'no_recognized_signature'):
            self.assertIn(f'| `{state}` |', self.text)
            self.assertIn(f'| `{state}` |', self.contract)
        available = json.loads(self.contract.split('```json\n')[1].split('```')[0])['data']['commands']
        for command in ('pin', 'sign-hex', 'cms-for-hash', 'remove-file', 'encrypt', 'decrypt', 'verify', 'cert', 'readers'):
            self.assertIn(command, available)

    def test_both_helpers_and_the_text_agree_on_the_exit_codes(self):
        shell, windows = ((SKILL / 'scripts' / name).read_text(encoding='utf-8') for name in ('sign.sh', 'sign.ps1'))
        for code in ('10', '11', '12'):
            self.assertIn(f'| {code} |', self.text)
            for helper in (shell, windows):
                self.assertRegex(helper, rf'\b{code}\b')
        for helper in (shell, windows):
            self.assertIn('--pin-stdin', helper)
            self.assertNotRegex(helper, r'(?i)retry|again')
        self.assertTrue(os.access(SKILL / 'scripts/sign.sh', os.X_OK))
        self.assertTrue(windows.isascii(), 'Windows PowerShell 5.1 reads a file without a mark as ANSI')


if __name__ == '__main__':
    unittest.main()

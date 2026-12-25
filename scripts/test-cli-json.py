#!/usr/bin/env python3
"""Process-level Swift CLI JSON regression checks. Never opens a card or requests a PIN.

Optional genuine synthetic detached fixtures can be exported by the Swift missing-reference test.
Usage: python3 scripts/test-cli-json.py /path/esemnbun --detached-fixtures /path/fixtures
"""
import argparse
import json
import os
from pathlib import Path
import subprocess
import tempfile


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('cli', type=Path)
    parser.add_argument('--detached-fixtures', type=Path)
    parser.add_argument('--results', type=Path)
    args = parser.parse_args()
    cli = args.cli.resolve()
    repo = Path(__file__).resolve().parents[1]
    checks = []
    with tempfile.TemporaryDirectory(prefix='esemnbun-cli-json-') as directory:
        root = Path(directory)

        def check(name, words, exit_code, status=None, error=None, diagnostics=None):
            process = subprocess.run([str(cli), *map(str, words)], capture_output=True, text=True, timeout=15)
            assert process.returncode == exit_code, (name, process.returncode, process.stderr)
            if diagnostics is not None:
                assert process.stderr.splitlines() == diagnostics, (name, process.stderr)
            result = json.loads(process.stdout)
            assert result['schemaVersion'] == 1, name
            if status:
                assert result['ok'] and result['data']['status'] == status, (name, result)
            if error:
                assert not result['ok'] and result['error']['code'] == error, (name, result)
            assert str(root) not in process.stdout, name
            assert 'private-value' not in process.stdout + process.stderr, name
            checks.append({'case': name, 'exitCode': exit_code, 'result': result})
            return result

        capability = check('capabilities', ['capabilities', '--json'], 0)
        assert capability['data']['verification']['json'], 'This suite targets the Swift JSON verifier'
        assert capability['data']['signingMethods'] == ['card-reader']
        assert 'mcp' not in capability['data']['commands']
        assert not capability['data']['mcpServerAvailable']
        for command in ('mcp', '--phone', '--nfc'):
            rejected = subprocess.run([str(cli), command, 'ignored'], cwd=root,
                                      stdin=subprocess.DEVNULL, capture_output=True, timeout=5)
            assert rejected.returncode == 1 and b'Usage' in rejected.stdout + rejected.stderr
            assert not (root / 'ignored').exists()
        unsigned = repo / 'swift/MoldSignKit/Tests/MoldSignKitTests/Fixtures/unsigned.pdf'
        assert 'card' in capability['data']['commands']
        assert capability['data']['cardDetails'] == {'requiresPIN': False, 'photoExport': True}
        protected = root / 'existing'
        protected.write_bytes(b'original')
        token = ['--experimental-tokens', '--epass2003', '--reader', 'test']
        fingerprint = ['--signing-certificate', 'A0' * 32]
        signing = [*token, *fingerprint, '--pin-stdin']
        cases = [
            (['card', '--mrz-stdin', '--photo-out', protected], ''),
            (['card', '--mrz-stdin'], 'private-value\n31 02 2000\n01 01 2035\n'),
            (['card', '--mrz-stdin'], 'private-value\n29 02 2000\n01 01 2035\n'),
            (['card', '--pin-stdin'], ''),
            (['card', '--photo-out'], ''),
            (['card', '--phone'], ''),
            (['sign', unsigned, '--signing-certificate', 'broken'], ''),
            (['sign', unsigned, protected], ''),
            (['sign', unsigned, '--stamp', 'all', '--stamp-at-page', '0,0.1,0.2'], ''),
            (['xades', 'XAdES-BES', unsigned, protected], ''),
            (['xades', 'XAdES-BES', unsigned, 'ignored', '--nfc'], ''),
            (['cert', '--phone'], ''),
            (['cert', *fingerprint], ''),
            (['cert', *token, '--signing-certificate'], ''),
            (['cert', *token, '--signing-certificate', 'A0' * 31], ''),
            (['cert', *token, '--signing-certificate', 'GG' * 32], ''),
            (['cert', *token, *fingerprint, *fingerprint], ''),
            (['cert', *token, *fingerprint, '--pin-stdin'], ''),
            (['cert', *token, *fingerprint, '--out'], ''),
            (['cert', '--epass2003', '--reader', 'test'], ''),
            (['cert', '--epass2003', '--experimental-tokens'], ''),
            (['cert', '--epass2003', '--experimental-tokens', '--reader', 'test', '--pin-stdin'], ''),
            (['cert', '--diagnostic-log', '--epass2003', '--experimental-tokens', '--reader', 'test'], ''),
            (['sign', unsigned, 'ignored', *token, '--pin-stdin'], ''),
            (['sign', unsigned, 'ignored', *token, '--pin-stdin', '--signing-certificate', 'bad'], ''),
            (['sign', protected, 'ignored', *signing], ''),
            (['sign', unsigned, protected, *signing], ''),
            (['xades', 'XAdES-BES', unsigned, 'ignored', *token, '--pin-stdin'], ''),
            (['xades', 'XAdES-T', root, 'ignored', *signing], ''),
            (['xades', 'XAdES-C', unsigned, 'ignored', '--digest', 'MD5', *signing], ''),
            (['sign-hex', '00', *token, '--pin-stdin'], ''),
            (['sign-hex', '00' * 256, *signing], ''),
            (['sign-hex', '00' * 51, *signing], ''),
            (['sign-hex', '3031300d060960864801650304020105000420' + '00' * 31, *signing], ''),
            (['cms-for-hash', 'BB' * 32, *token, '--pin-stdin'], ''),
            (['cms-for-hash', 'BB' * 31, *signing], ''),
            (['probe', *token], ''),
            (['server', *token], ''),
            (['cert', *token, '--epass2003'], ''),
            (['cert', *token, '--out', protected], ''),
            (['sign-hex', '00', '--nfc'], ''),
            (['server', '--phone'], ''),
        ]
        for words, lines in cases:
            rejected = subprocess.run([str(cli), *map(str, words)], cwd=root, input=lines, text=True,
                                      env={'PATH': os.environ['PATH']}, capture_output=True, timeout=5)
            assert rejected.returncode == 1, (words[0], rejected.returncode, rejected.stderr)
            assert 'private-value' not in rejected.stdout + rejected.stderr
            assert protected.read_bytes() == b'original' and not (root / 'ignored').exists()
        # Accepted selectors must reach the output check before opening the named reader.
        selected = subprocess.run([str(cli), 'cert', *token, '--out', str(protected),
                                   '--signing-certificate', 'a0B1' * 16],
                                  cwd=root, stdin=subprocess.DEVNULL, text=True, capture_output=True, timeout=5,
                                  env={'PATH': os.environ['PATH']})
        assert selected.returncode == 1 and 'destination already exists' in selected.stderr, selected.stderr
        assert not selected.stdout and protected.read_bytes() == b'original'
        # Environment defaults must never authorize a token PIN. Each case fails before opening a reader.
        token_rejections = [
            ([*token[1:], *fingerprint, '--pin-stdin'], '--experimental-tokens'),
            ([*token, *fingerprint, '--silent'], '--pin-stdin'),
            ([*token, *fingerprint], '--pin-stdin'),
        ]
        for flags, required in token_rejections:
            rejected = subprocess.run([str(cli), 'sign', str(unsigned), 'ignored', *flags], cwd=root,
                                      stdin=subprocess.DEVNULL, text=True, capture_output=True, timeout=5,
                                      env={'PATH': os.environ['PATH'], 'MSIGN_EXPERIMENTAL_TOKENS': '1',
                                           'MSIGN_PIN': 'private-value'})
            assert rejected.returncode == 1 and required in rejected.stderr, (flags, rejected.stderr)
            assert 'private-value' not in rejected.stdout + rejected.stderr and not (root / 'ignored').exists()
        print(f'CLI input checks passed: {len(cases) + len(token_rejections) + 4}')
        unsigned_result = check('unsigned', ['verify', '--json', unsigned], 2, 'no_recognized_signature')
        for flag in ('--verbose', '--debug', '-v', '--silent', '--quiet', '-q'):
            verbose = flag in ('--verbose', '--debug', '-v')
            assert check('capabilities_' + flag, [flag, 'capabilities', '--json'], 0,
                         diagnostics=['debug: command=capabilities transport=offline', 'debug: exit=0']
                         if verbose else []) == capability
            assert check('verify_' + flag, ['verify', '--json', unsigned, flag], 2, 'no_recognized_signature',
                         diagnostics=['debug: command=verify transport=offline', 'debug: exit=2']
                         if verbose else []) == unsigned_result
        for flags in (['--debug', '--silent'], ['--quiet', '-q'], ['-v', '--verbose']):
            check('conflict_' + flags[0], ['capabilities', '--json', *flags], 1, error='INVALID_ARGUMENT')
            check('verify_conflict_' + flags[0], ['verify', '--json', unsigned, *flags], 1, error='INVALID_ARGUMENT')

        def run(words, **kwargs):
            return subprocess.run([str(cli), *map(str, words)], cwd=root, capture_output=True,
                                  text=True, timeout=10, env={k: v for k, v in os.environ.items()
                                                             if k != 'MSIGN_PIN'}, **kwargs)

        for words, lines in [
            (['sign', 'private-value.pdf'], ''),
            (['card', '--mrz-stdin'], 'private-value\n31 02 2000\n01 01 2035\n'),
        ]:
            result = run(['--debug', *words], input=lines)
            assert result.returncode == 1 and 'private-value' not in result.stdout + result.stderr
            assert f'debug: command={words[0]} transport=card-reader' in result.stderr
            assert 'debug: exit=1' in result.stderr

        # Run with a terminal attached to stdin so accidental prompt fallbacks fail the test.
        if hasattr(os, 'openpty'):
            master, terminal = os.openpty()
            try:
                for words in (['card'], ['card', '--mrz-stdin'], ['encrypt', protected, 'ignored'],
                              ['encrypt', protected, 'ignored', '--password-stdin'],
                              ['sign', 'missing.pdf'], ['sign', 'missing.pdf', '--pin-stdin'],
                              ['sign', unsigned, 'ignored', *signing]):
                    result = run(['--silent', *words], stdin=terminal)
                    assert result.returncode == 1 and not result.stdout and 'debug:' not in result.stderr
                    assert not (root / 'ignored').exists()
            finally:
                os.close(terminal)
                os.close(master)
        encrypted, restored = root / 'encrypted', root / 'restored'
        for words in (['--silent', 'encrypt', protected, encrypted], ['decrypt', encrypted, restored, '-q']):
            result = run([*words, '--password-stdin'], input='private-value\n')
            assert result.returncode == 0 and result.stdout.strip(), result.stderr
            assert 'private-value' not in result.stdout + result.stderr and 'debug:' not in result.stderr
        assert restored.read_bytes() == protected.read_bytes()
        check('unreadable', ['verify', '--json', root / 'private-missing.pdf'], 1, error='INPUT_UNREADABLE')
        check('bad_arguments', ['verify', '--json'], 1, error='INVALID_ARGUMENT')
        check('unsupported_sign', ['sign', 'private-value', '--json'], 1, error='UNSUPPORTED')
        link = root / 'symlink.pdf'
        link.symlink_to(unsigned)
        check('symlink_input', ['verify', '--json', link], 1, error='INPUT_UNREADABLE')
        fifo = root / 'pipe.pdf'
        os.mkfifo(fifo)
        check('fifo_input', ['verify', '--json', fifo], 1, error='INPUT_UNREADABLE')
        if args.detached_fixtures:
            fixtures = args.detached_fixtures.resolve()
            signature = fixtures / 'detached-signature.xml'
            originals = list(fixtures.glob('*.txt'))
            assert len(originals) == 1 and signature.is_file(), 'Expected one XML signature and one synthetic TXT original'
            missing = root / 'missing'
            missing.mkdir()
            tampered = root / 'tampered'
            tampered.mkdir()
            (tampered / originals[0].name).write_bytes(b'tampered bytes')
            check('missing_original', ['verify', '--json', signature, missing], 2, 'incomplete')
            check('resolved_original', ['verify', '--json', signature, fixtures], 0, 'unconfirmed')
            # The vendor-oriented core does not normalize every XML spelling; never accept it as valid.
            import re
            single_quoted = root / 'single-quoted.xml'
            single_quoted.write_text(re.sub(r'URI="(file:/[^"]*)"', r"URI='\1'", signature.read_text()))
            check('unsupported_quoting_not_validated', ['verify', '--json', single_quoted, fixtures], 2, 'invalid')
            check('tampered_original', ['verify', '--json', signature, tampered], 2, 'invalid')
    if args.results:
        args.results.write_text(json.dumps(checks, indent=2) + '\n')
    print(f'CLI JSON process checks passed: {len(checks)}')


if __name__ == '__main__':
    main()

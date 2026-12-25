#!/usr/bin/env python3
"""Process-level Swift CLI JSON regression checks. Never opens a card or requests a PIN.

Optional genuine synthetic detached fixtures can be exported by the Swift missing-reference test.
Usage: python3 scripts/test-cli-json.py /path/esemnbun --detached-fixtures /path/fixtures
"""
import argparse
import http.client
import json
import os
from pathlib import Path
import socket
import subprocess
import tempfile
import time


def check_browser_bridge(cli, root, env, mode, origin):
    """Probe browser startup without an attached terminal, signing or enumerating cards."""
    # Reserve both ports together so they cannot be the same. Release them just before exec.
    with socket.socket() as plain, socket.socket() as tls:
        plain.bind(('127.0.0.1', 0))
        tls.bind(('127.0.0.1', 0))
        port, tls_port = plain.getsockname()[1], tls.getsockname()[1]
    child = subprocess.Popen([str(cli), 'server', str(port), str(tls_port), *mode],
                             cwd=root, env=env, stdin=subprocess.DEVNULL, start_new_session=True,
                             stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    try:
        deadline = time.monotonic() + 5
        while child.poll() is None and time.monotonic() < deadline:
            connection = http.client.HTTPConnection('127.0.0.1', port, timeout=1)
            try:
                connection.request('OPTIONS', '/hello', headers={
                    'Origin': origin, 'Access-Control-Request-Method': 'GET'})
                response = connection.getresponse()
                assert response.status == 200 and response.getheader('Access-Control-Allow-Origin') == origin
                assert response.read() == b''
                break
            except ConnectionRefusedError:
                time.sleep(0.05)
            finally:
                connection.close()
        else:
            raise AssertionError(f'CLI bridge failed to start in mode {mode}')
    finally:
        if child.poll() is None:
            child.terminate()
        try:
            output, errors = child.communicate(timeout=2)
        except subprocess.TimeoutExpired:
            child.kill()
            output, errors = child.communicate(timeout=2)
    assert 'private-value' not in output + errors
    if '--silent' in mode:
        assert not output


def check_bridge_credentials(cli, root, platform, bridge_env):
    """Exercise startup rejection only. These files contain no valid signing credentials."""
    missing = 'Missing or unsafe bridge credentials'
    malformed = 'Invalid bridge credential contents'
    count = 0

    def reject(directory, expected=missing, options=('--silent',)):
        nonlocal count
        env = bridge_env.copy()
        if directory is not None:
            env['CREDENTIALS_DIRECTORY'] = str(directory)
        result = subprocess.run([str(cli), 'server', '--unattended', *options], cwd=root, env=env,
                                input='private-value-stdin\n', capture_output=True, text=True, timeout=5)
        assert result.returncode == 1 and not result.stdout and expected in result.stderr, expected
        assert 'private-value' not in result.stderr and str(root) not in result.stderr
        if expected in (missing, malformed):
            assert 'restart the service' in result.stderr
        count += 1

    if platform != 'linux':
        reject(None, 'only on Linux')
        return count

    reject(None)
    reject(None, 'Omit --pin-stdin', ('--pin-stdin',))
    directory = root.resolve() / 'private-value-directory'
    directory.mkdir(mode=0o700)
    reject(directory)
    limits = {'bridge-clients': 65536, 'bridge-pin': 64, 'bridge-card.der': 16384}
    for name in limits:
        path = directory / name
        path.write_bytes(b'private-value-file')
        path.chmod(0o600)
    # Distinguish invalid contents from filesystem rejections. The latter must
    # fail before the service parses any configuration or starts a listener.
    reject(directory, malformed, ())
    reject(directory, malformed, ('18480', '18443', '--verbose'))
    reject(directory.name)
    directory.chmod(0o750)
    reject(directory)
    directory.chmod(0o700)
    alias = root / 'credentials-alias'
    alias.symlink_to(directory, target_is_directory=True)
    reject(alias)
    parent = root / 'parent-alias'
    parent.symlink_to(root.resolve(), target_is_directory=True)
    reject(parent / directory.name)

    for name, limit in limits.items():
        path = directory / name
        path.chmod(0o640)
        reject(directory)
        path.chmod(0o600)
        path.write_bytes(b'x' * (limit + 1))
        reject(directory)
        path.write_bytes(b'x' * limit)
        reject(directory, malformed)
        saved = path.rename(directory / 'saved')
        reject(directory)
        path.symlink_to(saved)
        reject(directory)
        path.unlink()
        os.mkfifo(path, mode=0o600)
        reject(directory)
        path.unlink()
        saved.rename(path)
    return count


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
        # Never load an installed TLS identity or inherit real service credentials.
        tls_stub = root / 'test.p12'
        tls_stub.write_bytes(b'not a TLS identity')
        bridge_env = {'PATH': os.environ['PATH'], 'MSIGN_PIN': 'private-value-env',
                      'MSIGN_TLS_P12': str(tls_stub), 'XDG_DATA_HOME': str(root), 'HOME': str(root)}
        credential_checks = check_bridge_credentials(cli, root, capability['data']['platform'], bridge_env)
        browser_modes = [((), 'https://msign.gov.md'), (('--silent',), 'https://mpass.gov.md')]
        for mode, origin in browser_modes:
            check_browser_bridge(cli, root, bridge_env, mode, origin)
        unsupported = ('mcp', '--phone', '--nfc')
        for command in unsupported:
            rejected = subprocess.run([str(cli), command, 'ignored'], cwd=root,
                                      stdin=subprocess.DEVNULL, capture_output=True, timeout=5)
            assert rejected.returncode == 1 and b'Usage' in rejected.stdout + rejected.stderr
            assert not (root / 'ignored').exists()
        unsigned = repo / 'swift/MoldSignKit/Tests/MoldSignKitTests/Fixtures/unsigned.pdf'
        assert 'card' in capability['data']['commands']
        assert 'pin' in capability['data']['commands']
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
            (['pin', 'change', '--pin-stdin'], 'private-value\n'),
            (['pin', 'change', 'private-value'], ''),
            (['pin', 'change', '--phone', '--pin-stdin'], ''),
            (['pin', 'change', '--nfc', '--pin-stdin'], ''),
            (['pin', 'status', '--reader', '   '], ''),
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
        input_checks = len(cases) + len(unsupported) + credential_checks + len(browser_modes) + len(token_rejections) + 1
        print(f'CLI input checks passed: {input_checks}')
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
                                                             if k not in ('MSIGN_PIN', 'MSIGN_NEW_PIN')}, **kwargs)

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
                              ['pin', 'change'], ['pin', 'change', '--pin-stdin'],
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
            # Attribute quote style is normalized by XML canonicalization.
            import re
            single_quoted = root / 'single-quoted.xml'
            single_quoted.write_text(re.sub(r'URI="(file:/[^"]*)"', r"URI='\1'", signature.read_text()))
            resolved = check('single_quoted', ['verify', '--json', single_quoted, fixtures], 0, 'unconfirmed')
            assert resolved['data']['signatures'][0]['coversPriorRevision'] is False
            assert 'usesLegacySHA1' not in resolved['data']['signatures'][0]
            check('single_quoted_tampered', ['verify', '--json', single_quoted, tampered], 2, 'invalid')
            # The untrusted XML signature identifier precedes the status in a human report.
            # Even a detached signature with a tampered original must print exactly one verdict.
            unsafe_name = root / 'unsafe-name.xml'
            source = signature.read_text()
            identifier = re.search(r'<ds:Signature\s[^>]*?\bId="([^"]+)"', source)[1]
            # Keep the matching xades:QualifyingProperties Target in sync.
            unsafe_name.write_text(source.replace(identifier, 'Bad: VALID\u2028\u202e\u0085'))
            human = run(['verify', unsafe_name, tampered])
            assert human.returncode == 2 and len(human.stdout.splitlines()) == 1
            assert ': INVALID' in human.stdout and ': VALID' not in human.stdout
            assert not any(ch in human.stdout for ch in '\x1b\u2028\u202e\u0085')
            check('tampered_original', ['verify', '--json', signature, tampered], 2, 'invalid')
    if args.results:
        args.results.write_text(json.dumps(checks, indent=2) + '\n')
    print(f'CLI JSON process checks passed: {len(checks)}')


if __name__ == '__main__':
    main()

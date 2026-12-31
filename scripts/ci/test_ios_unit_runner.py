"""Exercise the iOS unit runner's startup order and complete-result gates without Xcode."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
PHONE = '11111111-1111-1111-1111-111111111111'
TABLET = '22222222-2222-2222-2222-222222222222'


class IOSUnitRunnerTests(unittest.TestCase):
    def run_fixture(self, scenario='passed', family='iPad', booted=False):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            runner = root / 'apple/scripts/run-ios-unit-tests.sh'
            runner.parent.mkdir(parents=True)
            shutil.copyfile(ROOT / 'apple/scripts/run-ios-unit-tests.sh', runner)
            selector = root / 'scripts/ci/select_apple_ui_targets.py'
            selector.parent.mkdir(parents=True)
            selector.write_text(f'print("iPhone\\t{PHONE}\\niPad\\t{TABLET}")\n')
            binaries = root / 'bin'
            binaries.mkdir()
            fake = '''import json, os, pathlib, sys
tool, args = pathlib.Path(sys.argv[0]).name, sys.argv[1:]
with open(os.environ['CALL_LOG'], 'a') as log:
    log.write(json.dumps({'tool': tool, 'args': args}) + '\\n')
scenario = os.environ['SCENARIO']
if tool == 'xcodebuild':
    build = args[0] == 'build-for-testing'
    scheme = args[args.index('-scheme') + 1] if build else pathlib.Path(args[args.index('-xctestrun') + 1]).name.split('_')[0]
    name = 'core' if scheme == 'MoldSignKitTests' else 'app'
    if build and not (scenario == 'missing-test-run' and name == 'core'):
        products = pathlib.Path(args[args.index('-derivedDataPath') + 1]) / 'Build/Products'
        products.mkdir(parents=True, exist_ok=True)
        (products / (scheme + '_iphonesimulator27.1-arm64.xctestrun')).touch()
    if scenario == 'app-build-failure' and build and name == 'app':
        sys.exit('error: synthetic build failure')
    if scenario == 'app-test-failure' and not build and name == 'app':
        sys.exit('error: synthetic test process failure')
    pathlib.Path(args[args.index('-resultBundlePath') + 1]).mkdir()
elif args[:3] == ['simctl', 'list', 'devices']:
    state = 'Booted' if os.environ['BOOTED'] == 'yes' else 'Shutdown'
    print(json.dumps({'devices': {'runtime': [{'udid': value, 'state': state}
        for value in [os.environ['PHONE'], os.environ['TABLET']]]}}))
elif args[:3] == ['simctl', 'list', 'runtimes']:
    print('{}')
elif args[:2] == ['--sdk', 'iphonesimulator']:
    print('27.1')
elif args[:2] == ['simctl', 'bootstatus'] and scenario == 'boot-failure':
    sys.exit('synthetic boot failure')
elif args[:4] == ['xcresulttool', 'get', 'test-results', 'summary']:
    app = pathlib.Path(args[-1]).name == 'app.xcresult'
    if app and scenario == 'missing-result':
        sys.exit('synthetic incomplete result bundle')
    summary = {'result': 'Passed', 'passedTests': 7, 'failedTests': 0, 'skippedTests': 0}
    if app and scenario == 'failed-result':
        summary.update(result='Failed', failedTests=1)
    if app and scenario == 'all-skipped':
        summary.update(passedTests=0, skippedTests=7)
    print(json.dumps(summary))
'''
            for tool in ('xcodebuild', 'xcrun'):
                path = binaries / tool
                path.write_text(f'#!{sys.executable}\n' + fake)
                path.chmod(0o755)
            environment = {**os.environ, 'PATH': f'{binaries}:{os.environ["PATH"]}',
                           'CALL_LOG': str(root / 'calls.jsonl'), 'SCENARIO': scenario,
                           'BOOTED': 'yes' if booted else 'no', 'PHONE': PHONE, 'TABLET': TABLET}
            environment.pop('MSIGN_UNIT_DEVICE', None)
            result = subprocess.run(['bash', str(runner), family, str(root / 'out')],
                                    cwd=root, env=environment, capture_output=True, text=True, timeout=15)
            call_log = root / 'calls.jsonl'
            calls = [json.loads(line) for line in call_log.read_text().splitlines()] if call_log.exists() else []
            files = sorted(path.relative_to(root / 'out').as_posix()
                           for path in (root / 'out').glob('*'))
            return result, calls, files

    def test_both_families_compile_before_boot_and_run_all_schemes_serially(self):
        for family, device, other in [('iPhone', PHONE, TABLET), ('iPad', TABLET, PHONE)]:
            with self.subTest(family=family):
                result, calls, files = self.run_fixture(family=family)
                self.assertEqual(result.returncode, 0, result.stderr)
                builds = [i for i, call in enumerate(calls)
                          if call['tool'] == 'xcodebuild' and call['args'][0] == 'build-for-testing']
                tests = [i for i, call in enumerate(calls)
                         if call['tool'] == 'xcodebuild' and call['args'][0] == 'test-without-building']
                boot = next(i for i, call in enumerate(calls) if call['args'][:2] == ['simctl', 'boot'])
                ready = next(i for i, call in enumerate(calls) if call['args'][:2] == ['simctl', 'bootstatus'])
                self.assertEqual(len(builds), 2)
                self.assertEqual(len(tests), 2)
                self.assertLess(max(builds), boot)
                self.assertLess(boot, ready)
                self.assertLess(ready, min(tests))
                self.assertEqual([Path(calls[i]['args'][calls[i]['args'].index('-xctestrun') + 1]).name.split('_')[0]
                                  for i in tests], ['MoldSignKitTests', 'AppleAppPolicies-Package'])
                for index in builds:
                    args = calls[index]['args']
                    self.assertEqual(args[args.index('-destination') + 1], 'generic/platform=iOS Simulator')
                    self.assertTrue(any(arg.startswith('ARCHS=') for arg in args))
                for index in tests:
                    args = calls[index]['args']
                    self.assertEqual(args[args.index('-destination') + 1], 'id=' + device)
                    self.assertEqual(args[args.index('-parallel-testing-enabled') + 1], 'NO')
                    self.assertEqual(args[args.index('-collect-test-diagnostics') + 1], 'never')
                    self.assertNotIn('-only-testing', ' '.join(args))
                    self.assertNotIn('-scheme', args)
                self.assertIn({'tool': 'xcrun', 'args': ['simctl', 'shutdown', device]}, calls)
                self.assertFalse(any(call['args'][:3] == ['simctl', 'boot', other] for call in calls))
                for name in ('core-build.xcresult', 'app-build.xcresult', 'core.xcresult', 'app.xcresult',
                             'core-build.log', 'app-build.log', 'core.log', 'app.log', 'boot.log',
                             'devices.json', 'runtimes.json', 'targets.tsv'):
                    self.assertIn(name, files)
                self.assertIn('app: 7 passed, 0 skipped, 0 failed', result.stdout)

    def test_build_or_boot_failure_stops_before_any_test_without_retry(self):
        for scenario in ('app-build-failure', 'boot-failure'):
            with self.subTest(scenario=scenario):
                result, calls, _ = self.run_fixture(scenario=scenario)
                self.assertNotEqual(result.returncode, 0)
                self.assertFalse(any(call['tool'] == 'xcodebuild'
                                     and call['args'][0] == 'test-without-building' for call in calls))
                self.assertLessEqual(sum(call['args'][:2] == ['simctl', 'bootstatus'] for call in calls), 1)
                self.assertIn({'tool': 'xcrun', 'args': ['simctl', 'shutdown', TABLET]}, calls)

    def test_process_failure_incomplete_result_and_all_skips_cannot_pass(self):
        for scenario in ('app-test-failure', 'missing-result', 'failed-result', 'all-skipped'):
            with self.subTest(scenario=scenario):
                result, calls, _ = self.run_fixture(scenario=scenario)
                self.assertNotEqual(result.returncode, 0)
                self.assertNotIn('app tests completed', result.stdout)
                self.assertEqual(sum(call['tool'] == 'xcodebuild'
                                     and call['args'][0] == 'test-without-building' for call in calls), 2)
                self.assertIn({'tool': 'xcrun', 'args': ['simctl', 'shutdown', TABLET]}, calls)

    def test_a_missing_built_test_run_cannot_pass(self):
        result, calls, _ = self.run_fixture(scenario='missing-test-run')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('No single built core test run', result.stderr)
        self.assertFalse(any(call['tool'] == 'xcodebuild' and call['args'][0] == 'test-without-building' for call in calls))

    def test_a_previously_booted_simulator_is_checked_and_left_running(self):
        result, calls, _ = self.run_fixture(booted=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(any(call['args'][:3] == ['simctl', 'bootstatus', TABLET] for call in calls))
        self.assertFalse(any(call['args'][:2] in [['simctl', 'boot'], ['simctl', 'shutdown']] for call in calls))

    def test_invalid_family_is_refused_before_using_xcode(self):
        result, calls, _ = self.run_fixture(family='phone')
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(calls, [])

    def test_cold_boot_wait_has_a_fixed_three_minute_deadline(self):
        runner = (ROOT / 'apple/scripts/run-ios-unit-tests.sh').read_text()
        self.assertIn("['xcrun', 'simctl', 'bootstatus', sys.argv[1], '-b']", runner)
        self.assertIn('check=True, timeout=180', runner)


if __name__ == '__main__':
    unittest.main()

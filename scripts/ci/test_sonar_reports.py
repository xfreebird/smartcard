import io
import os
from contextlib import redirect_stdout
from pathlib import Path
import re
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import sonar_reports
from sonar_reports import COVERAGE, REPORTS, changed_since, names, reports_for, tree, workflow_text

ROOT = Path(__file__).resolve().parents[2]
EVERY = set(REPORTS)
FILES = {'website/src/pages/index.jsx': '1' * 40, 'docs/14-github-actions.md': '2' * 40,
         'swift/MoldSignKit/Sources/MoldSignKit/Card/AES.swift': '3' * 40, 'android/app/build.gradle.kts': '4' * 40,
         'windows/src/MoldSign.Core/Card.cs': '5' * 40, 'linux/Sources/MoldSignGnome/App.swift': '6' * 40,
         '.sonarcloud.properties': '7' * 40, 'localization/catalog.json': '8' * 40}


def differing(change):
    """The names that change when one file's contents change."""
    before, after = names(FILES), names(FILES | {change: 'f' * 40})
    return {name for name in before if before[name] != after[name]}


class ReportRoutingTests(unittest.TestCase):
    def test_website_and_documentation_measure_no_platform(self):
        for path in ('website/src/pages/index.jsx', 'website/static/img/landing/ios/ready-light.png',
                     'website/tests/landing.test.mjs', 'website/package-lock.json'):
            self.assertEqual(reports_for(path), {'website'}, path)
        for path in ('docs/14-github-actions.md', 'docs/user-guide/content/ios/sign.md', 'PLAN.md', 'AGENTS.md',
                     '.agents/skills/esemnbun-ci-automation/SKILL.md', 'android/README.md', 'scripts/docs/organize.py',
                     '.github/workflows/website.yml', '.github/workflows/ci.yml', '.sonarcloud.properties'):
            self.assertEqual(reports_for(path), set(), path)

    def test_a_platform_file_measures_the_reports_built_from_it(self):
        self.assertEqual(reports_for('android/app/src/main/kotlin/App.kt'), {'android'})
        self.assertEqual(reports_for('windows/src/MoldSign.Core/Card.cs'), {'windows'})
        for path in ('windows/legacy/App/Pages/SigningPage.cs', 'windows/legacy/Core/LegacySigningService.cs',
                     'windows/legacy/Cli/CliApp.cs', 'windows/legacy/FrameworkSmoke/Preview.cs',
                     'windows/legacy/Tests/LegacySigningTests.cs'):
            self.assertEqual(reports_for(path), {'windows'}, path)
        self.assertEqual(reports_for('linux/Sources/MoldSignGnome/App.swift'), {'linux'})
        self.assertEqual(reports_for('swift/MoldSignKit/Package.swift'), {'swift', 'linux'})
        for path in ('apple/Apps/iOS/MobileRootView.swift', 'apple/Apps/macOS/MoldSignMacApp.swift',
                     'apple/Apps/Shared/Model/AppModel.swift'):
            self.assertEqual(reports_for(path), {'swift'}, path)

    def test_shared_unknown_and_coverage_files_measure_every_report(self):
        for path in ('localization/catalog.json', 'spec/mcp.md', 'spec/vectors/card-crypto.json', 'new-folder/file',
                     '.github/workflows/sonar-coverage.yml', 'scripts/ci/sonar-lcov.py',
                     'scripts/ci/sonar-swift-coverage.sh', 'scripts/ci/test-apple-screens.sh', 'scripts/gradle-ci.sh'):
            self.assertEqual(reports_for(path), EVERY, path)
        # The script that names the reports measures nothing: a change renames only what its rules rename.
        for path in ('scripts/ci/sonar_reports.py', 'scripts/ci/test_sonar_reports.py', 'scripts/ci/select_jobs.py'):
            self.assertEqual(reports_for(path), set(), path)

    def test_a_workflow_change_renames_only_the_reports_it_measures(self):
        workflow = ('name: Coverage\non:\n  pull_request:\n\njobs:\n  select:\n    steps: [plan]\n  swift:\n    runs-on: mac\n'
                    '  android:\n    runs-on: linux\n  windows:\n    runs-on: windows-latest\n'
                    '  reports:\n    steps: [keep]\n  analyze:\n    steps: [scan]\n')
        files = FILES | {COVERAGE: 'a' * 40}

        def renamed(text):
            before, after = names(files, workflow), names(files | {COVERAGE: 'b' * 40}, text)
            return {name for name in before if before[name] != after[name]}

        # Selecting, keeping and analyzing store reports; they measure none.
        for job in ('    steps: [plan]', '    steps: [keep]', '    steps: [scan]'):
            self.assertEqual(renamed(workflow.replace(job, job + '\n    timeout-minutes: 5')), {'analysis'}, job)
        self.assertEqual(renamed(workflow.replace('runs-on: linux', 'runs-on: ubuntu-24.04')), {'android', 'analysis'})
        self.assertEqual(renamed(workflow.replace('runs-on: mac', 'runs-on: xcode-27')), {'swift', 'analysis'})
        self.assertEqual(renamed(workflow.replace('runs-on: windows-latest', 'runs-on: windows-2022')), {'windows', 'analysis'})
        self.assertEqual(renamed(workflow.replace('name: Coverage', 'name: Sonar')), EVERY | {'analysis'})
        self.assertEqual(renamed(workflow + '  website:\n    runs-on: linux\n'), {'website', 'analysis'})
        # Without the text, any change to the file renames every report.
        self.assertEqual(renamed(None), EVERY | {'analysis'})
        self.assertEqual(names(files)['swift'], names(files, '')['swift'])

    def test_the_workflow_is_read_from_the_named_revision(self):
        calls = []
        self.assertEqual(workflow_text('HEAD^1', lambda command, **_: calls.append(command) or b'name: Coverage\n'), 'name: Coverage\n')
        self.assertEqual(calls, [['git', 'show', 'HEAD^1:.github/workflows/sonar-coverage.yml']])

        def missing(*_, **__):
            raise subprocess.CalledProcessError(128, 'git')
        self.assertIsNone(workflow_text('HEAD', missing))
        self.assertIsNone(workflow_text('HEAD', lambda *_, **__: b'\xff\xfe'))

    def test_a_report_is_renamed_only_by_its_own_files(self):
        self.assertEqual(differing('website/src/pages/index.jsx'), {'website', 'analysis'})
        self.assertEqual(differing('docs/14-github-actions.md'), set())
        self.assertEqual(differing('docs/new-page.md'), set())
        self.assertEqual(differing('.sonarcloud.properties'), {'analysis'})
        self.assertEqual(differing('android/app/build.gradle.kts'), {'android', 'analysis'})
        self.assertEqual(differing('swift/MoldSignKit/Sources/MoldSignKit/Card/AES.swift'), {'swift', 'linux', 'analysis'})
        self.assertEqual(differing('localization/catalog.json'), EVERY | {'analysis'})
        # A new or renamed file counts like a changed one.
        self.assertEqual(differing('windows/src/MoldSign.Core/New.cs'), {'windows', 'analysis'})
        self.assertEqual(differing('windows/legacy/App/Pages/SigningPage.cs'), {'windows', 'analysis'})
        moved = {('website/src/pages/home.jsx' if path == 'website/src/pages/index.jsx' else path): blob
                 for path, blob in FILES.items()}
        self.assertNotEqual(names(moved)['website'], names(FILES)['website'])
        self.assertEqual(names(moved)['swift'], names(FILES)['swift'])

    def test_names_are_cache_keys_that_do_not_depend_on_file_order(self):
        named = names(FILES)
        self.assertEqual(set(named), EVERY | {'analysis'})
        for name, key in named.items():
            self.assertRegex(key, rf'^sonar-report-{name}-[0-9a-f]{{32}}$')
        self.assertEqual(names(dict(reversed(FILES.items()))), named)
        with patch.object(sonar_reports, 'FORMAT', sonar_reports.FORMAT + 1):
            self.assertTrue(all(names(FILES)[name] != named[name] for name in named))


class RevisionTests(unittest.TestCase):
    def test_tree_reads_every_path_whatever_it_contains(self):
        listing = (b'100644 blob ' + b'a' * 40 + b'\twebsite/a b.jsx\0'
                   b'100755 blob ' + b'b' * 40 + b'\tdocs/tab\there\nline.md\0'
                   b'160000 commit ' + b'c' * 40 + b'\tmodule\0')
        calls = []
        files = tree('HEAD', lambda command, **_: calls.append(command) or listing)
        self.assertEqual(files, {'website/a b.jsx': 'a' * 40, 'docs/tab\there\nline.md': 'b' * 40, 'module': 'c' * 40})
        # Without --full-tree a run from a subfolder would name the reports after that folder alone.
        self.assertEqual(calls, [['git', 'ls-tree', '-r', '-z', '--full-tree', 'HEAD']])

    def test_only_a_target_with_the_same_analyzed_files_counts_as_unchanged(self):
        listing = lambda files: b''.join(f'100644 blob {blob}\t{path}\0'.encode() for path, blob in files.items())
        current = names(FILES)
        self.assertTrue(changed_since('', current))
        self.assertFalse(changed_since('HEAD^1', current, lambda *_, **__: listing(FILES)))
        self.assertFalse(changed_since('HEAD^1', current, lambda *_, **__: listing(FILES | {'docs/other.md': 'd' * 40})))
        self.assertTrue(changed_since('HEAD^1', current, lambda *_, **__: listing(FILES | {'website/a.jsx': 'd' * 40})))

        def missing(*_, **__):
            raise subprocess.CalledProcessError(128, 'git')
        self.assertTrue(changed_since('HEAD^1', current, missing))
        self.assertTrue(changed_since('HEAD^1', current, lambda *_, **__: b'unreadable\0'))

    def test_command_names_a_real_checkout_from_any_folder(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch)
            git = lambda *arguments: subprocess.check_output(
                ['git', '-c', 'user.name=Test', '-c', 'user.email=test@example.invalid', '-c', 'commit.gpgsign=false',
                 *arguments], cwd=root, stderr=subprocess.DEVNULL)
            git('init', '-q')
            for path, text in {'website/src/a.jsx': 'a', 'docs/guide.md': 'a', 'android/app/A.kt': 'a'}.items():
                (root / path).parent.mkdir(parents=True, exist_ok=True)
                (root / path).write_text(text)
            git('add', '.')
            git('commit', '-q', '-m', 'first')
            (root / 'docs/guide.md').write_text('b')
            git('commit', '-q', '-am', 'documentation')
            (root / 'website/src/a.jsx').write_text('b')
            git('commit', '-q', '-am', 'website')

            def run(*arguments):
                output, printed = root / 'output', io.StringIO()
                output.unlink(missing_ok=True)
                here = os.getcwd()
                os.chdir(root / 'website/src')
                try:
                    with patch('sys.argv', ['sonar_reports.py', '--output', str(output), *arguments]), redirect_stdout(printed):
                        sonar_reports.main()
                finally:
                    os.chdir(here)
                self.assertEqual(printed.getvalue(), output.read_text())
                return dict(line.split('=', 1) for line in output.read_text().splitlines())

            website = run('--base', 'HEAD^1')
            self.assertEqual(set(website), {f'{name}_key' for name in REPORTS} | {'changed'})
            self.assertEqual(website['changed'], 'true')
            documentation = run('--revision', 'HEAD~1', '--base', 'HEAD~2')
            self.assertEqual(documentation['changed'], 'false')
            first = run('--revision', 'HEAD~2', '--base', '')
            self.assertEqual(first['changed'], 'true')
            self.assertEqual({name for name in REPORTS if website[f'{name}_key'] != documentation[f'{name}_key']}, {'website'})
            self.assertEqual({key: value for key, value in documentation.items() if key != 'changed'},
                             {key: value for key, value in first.items() if key != 'changed'})


class WorkflowTests(unittest.TestCase):
    def setUp(self):
        text = (ROOT / '.github/workflows/sonar-coverage.yml').read_text()
        self.jobs = {name: body for name, body in re.findall(r'(?ms)^  ([a-z-]+):\n(.*?)(?=^  [a-z-]+:\n|\Z)',
                                                             text.split('\njobs:\n', 1)[1])}

    def test_each_report_is_measured_only_when_its_files_changed(self):
        self.assertEqual(set(self.jobs), {'select', *REPORTS, 'reports', 'analyze'})
        for name in REPORTS:
            self.assertIn(f"    needs: select\n    if: needs.select.outputs.{name} == 'true'\n", self.jobs[name], name)
            self.assertIn(f'          name: sonar-{name}\n', self.jobs[name], name)
            # A measuring job runs on macOS, Windows or in a container: it never writes the kept report itself.
            self.assertNotIn('sonar-reports', self.jobs[name], name)
        select = self.jobs['select']
        self.assertIn("BASE: ${{ github.event_name == 'pull_request' && 'HEAD^1' || '' }}", select)
        self.assertIn('fetch-depth: 2', select)
        self.assertIn('python3 scripts/ci/sonar_reports.py --base "$BASE"', select)
        self.assertIn('"$GITHUB_EVENT_NAME" == pull_request && "$CHANGED" == false', select)
        self.assertIn('"$GITHUB_EVENT_NAME" == workflow_dispatch || " $FOUND " != *" $report=true "*', select)
        for name in REPORTS:
            self.assertIn(f'            {name}=${{{{ steps.{name}.outputs.cache-hit }}}}\n', select)
        self.assertIn(f'for report in {" ".join(REPORTS)}; do', select)

    def test_reports_are_looked_for_kept_and_taken_under_one_name_and_path(self):
        uses = lambda job, action: re.findall(
            rf'uses: actions/cache/{action}@[0-9a-f]{{40}} # v[0-9.]+\n        with:\n((?:          .+\n)+)', self.jobs[job])
        for job, action, output, extra in [('select', 'restore', 'steps.reports.outputs.{}_key', 'lookup-only: true'),
                                           ('reports', 'save', 'needs.select.outputs.{}-key', None),
                                           ('analyze', 'restore', 'needs.select.outputs.{}-key', 'fail-on-cache-miss: true')]:
            expected = []
            for name in REPORTS:
                lines = [f'path: sonar-reports/sonar-{name}', 'key: ${{ ' + output.format(name) + ' }}']
                expected.append(''.join(f'          {line}\n' for line in lines + ([extra] if extra else [])))
            self.assertEqual(uses(job, action), expected, job)
        for name in REPORTS:
            self.assertIn(f"      {name}-key: ${{{{ steps.reports.outputs.{name}_key }}}}\n", self.jobs['select'])
            self.assertIn(f"        if: needs.select.outputs.{name} == 'true'\n        uses: actions/cache/save@",
                          self.jobs['reports'])
        # A cache is found again only on the system that wrote it with the same path.
        for job in ('reports', 'analyze'):
            self.assertIn('    runs-on: ubuntu-24.04\n', self.jobs[job])
        self.assertIn('    runs-on: ubuntu-latest\n', self.jobs['select'])

    def test_skipped_reports_do_not_skip_the_analysis(self):
        measuring = ', '.join(REPORTS)
        proceed = "!contains(needs.*.result, 'failure') && !contains(needs.*.result, 'cancelled') }}"
        self.assertIn(f"    needs: [select, {measuring}]\n", self.jobs['reports'])
        self.assertIn("    if: ${{ !cancelled() && needs.select.outputs.measured == 'true' && " + proceed, self.jobs['reports'])
        self.assertIn(f"    needs: [select, {measuring}, reports]\n", self.jobs['analyze'])
        self.assertIn("    if: ${{ !cancelled() && needs.select.outputs.scan == 'true' && " + proceed, self.jobs['analyze'])
        analyze = self.jobs['analyze']
        order = [analyze.index(step) for step in ('actions/checkout@', 'fail-on-cache-miss: true',
                                                  'mv sonar-reports/*/* "$RUNNER_TEMP/coverage/"', 'rm -r sonar-reports',
                                                  'sonar-windows-coverage.py', 'dotnet-sonarscanner" begin')]
        self.assertEqual(order, sorted(order))
        self.assertNotIn('download-artifact', analyze)
        # Only whole reports are kept: every file of a measured report is checked and sorted into its folder first.
        # The artifacts are unpacked into one folder: a folder per artifact is left out when only one was measured.
        reports = self.jobs['reports']
        self.assertIn('          pattern: sonar-*\n          path: sonar-artifacts\n', reports)
        self.assertIn('          merge-multiple: true\n', reports)
        self.assertIn('test -s "sonar-artifacts/$file" ||', reports)
        self.assertIn('mv "sonar-artifacts/$file" "sonar-reports/sonar-$report/$file"', reports)
        self.assertLess(reports.index('sorted windows windows.xml windows-source-root.txt'), reports.index('actions/cache/save@'))
        for line in ('sorted swift apple.xml core.xml', 'sorted android android-core.xml android-transport.xml android-app.xml',
                     'sorted website website.lcov', 'sorted linux linux.xml'):
            self.assertIn(f'          [[ "${line.split()[1].upper()}" != true ]] || {line}\n', reports)

    def test_windows_report_measures_legacy_framework_and_indexes_production_projects(self):
        windows = self.jobs['windows']
        self.assertIn('runs-on: windows-2022', windows)
        self.assertIn('dotnet-coverage --version 18.12.0', windows)
        for invocation in ('dotnet test windows/MoldSign.Portable.slnf',
                           'dotnet test windows/legacy/Tests -c Debug -f net10.0',
                           "foreach ($arch in 'x86', 'x64')", "foreach ($project in 'FrameworkSmoke', 'Cli')",
                           "'\" --preview'", "'\" help'", '& $collector merge @inputs -f xml -o $report'):
            self.assertIn(invocation, windows)
        for setting, value in (('EnableDynamicManagedInstrumentation', 'True'),
                               ('EnableStaticManagedInstrumentation', 'False'),
                               ('UseVerifiableInstrumentation', 'True'),
                               ('EnableDynamicNativeInstrumentation', 'False'),
                               ('EnableStaticNativeInstrumentation', 'False')):
            self.assertIn(f'<{setting}>{value}</{setting}>', windows)
        self.assertIn('Synthetic coverage run did not complete', windows)
        self.assertIn("@('windows/legacy/App/Preview')", windows)
        self.assertIn("@('windows/legacy/Core', 'windows/legacy/Cli')", windows)
        self.assertIn('no executed source under $SourceRoot', windows)
        self.assertIn('timeout-minutes: 25', windows)
        self.assertIn("$source.GetAttribute('id')", windows)
        self.assertIn("@source_id='$id'", windows)
        self.assertIn('name: windows-coverage-evidence-', windows)
        self.assertNotIn('secrets.', windows)
        analyze = self.jobs['analyze']
        for project in ('App', 'Cli'):
            self.assertIn(f'dotnet build windows/legacy/{project} -f net461 --no-incremental', analyze)
        self.assertNotIn('dotnet build windows/legacy/FrameworkSmoke', analyze)
        self.assertNotIn('dotnet build windows/legacy/Tests', analyze)

if __name__ == '__main__':
    unittest.main()

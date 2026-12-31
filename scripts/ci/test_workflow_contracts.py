"""Detect credential-documentation drift and CI privilege regressions without reading secret values."""
from pathlib import Path
import re
import subprocess
import textwrap
import unittest
import xml.etree.ElementTree as ET

ROOT=Path(__file__).resolve().parents[2]


class WorkflowContracts(unittest.TestCase):
    def test_all_referenced_distribution_secrets_are_documented(self):
        names=set()
        for path in (ROOT/'.github/workflows').glob('*.yml'):
            names.update(re.findall(r'secrets\.([A-Z][A-Z0-9_]*)',path.read_text()))
        guide=(ROOT/'docs/14-github-actions.md').read_text()
        self.assertGreater(len(names),15)
        for name in names:self.assertIn('`'+name+'`',guide,name)

    def test_validation_has_no_distribution_secrets_or_write_permission(self):
        ci=(ROOT/'.github/workflows/ci.yml').read_text()
        self.assertNotIn('secrets.',ci)
        self.assertNotIn('contents: write',ci)
        self.assertNotIn('pull_request_target',ci)
        self.assertIn('name: CI result',ci)

    def test_counter_callers_keep_shared_serialization(self):
        for name in ['android-build.yml','release.yml']:
            text=(ROOT/'.github/workflows'/name).read_text()
            self.assertIn('group: android-play-version-code',text)
            self.assertIn('bash scripts/ci/reserve-android-version.sh',text)
        publish=(ROOT/'.github/workflows/android-play-publish.yml').read_text()
        self.assertIn('group: android-play-version-code',publish)
        self.assertNotIn('cancel-in-progress: true',publish)

    def test_store_operations_are_explicit_and_serialized(self):
        flows=ROOT/'.github/workflows'
        review=(flows/'apple-app-review.yml').read_text()
        self.assertIn('options: [status, prepare, submit]\n        default: status',review)
        self.assertIn('group: apple-store-${{ matrix.platform }}',review)
        self.assertIn('group: apple-store-${{ matrix.platform }}',(flows/'apple-testflight.yml').read_text())
        self.assertNotRegex(review,r'(?m)^\s+\w+: write$')
        self.assertNotIn('cancel-in-progress: true',review)
        play=(flows/'android-play-publish.yml').read_text()
        self.assertIn('options: [artifact_only, closed_testing, production]\n        default: artifact_only',play)
        self.assertIn("if os.environ['OPERATION']=='production' or expected:",play)

    def test_release_reserves_its_tag_before_building(self):
        release=(ROOT/'.github/workflows/release.yml').read_text()
        jobs=release.split('\njobs:\n',1)[1]
        self.assertTrue(jobs.startswith('  tag:\n'))
        for job in ['macos','ios','android','linux','flatpak','windows']:
            header=jobs.split(f'\n  {job}:\n',1)[1].split('\n    steps:',1)[0]
            self.assertIn('    needs: tag\n',header,job)
        publish=jobs.split('\n  release:\n',1)[1]
        self.assertIn("needs.tag.result == 'success'",publish)
        self.assertIn('TAG: ${{ needs.tag.outputs.tag }}',publish)
        self.assertNotIn('git/refs',publish)

    def test_release_can_hold_assets_for_local_signing(self):
        release = (ROOT / '.github/workflows/release.yml').read_text()
        dispatch, jobs = release.split('\njobs:\n', 1)
        hold = dispatch.split('      hold_publication:\n', 1)[1].split('      tag:', 1)[0]
        self.assertIn('type: boolean', hold)
        self.assertIn('default: false', hold)
        builds, publish = jobs.split('\n  release:\n', 1)
        self.assertNotIn('hold_publication', builds)
        self.assertIn("needs.tag.result == 'success' && !inputs.hold_publication", publish.split('    steps:')[0])

    def test_held_release_does_not_republish_the_previous_cli(self):
        flows = ROOT / '.github/workflows'
        packages = (flows / 'cli-packages.yml').read_text()
        select = packages.split('      - name: Select complete stable release', 1)[1]
        self.assertIn('RELEASE_RUN: ${{ github.event.workflow_run.id }}', select)
        guard = textwrap.dedent(select.split('        run: |\n', 1)[1].split('          gh api "repos/$GITHUB_REPOSITORY/releases/latest"', 1)[0])
        job_name = (flows / 'release.yml').read_text().split('\n  release:\n', 1)[1].split('    name: ', 1)[1].splitlines()[0]
        self.assertIn(f'.name == "{job_name}"', guard)
        for run, status, expected in [('42', 'skipped', 'ready=false'), ('42', 'success', 'latest'), ('', '', 'latest')]:
            with self.subTest(run=run, status=status):
                script = 'set -eu\nGITHUB_OUTPUT=/dev/stdout\nGITHUB_REPOSITORY=owner/app\nRELEASE_RUN=$1\nresult=$2\ngh() { echo "$result"; }\n'
                output = subprocess.check_output(['bash', '-c', script + guard + 'echo latest', 'test', run, status], text=True)
                self.assertEqual(expected, output.splitlines()[0])

    def test_windows_checksum_file_keeps_unix_line_endings(self):
        packages=(ROOT/'.github/workflows/cli-packages.yml').read_text()
        self.assertIn("open('SHA256SUMS.txt','w',newline='\\n')",packages)

    def test_branch_pushes_only_validate_or_deploy_documentation(self):
        for path in (ROOT/'.github/workflows').glob('*.yml'):
            text = path.read_text()
            triggers = text.split('\non:\n', 1)[1].split('\npermissions:', 1)[0]
            if path.name not in ('ci.yml', 'website.yml', 'release.yml', 'sonar-coverage.yml'):
                self.assertNotRegex(triggers, r'(?m)^  push:', path.name)
            if path.name == 'sonar-coverage.yml':
                self.assertIn('branches: [main]', triggers)
                self.assertNotIn('pull_request_target:', triggers)
                self.assertNotRegex(text, r'(?m)^\s+\w+: write$')
                self.assertEqual(set(re.findall(r'secrets\.([A-Z][A-Z0-9_]*)', text)), {'SONAR_TOKEN'})
            if path.name == 'release.yml':
                push = triggers.split('  push:', 1)[1].split('  workflow_dispatch:', 1)[0]
                self.assertIn('tags: ["v*"]', push)
                self.assertNotIn('branches:', push)
            if '  workflow_run:' in triggers:
                self.assertIn('workflows: [', triggers)
                # Only explicit Release/feed completion can chain delivery workflows; new download counts rebuild the website.
                sources = re.search(r'workflows: \[([^\]]+)\]', triggers).group(1)
                allowed = {'Release', 'CLI package repositories'} | ({'Download statistics'} if path.name == 'website.yml' else set())
                self.assertTrue(set(s.strip() for s in sources.split(',')) <= allowed, path.name)

    def test_download_counts_are_read_only_questions_published_on_their_own_branch(self):
        flows = ROOT/'.github/workflows'
        counts = (flows/'download-stats.yml').read_text()
        triggers = counts.split('\non:\n', 1)[1].split('\npermissions:', 1)[0]
        self.assertEqual(re.findall(r'(?m)^  (\w+):', triggers), ['workflow_dispatch', 'schedule'])
        self.assertIn("    - cron: '41 3 */3 * *'", triggers)
        self.assertIn('\npermissions:\n  contents: read\nconcurrency:\n  group: download-statistics\n  cancel-in-progress: false\n', counts)
        # One job-scoped write permission, for the stats branch, and only on main.
        self.assertEqual(re.findall(r'(?m)^\s+(\w+): write$', counts), ['contents'])
        self.assertIn("    if: github.ref == 'refs/heads/main'\n", counts)
        self.assertIn('persist-credentials: false', counts)
        self.assertIn('--only-binary=:all: --require-hashes -r scripts/requirements/store-publish.txt', counts)
        self.assertLess(counts.index('-p test_download_stats.py'), counts.index('download_stats.py collect --publish'))
        self.assertEqual(set(re.findall(r'secrets\.([A-Z][A-Z0-9_]*)', counts)), {
            'ASC_KEY_ID', 'ASC_ISSUER_ID', 'ASC_KEY_P8', 'ASC_VENDOR_NUMBER', 'MSSTORE_TENANT_ID', 'MSSTORE_CLIENT_ID',
            'MSSTORE_CLIENT_SECRET', 'HUAWEI_APPGALLERY_SERVICE_ACCOUNT_JSON', 'GOOGLE_PLAY_SERVICE_ACCOUNT_JSON'})
        # The collector asks and never changes a store: no publisher, upload or submission is called.
        source = (ROOT/'scripts/download_stats.py').read_text()
        for forbidden in ('PlayAPI', 'Gallery(', 'api.call(', '.put(', '.delete(', "'DELETE'", "'PUT'"):
            self.assertNotIn(forbidden, source, forbidden)
        website = (flows/'website.yml').read_text()
        self.assertIn('    workflows: [Release, CLI package repositories, Download statistics]\n', website)
        step = website.split('      - name: Take the download counts\n', 1)[1].split('\n      - ', 1)[0]
        self.assertIn("        if: github.event_name != 'pull_request'\n", step)
        self.assertIn('contents/downloads.json?ref=stats', step)
        self.assertIn('python3 scripts/download_stats.py site "$counts" website/src/data/download-stats.json', step)
        self.assertLess(website.index('Take the download counts'), website.index('      - run: npm run build\n'))
        # The repository's own data file holds the starting counts in the shape the collector checks.
        import json
        start = json.loads((ROOT/'website/src/data/download-stats.json').read_text())
        self.assertEqual(set(start), {'asOf', 'platforms'})
        self.assertRegex(start['asOf'], r'^\d{4}-\d{2}-\d{2}$')
        self.assertEqual(set(start['platforms']), {'ios', 'android', 'macos', 'windows', 'linux'})
        self.assertTrue(all(type(count) is int and count > 0 for count in start['platforms'].values()))

    def test_android_jobs_take_robolectric_from_the_cache_before_gradle(self):
        # Maven Central rate-limits the 151 MB framework jar from CI addresses; Gradle must find it cached.
        for name, job in [('ci.yml', '\n  android:\n'), ('sonar-coverage.yml', '\n  android:\n')]:
            text = (ROOT/'.github/workflows'/name).read_text().split(job, 1)[1]
            order = [text.index(step) for step in ['robolectric-cache.sh outputs', 'ROBOLECTRIC_LOCAL_REPOSITORY=',
                                                   'actions/cache/restore@', 'robolectric-cache.sh seed',
                                                   'actions/cache/save@', 'gradle-ci.sh']]
            self.assertEqual(order, sorted(order), name)
            self.assertIn('>> "$GITHUB_ENV"', text.split('ROBOLECTRIC_LOCAL_REPOSITORY=', 1)[1].split('\n', 1)[0], name)
            # The seed step also checks a restored jar's SHA-256, so it runs on cache hits too.
            seed = text.split('robolectric-cache.sh seed', 1)[0].rsplit('- name:', 1)[1]
            self.assertNotIn('if:', seed, name)
        settings = (ROOT/'android/settings.gradle.kts').read_text()
        local = settings.split('environmentVariable("ROBOLECTRIC_LOCAL_REPOSITORY")', 1)[1].split('google()', 1)[0]
        self.assertIn('exclusiveContent', local)
        self.assertIn('includeModule("org.robolectric", "android-all-instrumented")', local)

    def test_android_jobs_read_maven_central_through_the_mirror_with_a_gradle_cache(self):
        # Maven Central answers CI's shared addresses with HTTP 429; every Android job uses the mirror and the cache.
        mirror = 'MAVEN_CENTRAL_MIRROR: https://maven-central.storage-download.googleapis.com/maven2'
        for name, job in [('ci.yml', 'android'), ('sonar-coverage.yml', 'android'),
                          ('android-runtime.yml', 'x86-64')]:
            body = (ROOT/'.github/workflows'/name).read_text().split(f'\n  {job}:\n', 1)[1]
            body = re.split(r'\n  [a-z][a-z0-9-]*:\n', body, maxsplit=1)[0]
            self.assertIn(mirror, body.split('steps:', 1)[0], name)
            self.assertIn('cache: gradle', body, name)
        settings = (ROOT/'android/settings.gradle.kts').read_text()
        plugins, dependencies = settings.split('dependencyResolutionManagement', 1)
        for block in (plugins, dependencies):
            self.assertLess(block.index('MAVEN_CENTRAL_MIRROR'), block.index('mavenCentral()'))
            # Code scanning builds the project by itself and cannot set the variable: a GitHub runner gets the mirror anyway.
            self.assertLess(block.index('"GITHUB_ACTIONS"'), block.index('mavenCentral()'))
            self.assertIn('"https://maven-central.storage-download.googleapis.com/maven2"', block)

    def test_huawei_gets_only_the_separate_browser_enabled_appgallery_edition(self):
        flows = ROOT/'.github/workflows'
        package = (ROOT/'scripts/package-android.sh').read_text()
        self.assertIn('-PappGallery=true :app:assembleRelease', package)
        # Each edition is checked before anything is signed.
        for check in ('--expect standard "$APK_IN"', '--expect standard "$AAB_IN"', '--expect appgallery "$GALLERY_IN"'):
            self.assertLess(package.index('android_edition.py" ' + check), package.index('apksigner" sign'), check)
        for name in ['android-build.yml', 'release.yml']:
            text = (flows/name).read_text()
            self.assertIn('          name: esemnbun-android-appgallery\n', text, name)
            self.assertIn('            dist/android/appgallery/*.apk\n            dist/android/appgallery/optimization/\n', text, name)
            # The standard artifact keeps its two packages; a glob never reaches into the AppGallery folder.
            self.assertIn('            dist/android/*.apk\n            dist/android/*.aab\n', text, name)
        # The public release never carries the AppGallery edition.
        self.assertIn("find artifacts -type f -not -path 'artifacts/esemnbun-android-appgallery/*' \\(",
                      (flows/'release.yml').read_text())
        huawei = (flows/'huawei-appgallery.yml').read_text()
        self.assertIn('gh run download "$SOURCE_RUN" --name esemnbun-android-appgallery --dir', huawei)
        self.assertNotIn('--name esemnbun-android --dir', huawei)
        self.assertIn('python3 scripts/android_edition.py --expect appgallery "${apks[0]}"', huawei)
        self.assertLess(huawei.index('android_edition.py --expect appgallery'), huawei.index('python scripts/appgallery.py --apk'))
        self.assertIn('gh run download "$SOURCE_RUN" --name esemnbun-android --dir',
                      (flows/'android-play-publish.yml').read_text())
        ci = (flows/'ci.yml').read_text()
        gallery_step = ci.split('-PappGallery=true :app:testDebugUnitTest', 1)[1].split(':app:assembleRelease', 1)[0]
        for check in ('ui.BrowserAndLayoutUiTest', 'ui.DesktopLoginUiTest', 'infrastructure.DesktopLoginPolicyTest'):
            self.assertIn(f"--tests 'md.moldsign.app.{check}'", gallery_step)
        for edition, package in (('standard', 'outputs/apk/release/app-release-unsigned.apk'),
                                 ('standard', 'outputs/bundle/release/app-release.aab'),
                                 ('appgallery', 'appgallery/outputs/apk/release/app-release-unsigned.apk')):
            self.assertIn(f'python3 scripts/android_edition.py --expect {edition} android/app/build/{package}\n', ci)
        gradle = (ROOT/'android/app/build.gradle.kts').read_text()
        self.assertRegex(gradle, r'(?m)^\s*implementation\(libs\.androidx\.webkit\)')
        self.assertIn('getByName("main").kotlin.srcDir("src/embeddedBrowser/kotlin")', gradle)
        self.assertNotIn('src/externalBrowser', gradle)
        self.assertIn('if (appGallery) "src/appgallery/assets" else "src/standard/assets"', gradle)
        for edition in ('standard', 'appgallery'):
            marker = ROOT / 'android/app/src' / edition / 'assets/esemnbun-edition.txt'
            self.assertEqual(marker.read_bytes(), (edition + '\n').encode('ascii'))
        upload = huawei.index('python scripts/appgallery.py --apk')
        for gate in ('/apksigner" verify', '"$package" == md.esemnbun.app', '"$version_code" =~ ^[1-9][0-9]*$'):
            self.assertLess(huawei.index(gate), upload)

    def test_sonar_analyzes_only_shipped_runtime_code(self):
        settings = dict(line.split('=', 1) for line in (ROOT/'.sonarcloud.properties').read_text().splitlines()
                        if line.startswith('sonar.'))
        runtime = ('swift/MoldSignKit/Sources/', 'apple/Apps/', 'apple/Helpers/', 'apple/ShareExtension/',
                   'apple/WidgetExtension/', 'linux/Sources/', 'android/core/src/main/', 'android/transport-usb/src/main/',
                   'android/app/src/main/', 'android/app/src/embeddedBrowser/',
                   'android/app/src/release/', 'windows/src/', 'windows/legacy/App/',
                   'windows/legacy/Core/', 'windows/legacy/Cli/', 'website/src/')
        inclusions = settings['sonar.inclusions'].split(',')
        self.assertEqual(sorted(entry.removesuffix('**') for entry in inclusions), sorted(runtime))
        for entry in inclusions:
            self.assertTrue((ROOT/entry.removesuffix('/**')).is_dir(), entry)
        # The .NET scanner can only include Swift and Kotlin roots MSBuild passes to it.
        targets = (ROOT/'windows/Directory.Build.targets').read_text()
        for entry in runtime:
            if entry.startswith(('apple/', 'android/')):
                root = 'android/*/src/main/' if entry.endswith('/src/main/') else entry
                suffix = 'swift' if entry.startswith('apple/') else 'kt'
                self.assertIn(f'$(MoldSignRepoRoot)/{root}**/*.{suffix}', targets)
        self.assertEqual(settings['sonar.test.exclusions'], '**/*')
        self.assertNotIn('sonar.tests', settings)
        workflow = (ROOT/'.github/workflows/sonar-coverage.yml').read_text()
        self.assertIn("grep -E '^sonar\\.(inclusions|exclusions|coverage\\.exclusions|test\\.exclusions|sourceEncoding)='"
                      " .sonarcloud.properties", workflow)
        # Files left out of coverage are still analyzed, and each one exists.
        for entry in settings['sonar.coverage.exclusions'].split(','):
            self.assertTrue((ROOT/entry).is_file(), entry)
            self.assertTrue(any(entry.startswith(path.removesuffix('**')) for path in inclusions), entry)
            self.assertFalse(entry.startswith('windows/legacy/'), entry)
        for folder in ('Tests', 'FrameworkSmoke', 'Installer'):
            self.assertNotIn(f'windows/legacy/{folder}/**', inclusions)
        # Only runtime code is measured: no automation coverage report, website coverage of its pages only.
        self.assertNotIn('python.coverage', workflow)
        self.assertNotIn("--test-coverage-include='website/scripts", workflow)

    def test_android_debug_coverage_cannot_match_release_only_sources(self):
        # JaCoCo identifies Kotlin files by package and basename, without the source set.
        def source_keys(variant):
            keys = set()
            for path in (ROOT/'android/app/src'/variant).rglob('*.kt'):
                package = re.search(r'(?m)^\s*package\s+([\w.]+)', path.read_text())
                keys.add((package[1] if package else '', path.name))
            return keys

        self.assertFalse(source_keys('debug') & source_keys('release'))

    def test_every_native_job_runs_mock_ui_and_remains_required(self):
        ci = (ROOT/'.github/workflows/ci.yml').read_text()
        commands = {
            'apple-apps': 'test-apple-ui.sh macos',
            'ios-app': 'test-apple-ui.sh ios',
            'linux': 'linux/scripts/test-ui-journeys.py',
            'android': 'android/scripts/test-journeys.sh',
            'windows': 'windows/scripts/test-mock-workflows.ps1',
        }
        aggregate = ci.split('\n  result:', 1)[1]
        for job, command in commands.items():
            body = ci.split(f'\n  {job}:', 1)[1]
            body = re.split(r'\n  [a-z][a-z-]*:', body, maxsplit=1)[0]
            self.assertIn(command, body, job)
            self.assertNotIn('continue-on-error:', body, job)
            if job in ('apple-apps', 'ios-app'):
                step = body.split(command, 1)[0].rsplit('\n      - ', 1)[1]
                condition = "if: vars.APPLE_UI_TESTS == 'true'"
                if job == 'ios-app':
                    condition += " && vars.IOS_UI_TESTS != 'false'"
                else:
                    self.assertNotIn("IOS_UI_TESTS", body)
                self.assertIn(condition, step, job)
            self.assertIn('if: always()', body, job)
            self.assertIn(job, re.search(r'needs: \[([^\]]+)\]', aggregate).group(1))
        self.assertIn('windows/scripts/test-verification-journeys.ps1', ci)
        self.assertNotIn('reserve-android-version', ci)
        self.assertNotIn('fastlane', ci)
        self.assertNotIn('gh release', ci)

    def test_lifecycle_suites_remain_in_commit_ci(self):
        ci = (ROOT / '.github/workflows/ci.yml').read_text()
        for script in ('test-first-launch.ps1', 'test-demo-mode.ps1', 'test-browser-bookmarks.ps1',
                       'test-card-page-scroll.ps1', 'test-pin-change.ps1', 'test-insertion-helper.ps1'):
            self.assertIn(script, ci)
        self.assertRegex(ci, r'windows/scripts/test-browser-bookmarks\.ps1[^\n]+-WebView')
        apple = (ROOT / 'apple/scripts/run-mock-ui-tests.sh').read_text()
        for suite in ('CardCarouselUITests', 'DemoModeUITests', 'ProtectionFlowUITests', 'DocumentsUITests', 'FloatingActionUITests'):
            self.assertIn(suite, apple)

    def test_codeql_can_build_the_probe_with_its_shared_debug_scheme(self):
        probe = ROOT / 'probes/ios-certificate'
        workspace = ET.parse(probe / 'CertificateProbe.xcworkspace/contents.xcworkspacedata')
        self.assertIsNotNone(workspace.find("FileRef[@location='group:CertificateProbe.xcodeproj']"))
        project = probe / 'CertificateProbe.xcodeproj'
        scheme = ET.parse(project / 'xcshareddata/xcschemes/CertificateProbe.xcscheme')
        self.assertIsNotNone(scheme.find(".//BuildActionEntry/BuildableReference[@BlueprintName='CertificateProbe']"))
        self.assertIsNotNone(scheme.find("LaunchAction[@buildConfiguration='Debug']"))
        # A successful Xcode build replaces CodeQL's previous SwiftPM fallback.
        for config in (probe / 'project.yml', project / 'project.pbxproj'):
            self.assertIn('swift build --package-path', config.read_text())
            self.assertIn('$SRCROOT/../../apple', config.read_text())

    def test_ios_runs_after_macos_without_requiring_macos_success(self):
        ci = (ROOT / '.github/workflows/ci.yml').read_text()
        ios = ci.split('\n  ios-app:', 1)[1].split('\n  linux:', 1)[0]
        self.assertIn('needs: [changes, apple-apps]', ios)
        self.assertIn("!cancelled() && needs.changes.result == 'success'", ios)
        self.assertNotIn("needs.apple-apps.result == 'success'", ios)

    def test_ios_budget_limits_preserve_failure_evidence(self):
        ci = (ROOT / '.github/workflows/ci.yml').read_text()
        ios = ci.split('\n  ios-app:', 1)[1].split('\n  linux:', 1)[0]
        self.assertIn('\n    timeout-minutes: 90\n', ios)
        self.assertIn('family: [iPhone, iPad]', ios)
        self.assertIn('\n      max-parallel: 2\n', ios)
        self.assertIn('fail-fast: false', ios)
        self.assertIn('"${{ matrix.family }}"', ios)
        self.assertIn('name: ios-ui-${{ matrix.family }}-${{ github.sha }}', ios)
        limits = {'Require iPhone Duo SDK': 2, 'Build iOS and share extension': 5,
                  'Swift core and app policy unit tests on the simulator': 40,
                  'Prepare the UI test harness and fixtures': 5, 'Native iOS mock UI journeys': 60, 'iOS UI evidence': 3}
        for name, expected in limits.items():
            step = ios.split(f'- name: {name}\n', 1)[1].split('\n      - ', 1)[0]
            limit = int(re.search(r'timeout-minutes: (\d+)', step).group(1))
            self.assertEqual(limit, expected, name)
        build = ios.split('- name: Prepare the UI test harness and fixtures', 1)[1].split('- name: Native iOS mock UI journeys', 1)[0]
        self.assertIn('prepare-ios-ui-resources.sh', build)
        gate = "vars.APPLE_UI_TESTS == 'true' && vars.IOS_UI_TESTS != 'false'"
        self.assertIn('if: ' + gate, build)
        self.assertIn(gate, ios.split('steps:', 1)[0])
        self.assertEqual(ios.count('vars.IOS_UI_TESTS'), 3)
        self.assertIn('MSIGN_UI_RESOURCES_DIR=', ios)
        # Unit tests run on the iPhone even while the UI journeys are paused; the iPad job builds the app.
        unit = ios.split('- name: Swift core and app policy unit tests on the simulator\n', 1)[1].split('\n      - ', 1)[0]
        self.assertEqual(re.findall(r'if: (.*)', unit), ["matrix.family == 'iPhone'"])
        self.assertNotIn('if:', ios.split('- name: Build iOS and share extension', 1)[1].split('\n      - ', 1)[0])
        self.assertIn('run-ios-unit-tests.sh "${{ matrix.family }}"', unit)
        evidence = ios.split('- name: iOS UI evidence', 1)[1]
        self.assertIn('if: always()\n', evidence)
        self.assertIn('ios-unit/*.xcresult', evidence)
        self.assertIn('ios-unit/*.log', evidence)
        self.assertIn('ios-unit/*.json', evidence)
        self.assertIn('ios-unit/*.tsv', evidence)
        self.assertIn('actions/upload-artifact@', evidence)

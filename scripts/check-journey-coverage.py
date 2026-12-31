#!/usr/bin/env python3
"""Check traceability only. This never runs or certifies application tests."""
import argparse
import json
from pathlib import Path
import re


JOB_PLATFORMS = {'apple-apps': 'macos', 'swift-macos': 'macos', 'ios-app': 'ios',
                 'android': 'android', 'windows': 'windows', 'linux': 'linux'}
MATRIX_JOBS = {"matrix.family == 'iPhone'", "matrix.family == 'iPad'"}


def check_steps(root, steps):
    """Match the named CI step, its condition and its invocation, without installing a YAML parser."""
    workflow = (root / '.github/workflows/ci.yml').read_text()
    # ci.yml uses two spaces for job keys and six for steps. Keep a step's command scoped to
    # that block, so an unrelated invocation (or commented-out command) cannot satisfy it.
    jobs = dict(re.findall(r'^  ([\w-]+): *\n(.*?)(?=^  [\w-]+:|\Z)', workflow, re.M | re.S))
    for name, step in steps.items():
        job = step['job']
        assert job in JOB_PLATFORMS and job in jobs, f'Missing CI job {job}'
        blocks = re.split(r'^      - ', jobs[job], flags=re.M)[1:]
        matches = [b for b in blocks if b.splitlines()[0] == f'name: {name}']
        assert len(matches) == 1, f'Expected one CI step {job} / {name}'
        block = matches[0]
        condition = re.search(r'^        if: (.+)$', block, re.M)
        assert (condition[1] if condition else None) == step.get('if'), f'Changed CI condition: {name}'
        # Includes the emulator action's with.script block as well as ordinary run steps.
        lines = block.splitlines()
        commands = []
        for i, line in enumerate(lines):
            if line.lstrip().startswith(('run: ', 'script: ')):
                commands.append(line.split(': ', 1)[1])
                indent = len(line) - len(line.lstrip())
                for following in lines[i + 1:]:
                    if following.strip() and len(following) - len(following.lstrip()) <= indent:
                        break
                    commands.append(following)
        assert step['command'] and any(step['command'] in line.split('#', 1)[0] for line in commands), \
            f'Missing CI invocation in {name}: {step["command"]}'


def check_suites(root, suites, steps):
    check_steps(root, steps)
    # The Apple batch and Android instrumentation launchers contain more tests than they select.
    ios = (root / 'apple/scripts/run-ios-ui-batch.sh').read_text()
    ios_selection = re.search(r"^export MSIGN_UI_TEST_SUITES='([^']+)'", ios, re.M)
    mac = (root / 'apple/scripts/run-mock-ui-tests.sh').read_text()
    mac_selection = re.findall(r'^(?:if .*?== macos .*?then )?suites\+?=\(([^)]*)\)', mac, re.M)
    android = (root / 'android/scripts/test-journeys.sh').read_text()
    phases = re.search(r'^for phase in ([^;]+); do', android, re.M)
    for name, suite in suites.items():
        path = root / suite['path']
        assert path.exists(), f'Missing suite {name}: {suite["path"]}'
        selected = suite['workflow_steps']
        if suite['execution'] == 'manual':
            assert not selected and suite.get('boundary'), f'Unclear manual suite: {name}'
            continue
        assert selected and set(selected) <= steps.keys(), f'Unknown or missing CI step for {name}'
        platforms = {JOB_PLATFORMS[steps[label]['job']] for label in selected}
        assert platforms == set(suite['platforms']), f'CI platform mismatch: {name}'
        # Choosing the matrix job still runs the step in every CI run. Any other condition can pause it.
        conditions = [steps[label]['if'] for label in selected if 'if' in steps[label]]
        conditional = any(condition not in MATRIX_JOBS for condition in conditions)
        assert suite['execution'] == ('conditional-ci' if conditional else 'ci'), f'CI selection mismatch: {name}'
        if path.parent.name == 'InteractionUITests':
            if 'ios' in platforms:
                assert ios_selection and path.stem in ios_selection[1].split(), f'iOS batch omits {name}'
            if 'macos' in platforms:
                assert path.stem in ' '.join(mac_selection).split(), f'macOS batch omits {name}'
        if 'phase' in suite:
            assert phases and suite['phase'] in phases[1].split(), f'Android runner omits {name}'
            entry = path.with_name('FileProtectionInstrumentation.kt').read_text()
            assert f'suite == "{suite["phase"]}" -> {path.stem}(' in entry, f'Android dispatch mismatch: {name}'
        if path.suffix == '.ps1':
            assert any(suite['path'] in steps[key]['command'] for key in selected), f'Wrong Windows script: {name}'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--require-full-automation', action='store_true',
                        help='Fail if any applicable platform lacks complete automatic journey coverage.')
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    catalog = json.loads((root / 'tests/journeys/catalog.json').read_text())
    source = (root / catalog['source']).read_text()
    documented = set(re.findall(r'^\| ([GMADLC]\d{2}) \|', source, re.M))
    ids = [row['id'] for row in catalog['journeys']]
    assert len(ids) == len(set(ids)), 'Duplicate journey IDs'
    assert documented <= set(ids), f'Missing documented journeys: {documented - set(ids)}'
    assert set(ids) - documented == {'P01', 'P02', 'P03'}, 'Unexpected supplemental IDs'
    suites = catalog['suites']
    check_suites(root, suites, catalog['workflow_steps'])
    scenario_ids = set()
    for scenario in catalog.get('mock_scenarios', []):
        assert scenario['id'] not in scenario_ids, 'Duplicate mock scenario'
        scenario_ids.add(scenario['id'])
        assert scenario['assertions'], scenario['id']
        supported = set()
        for suite in scenario['suites']:
            assert suite in suites, (scenario['id'], suite)
            if suites[suite]['execution'] != 'manual':
                supported.update(suites[suite]['platforms'])
        assert set(scenario['platforms']) <= supported, scenario['id']
    incomplete = []
    for row in catalog['journeys']:
        assert row['acceptance'] and row['edge_cases'] and row['runtime_check'], row['id']
        assert row['coverage'] in {'partial', 'runtime-required', 'automated'}, row['id']
        platforms = set(row['platforms'])
        covered = set()
        for name in row['suites']:
            assert name in suites, (row['id'], name)
            applicable = platforms & set(suites[name]['platforms'])
            assert applicable, f'{name} does not apply to {row["id"]}'
            if suites[name]['execution'] != 'manual':
                covered.update(applicable)
        if covered != platforms or row['coverage'] != 'automated':
            incomplete.append(row['id'])
    print(f'{len(documented)} documented journeys + 3 current protection journeys mapped.')
    print(f'{len(catalog["workflow_steps"])} CI step references checked. Apple UI steps require APPLE_UI_TESTS. IOS_UI_TESTS=false pauses the mobile journeys.')
    print(f'{len(scenario_ids)} mock scenario groups mapped across their native suites.')
    print(f'{len(incomplete)} journeys have partial automation or native runtime requirements. No tests executed.')
    if args.require_full_automation and incomplete:
        raise SystemExit('Full automation gate not met: ' + ', '.join(incomplete))


if __name__ == '__main__':
    main()

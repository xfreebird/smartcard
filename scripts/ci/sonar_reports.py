#!/usr/bin/env python3
"""Name each Sonar coverage report after the files it is measured from.

The coverage workflow keeps every report in the Actions cache under this name. A report measured from
one set of files is the report for the same files in any later run, so a platform is built and measured
again only when one of its files changed: a website or documentation change builds no native platform.
Which files count for a platform comes from the CI routing in select_jobs.py, so a path that routing
does not know counts for every report.
"""
import argparse
import hashlib
import os
import subprocess

from select_jobs import JOBS, WORKFLOW, select, workflow_sections

# Each report and the CI jobs whose files it is measured from.
REPORTS = {'swift': ('swift', 'macos', 'ios'), 'android': ('android',), 'website': (),
           'linux': ('linux',), 'windows': ('windows',)}
# The measuring tools count for every report. So does the coverage workflow when its text cannot be read;
# otherwise a report is renamed only by the workflow's header and by the job that measures it (see `names`).
COVERAGE = '.github/workflows/sonar-coverage.yml'
EVERY_REPORT = (COVERAGE, 'scripts/ci/sonar-')
WEBSITE = ('website/',)
# Read by the scanner and by no report: a change is analyzed although every report stays the same.
SCOPE = ('.sonarcloud.properties',)
# Raise to measure every report again when a report changes for a reason that is not a file named here.
FORMAT = 1


def reports_for(path):
    """The reports a file is measured into."""
    if path.startswith(EVERY_REPORT):
        return set(REPORTS)
    if path == WORKFLOW:
        return set()  # The CI workflow measures no coverage.
    jobs = {job for job, selected in select([path]).items() if selected}
    reports = {name for name, needed in REPORTS.items() if jobs.intersection(needed)}
    # The website tests also read shared files (the catalog, the MCP contract), which run every CI job.
    if path.startswith(WEBSITE) or jobs == set(JOBS):
        reports.add('website')
    return reports


def tree(revision, git=subprocess.check_output):
    """Every tracked file of a revision with the id of its contents."""
    files = {}
    for entry in git(['git', 'ls-tree', '-r', '-z', '--full-tree', revision], stderr=subprocess.DEVNULL).split(b'\0'):
        if entry:
            details, path = entry.split(b'\t', 1)
            files[path.decode('utf-8', errors='replace')] = details.split()[2].decode()
    return files


def workflow_text(revision, git=subprocess.check_output):
    """The coverage workflow of a revision, or None when it cannot be read."""
    try:
        return git(['git', 'show', f'{revision}:{COVERAGE}'], stderr=subprocess.DEVNULL).decode('utf-8')
    except (subprocess.CalledProcessError, OSError, UnicodeDecodeError):
        return None


def names(files, workflow=None):
    """The cache name of each report, and under `analysis` one name for everything the scanner reads.

    `workflow` is the coverage workflow's text. With it, a change to the jobs that select, keep or analyze
    renames no report: nothing is measured again to change how reports are stored.
    """
    digests = {name: hashlib.sha256(f'{FORMAT}\n'.encode()) for name in (*REPORTS, 'analysis')}
    sections = workflow_sections(workflow) if workflow else None
    for path in sorted(files):
        line = f'{path}\0{files[path]}\n'.encode()
        if path == COVERAGE and sections:
            for name in REPORTS:
                job = hashlib.sha256((sections[''] + sections.get(name, '')).encode()).hexdigest()
                digests[name].update(f'{path}\0{job}\n'.encode())
            digests['analysis'].update(line)
            continue
        measured = reports_for(path)
        for name in measured:
            digests[name].update(line)
        if measured or path in SCOPE:
            digests['analysis'].update(line)
    return {name: f'sonar-report-{name}-{digest.hexdigest()[:32]}' for name, digest in digests.items()}


def changed_since(base, current, git=subprocess.check_output):
    """Whether anything the scanner reads differs from the pull request's target. Unknown history counts as changed."""
    if not base:
        return True
    try:
        return names(tree(base, git), workflow_text(base, git))['analysis'] != current['analysis']
    except (subprocess.CalledProcessError, OSError, ValueError, IndexError):
        return True


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--revision', default='HEAD')
    parser.add_argument('--base', default='', help="a pull request's target; without it every run is analyzed")
    parser.add_argument('--output', default=os.environ.get('GITHUB_OUTPUT'))
    args = parser.parse_args()
    current = names(tree(args.revision), workflow_text(args.revision))
    changed = changed_since(args.base, current)
    lines = ''.join(f'{name}_key={current[name]}\n' for name in REPORTS) + f'changed={str(changed).lower()}\n'
    if args.output:
        with open(args.output, 'a') as output:
            output.write(lines)
    print(lines, end='')


if __name__ == '__main__':
    main()

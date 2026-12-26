#!/usr/bin/env python3
"""Count downloads per platform across the GitHub releases and the app stores, for the website.

Every source reports totals only: no person, device or address. A run asks each source, keeps what it
learned in a state file and writes the counts the website shows.

  GitHub releases   the download count of every installer and CLI archive; a deleted file keeps its last count
  App Store         first-time downloads from the daily sales reports, iOS and Mac
  Microsoft Store   acquisitions
  AppGallery        new downloads
  Google Play       user installs from the monthly install reports

A platform is published only when every source it has in SOURCES has a count: a count that leaves a
store out would be read as the whole. A source that cannot be asked yet starts from the count in
BASELINE. A source that fails keeps its last count, and a count never goes down. Package managers
(APT, RPM, Homebrew, Scoop, Arch) are not counted.

  download_stats.py collect --publish       ask the sources, keep state.json and downloads.json on the stats branch
  download_stats.py collect                 the same with local files, for a look before publishing
  download_stats.py site <counts> <file>    check published counts and write them into the website's data file
"""
import argparse
from collections import Counter
import csv
from datetime import date, datetime, timedelta, timezone
import gzip
import io
import json
import os
from pathlib import Path
import re
import sys
import urllib.parse

from app_store_submit import API as ASC_API, APPS as APPLE_APPS, ASC, credentials as apple_credentials
from play_publish import PACKAGE as PLAY_PACKAGE

REPOSITORY = 'xfreebird/smartcard'
BRANCH = 'stats'
GITHUB = 'https://api.github.com'
# The month of the first store release. No source is asked about an earlier day.
START = date(2026, 11, 1)
PLATFORMS = ('ios', 'android', 'macos', 'windows', 'linux')
# The sources a platform is downloaded from. Its count is published when all of them have answered.
SOURCES = {'ios': ('apple',), 'android': ('github', 'google', 'huawei'), 'macos': ('github', 'apple'),
           'windows': ('github', 'microsoft'), 'linux': ('github',)}
# Apple's product types for a first download of an app: iPhone, universal, iPad, Mac. Updates and
# downloads again on another device have other types and are not counted.
FIRST_DOWNLOAD = {'1', '1F', '1T', 'F1'}
MICROSOFT_APP = '9PDPR6RNT42S'
MICROSOFT_ANALYTICS = 'https://manage.devcenter.microsoft.com'
HUAWEI_REPORT = 'https://connect-api.cloud.huawei.com/api/report/distribution-operation-quality/v1/appDownloadExport/'
# Google's bucket for the developer account's reports, as the Play Console's own download links name it.
PLAY_BUCKET = 'pubsite_prod_8344963402071617946'
PLAY_COLUMN = 'Daily User Installs'
# Where a source starts while it cannot be asked. Google Play: the installs its public store page reported on
# 24 December 2026; the install reports replace it once Google lets the service account read them.
BASELINE = {'google': {'asOf': '2026-12-24', 'counts': {'android': 217}}}
# A combined compatibility archive is one release download, regardless of its two MSI payloads.
LEGACY_WINDOWS_ZIP = re.compile(r'esemnbun-windows7(?:-8-8\.1)?-\d+\.\d+\.\d+\.zip')


def huawei_token(account):
    from appgallery import token  # Needs requests and cryptography, which the website build does not install.
    return token(account)


class SourceError(Exception):
    """A source that did not answer. The text is shown in the run's summary: status codes and fixed words only."""


def platform_of(name):
    """The OS family of a download event. Both Windows editions share the historic Windows total."""
    name = name.lower()
    if name.endswith('.apk'):
        return 'android'
    if name.endswith('.dmg') or ('-macos-' in name and name.endswith('.tar.gz')):
        return 'macos'
    if (name.endswith(('.msi', '.msix', '.msixbundle', '.nupkg'))
            or ('-windows-' in name and name.endswith('.zip')) or LEGACY_WINDOWS_ZIP.fullmatch(name)):
        return 'windows'
    if name.endswith(('.deb', '.rpm', '.flatpak', '.appimage')) or ('-linux-' in name and name.endswith('.tar.gz')):
        return 'linux'
    return None


def github(releases, state):
    """Downloads of every release file, counting a file that was deleted since with its last known count."""
    assets = state.setdefault('assets', {})
    for release in releases:
        for asset in release.get('assets', []):
            if platform_of(asset['name']):
                known = assets.get(str(asset['id']), {}).get('count', 0)
                assets[str(asset['id'])] = {'name': asset['name'], 'count': max(int(asset['download_count']), known)}
    counts = Counter({platform: 0 for platform in PLATFORMS if 'github' in SOURCES[platform]})
    for asset in assets.values():
        counts[platform_of(asset['name'])] += asset['count']
    return dict(counts)


def github_releases(session):
    releases, page = [], 1
    while True:
        reply = session.get(f'{GITHUB}/repos/{REPOSITORY}/releases', params={'per_page': 100, 'page': page}, timeout=60)
        if not reply.ok:
            raise SourceError(f'HTTP {reply.status_code}')
        batch = reply.json()
        releases += batch
        if len(batch) < 100:
            return releases
        page += 1


def apple_units(report):
    """First downloads per platform in one sales report, tab-separated as Apple sends it."""
    platforms = {identifier: platform for platform, (identifier, _) in APPLE_APPS.items()}
    counts = Counter()
    for row in csv.DictReader(io.StringIO(report), delimiter='\t'):
        platform = platforms.get((row.get('Apple Identifier') or '').strip())
        if platform and (row.get('Product Type Identifier') or '').strip() in FIRST_DOWNLOAD:
            counts[platform] += int(float(row['Units']))
    return counts


def apple(day_report, state, today):
    """Adds every finished day since the last one counted. `day_report` returns None for a day not published yet."""
    day = date.fromisoformat(state['through']) + timedelta(days=1) if state.get('through') else START
    # Apple publishes a day region by region during the next one: two days back is complete everywhere.
    while day <= today - timedelta(days=2):
        report = day_report(day)
        if report is None:
            if day > today - timedelta(days=7):
                break
            report = ''  # A report still missing after a week will not come: the day counts as empty.
        for platform, units in apple_units(report).items():
            state[platform] = state.get(platform, 0) + units
        state['through'] = day.isoformat()
        day += timedelta(days=1)
    return {platform: state.get(platform, 0) for platform in APPLE_APPS}


def apple_day(session, vendor, day):
    """One day's sales report; '' for a day without downloads and None for a day Apple has not published."""
    reply = session.get(ASC_API + '/v1/salesReports', params={
        'filter[frequency]': 'DAILY', 'filter[reportDate]': day.isoformat(), 'filter[reportSubType]': 'SUMMARY',
        'filter[reportType]': 'SALES', 'filter[vendorNumber]': vendor, 'filter[version]': '1_0'},
        headers={'Accept': 'application/a-gzip, application/json'}, timeout=60)
    if reply.status_code == 404:
        try:
            detail = str(reply.json()['errors'][0].get('detail', '')).lower()
        except (ValueError, KeyError, IndexError, TypeError, AttributeError):
            detail = ''
        return '' if 'no sales' in detail else None
    if not reply.ok:
        raise SourceError(f'HTTP {reply.status_code}')
    return gzip.decompress(reply.content).decode('utf-8')


def microsoft(session, account, today):
    reply = session.post(f"https://login.microsoftonline.com/{account['tenant']}/oauth2/token", data={
        'grant_type': 'client_credentials', 'client_id': account['client'], 'client_secret': account['secret'],
        'resource': MICROSOFT_ANALYTICS}, timeout=40)
    if not reply.ok:
        raise SourceError(f'sign-in HTTP {reply.status_code}')
    reply = session.get(MICROSOFT_ANALYTICS + '/v1.0/my/analytics/appacquisitions',
                        headers={'Authorization': 'Bearer ' + reply.json()['access_token']},
                        params={'applicationId': MICROSOFT_APP, 'startDate': START.isoformat(),
                                'endDate': today.isoformat(), 'groupby': 'date', 'top': 10000}, timeout=90)
    if not reply.ok:
        raise SourceError(f'HTTP {reply.status_code}')
    answer = reply.json()
    if answer.get('@nextLink'):
        raise SourceError('more rows than one page')
    return {'windows': sum(int(row.get('acquisitionQuantity') or 0) for row in answer.get('Value', []))}


def huawei(session, account, today):
    from appgallery import APP_ID
    headers, total, start = {'Authorization': 'Bearer ' + huawei_token(account)}, 0, START
    while start <= today:
        end = min(start + timedelta(days=89), today)  # AppGallery exports a limited range at a time.
        reply = session.get(HUAWEI_REPORT + APP_ID, headers=headers, params={
            'language': 'en-US', 'startTime': start.strftime('%Y%m%d'), 'endTime': end.strftime('%Y%m%d')}, timeout=60)
        if not reply.ok:
            raise SourceError(f'HTTP {reply.status_code}')
        answer = reply.json()
        result = answer.get('ret') or {}
        result = json.loads(result) if isinstance(result, str) else result
        if str(result.get('code')) != '0':
            raise SourceError('report refused')
        location = answer.get('fileURL')
        if location:
            if not str(location).startswith('https://'):
                raise SourceError('report is not an HTTPS address')
            export = session.get(location, timeout=60)
            if not export.ok:
                raise SourceError(f'report HTTP {export.status_code}')
            rows = csv.DictReader(io.StringIO(export.content.decode('utf-8-sig')))
            total += sum(int(row.get('New downloads') or 0) for row in rows)
        start = end + timedelta(days=1)
    return {'android': total}


def google(session, account, today, now=None):
    import jwt
    now = int(datetime.now(timezone.utc).timestamp()) if now is None else now
    assertion = jwt.encode({'iss': account['client_email'], 'scope': 'https://www.googleapis.com/auth/devstorage.read_only',
                            'aud': 'https://oauth2.googleapis.com/token', 'iat': now, 'exp': now + 3000},
                           account['private_key'], algorithm='RS256')
    reply = session.post('https://oauth2.googleapis.com/token', data={
        'grant_type': 'urn:ietf:params:oauth:grant-type:jwt-bearer', 'assertion': assertion}, timeout=40)
    if not reply.ok:
        raise SourceError(f'sign-in HTTP {reply.status_code}')
    headers, total, found, month = {'Authorization': 'Bearer ' + reply.json()['access_token']}, 0, False, START
    while month <= today:
        name = f'stats/installs/installs_{PLAY_PACKAGE}_{month:%Y%m}_overview.csv'
        reply = session.get(f'https://storage.googleapis.com/storage/v1/b/{PLAY_BUCKET}/o/' + urllib.parse.quote(name, safe=''),
                            params={'alt': 'media'}, headers=headers, timeout=60)
        if reply.ok:
            rows = csv.DictReader(io.StringIO(reply.content.decode('utf-16')))
            total += sum(int(row.get(PLAY_COLUMN) or 0) for row in rows)
            found = True
        elif reply.status_code != 404:  # Google posts a month's report some days into the month.
            raise SourceError(f'HTTP {reply.status_code}')
        month = (month.replace(day=28) + timedelta(days=4)).replace(day=1)
    if not found:
        raise SourceError('no install report')
    return {'android': total}


def collect(state, today, sources):
    """Asks every source and keeps its counts. Returns why each failed source failed."""
    known, failed = state.setdefault('sources', {}), {}
    for name, start in BASELINE.items():
        known.setdefault(name, {'asOf': start['asOf'], 'counts': dict(start['counts']), 'baseline': True})
    for name, read in sources.items():
        try:
            counts = read()
        except SourceError as error:
            failed[name] = str(error)
            continue
        except Exception as error:  # Any other fault: its text can carry addresses or account names.
            failed[name] = type(error).__name__
            continue
        previous = known.get(name, {}).get('counts', {})
        known[name] = {'asOf': today.isoformat(),
                       'counts': {platform: max(int(count), previous.get(platform, 0)) for platform, count in counts.items()}}
    return failed


def published(state, today):
    """What the website shows: the platforms whose every source has answered."""
    known, platforms = state.get('sources', {}), {}
    for platform in PLATFORMS:
        if all(source in known for source in SOURCES[platform]):
            count = sum(known[source]['counts'].get(platform, 0) for source in SOURCES[platform])
            if count > 0:
                platforms[platform] = count
    return {'asOf': today.isoformat(), 'platforms': platforms}


def check(data):
    """Refuses anything but a date and positive counts for known platforms."""
    if not isinstance(data, dict) or set(data) != {'asOf', 'platforms'} or not isinstance(data['platforms'], dict):
        raise ValueError('The download counts need exactly "asOf" and "platforms".')
    if data['asOf'] is not None:
        if not isinstance(data['asOf'], str):
            raise ValueError('"asOf" is not a date.')
        date.fromisoformat(data['asOf'])
    for platform, count in data['platforms'].items():
        if platform not in PLATFORMS or type(count) is not int or count <= 0:
            raise ValueError('A download count is not a positive number for a known platform.')
    return data


class Branch:
    """The stats branch: two files and nothing else, each run one commit."""

    def __init__(self, session, repository=REPOSITORY, branch=BRANCH):
        self.session, self.root, self.branch = session, f'{GITHUB}/repos/{repository}', branch

    def call(self, method, path, body=None, **options):
        reply = self.session.request(method, self.root + path, json=body, timeout=60, **options)
        if reply.status_code == 404 and method == 'GET':
            return None
        if not reply.ok:
            raise SourceError(f'GitHub HTTP {reply.status_code}')
        return reply

    def read(self, path):
        reply = self.call('GET', f'/contents/{path}', params={'ref': self.branch},
                          headers={'Accept': 'application/vnd.github.raw+json'})
        return None if reply is None else reply.text

    def write(self, files, message):
        head = self.call('GET', f'/git/ref/heads/{self.branch}')
        tree = self.call('POST', '/git/trees', {'tree': [
            {'path': path, 'mode': '100644', 'type': 'blob', 'content': text} for path, text in sorted(files.items())]}).json()['sha']
        parents = [head.json()['object']['sha']] if head is not None else []
        commit = self.call('POST', '/git/commits', {'message': message, 'tree': tree, 'parents': parents}).json()['sha']
        if head is None:
            self.call('POST', '/git/refs', {'ref': f'refs/heads/{self.branch}', 'sha': commit})
        else:
            self.call('PATCH', f'/git/refs/heads/{self.branch}', {'sha': commit})


def github_session(environ):
    import requests
    session = requests.Session()
    session.headers.update({'Accept': 'application/vnd.github+json', 'X-GitHub-Api-Version': '2022-11-28'})
    token = environ.get('GH_TOKEN') or environ.get('GITHUB_TOKEN')
    if token:
        session.headers['Authorization'] = 'Bearer ' + token
    return session


def configured(environ, *names):
    values = [environ.get(name) for name in names]
    if not all(values):
        raise SourceError('not configured')
    return values


def readers(state, today, environ, hub):
    """One function per source. Credentials are read when the source is asked, so a missing one fails that source alone."""
    import requests

    def from_apple():
        vendor, = configured(environ, 'ASC_VENDOR_NUMBER')
        try:
            session = ASC(*apple_credentials()).session
        except ValueError:
            raise SourceError('not configured') from None
        return apple(lambda day: apple_day(session, vendor, day), state.setdefault('apple', {}), today)

    def from_microsoft():
        tenant, client, secret = configured(environ, 'MSSTORE_TENANT_ID', 'MSSTORE_CLIENT_ID', 'MSSTORE_CLIENT_SECRET')
        return microsoft(requests.Session(), {'tenant': tenant, 'client': client, 'secret': secret}, today)

    def from_huawei():
        account, = configured(environ, 'HUAWEI_APPGALLERY_SERVICE_ACCOUNT_JSON')
        return huawei(requests.Session(), json.loads(account), today)

    def from_google():
        account, = configured(environ, 'GOOGLE_PLAY_SERVICE_ACCOUNT_JSON')
        return google(requests.Session(), json.loads(account), today)

    return {'github': lambda: github(github_releases(hub), state.setdefault('github', {})), 'apple': from_apple,
            'microsoft': from_microsoft, 'huawei': from_huawei, 'google': from_google}


def report(state, failed, result):
    lines = ['## Download counts', '', '| Source | Counted | State |', '| --- | --- | --- |']
    for name in ('github', 'apple', 'microsoft', 'huawei', 'google'):
        counts = state.get('sources', {}).get(name, {}).get('counts', {})
        counted = ', '.join(f'{platform} {count}' for platform, count in sorted(counts.items())) or 'nothing yet'
        if state.get('sources', {}).get(name, {}).get('baseline'):
            counted += ' (starting value)'
        lines.append(f'| {name} | {counted} | {"failed: " + failed[name] if name in failed else "answered"} |')
    shown = ', '.join(f'{platform} {count}' for platform, count in result['platforms'].items()) or 'nothing'
    hidden = ', '.join(platform for platform in PLATFORMS if platform not in result['platforms'])
    lines += ['', f'Published for {result["asOf"]}: {shown}.'] + ([f'Not published until every source has a count: {hidden}.'] if hidden else [])
    return '\n'.join(lines) + '\n'


def run_collect(args, environ, today):
    hub = github_session(environ)
    branch = Branch(hub) if args.publish else None
    text = branch.read('state.json') if branch else (args.state.read_text() if args.state.exists() else None)
    state = json.loads(text) if text else {'version': 1}
    before = {name for name, source in state.get('sources', {}).items() if not source.get('baseline')}
    failed = collect(state, today, readers(state, today, environ, hub))
    result = check(published(state, today))
    files = {'state.json': json.dumps(state, indent=1, sort_keys=True) + '\n', 'downloads.json': json.dumps(result) + '\n',
             'README.md': 'Download counts for the website, written by the Download statistics workflow '
                          '(`scripts/download_stats.py` on `main`). Do not edit by hand.\n'}
    if branch:
        branch.write(files, f'Download counts for {today.isoformat()}')
    else:
        args.state.write_text(files['state.json'])
        args.output.write_text(files['downloads.json'])
    summary = report(state, failed, result)
    print(summary, end='')
    if environ.get('GITHUB_STEP_SUMMARY'):
        with open(environ['GITHUB_STEP_SUMMARY'], 'a') as output:
            output.write(summary)
    # A source that answered before and fails now needs a look; one still on its starting value is a known gap.
    broken = sorted(name for name in failed if name in before or name == 'github')
    for name in sorted(failed):
        print(f'::{"error" if name in broken else "warning"}::{name} did not answer: {failed[name]}')
    return 1 if broken else 0


def run_site(args):
    """The website build downloads the published counts itself: this only lets checked counts through."""
    args.destination.write_text(json.dumps(check(json.loads(args.counts.read_text()))) + '\n')
    print(f'Download counts written to {args.destination}.')
    return 0


def main(arguments=None, environ=os.environ, today=None):
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    commands = parser.add_subparsers(dest='command', required=True)
    collecting = commands.add_parser('collect')
    collecting.add_argument('--publish', action='store_true', help='keep the state and the counts on the stats branch')
    collecting.add_argument('--state', type=Path, default=Path('download-state.json'))
    collecting.add_argument('--output', type=Path, default=Path('downloads.json'))
    site = commands.add_parser('site')
    site.add_argument('counts', type=Path)
    site.add_argument('destination', type=Path)
    args = parser.parse_args(arguments)
    if args.command == 'site':
        return run_site(args)
    return run_collect(args, environ, today or datetime.now(timezone.utc).date())


if __name__ == '__main__':
    sys.exit(main())

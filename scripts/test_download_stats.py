"""Exercise the download counts with simulated answers: no source is contacted."""
from datetime import date
import gzip
import io
import json
from contextlib import redirect_stdout
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

import download_stats as stats

ROOT = Path(__file__).resolve().parents[1]
TODAY = date(2026, 12, 25)
IOS, MAC = (stats.APPLE_APPS[platform][0] for platform in ('ios', 'macos'))


class Reply:
    def __init__(self, status=200, data=None, content=b''):
        self.status_code, self.data = status, data
        self.content = json.dumps(data).encode() if data is not None else content
        self.text = self.content.decode('utf-8', 'replace')

    ok = property(lambda self: self.status_code < 400)

    def json(self):
        if self.data is None:
            raise ValueError('not JSON')
        return self.data


class Session:
    """Answers from a function of the request and remembers what was asked."""

    def __init__(self, answer):
        self.answer, self.calls, self.headers = answer, [], {}

    def request(self, method, url, **options):
        self.calls.append((method, url, options))
        return self.answer(method, url, options)

    def get(self, url, **options):
        return self.request('GET', url, **options)

    def post(self, url, **options):
        return self.request('POST', url, **options)


def sales(*rows):
    lines = ['Provider\tTitle\tProduct Type Identifier\tUnits\tApple Identifier']
    return '\n'.join(lines + [f'APPLE\teSemnBun\t{kind}\t{units}\t{identifier}' for identifier, kind, units in rows]) + '\n'


def release(*assets):
    return {'tag_name': 'v1', 'assets': [{'id': identifier, 'name': name, 'download_count': count}
                                         for identifier, name, count in assets]}


class GitHubTests(unittest.TestCase):
    def test_release_files_are_sorted_by_the_platform_they_install_on(self):
        expected = {'eSemnBun-0.2.21.apk': 'android', 'eSemnBun-0.2.21.dmg': 'macos',
                    'esemnbun-0.2.21-macos-universal.tar.gz': 'macos', 'eSemnBun-0.2.21-x64.msi': 'windows',
                    'esemnbun-cli-0.2.21-windows-x64.zip': 'windows', 'esemnbun-cli.0.2.21.nupkg': 'windows',
                    'eSemnBun-Windows7-0.2.24-x86.msi': 'windows', 'eSemnBun-Windows7-0.2.24-x64.msi': 'windows',
                    'eSemnBun-Windows7-0.2.24.zip': 'windows',
                    'eSemnBun-Windows7-8-8.1-0.2.24.zip': 'windows',
                    'eSemnBun-0.2.21.msix': 'windows', 'esemnbun_0.2.21-1_amd64.deb': 'linux',
                    'esemnbun-cli-0.2.21-1.x86_64.rpm': 'linux', 'eSemnBun-0.2.21.flatpak': 'linux',
                    'esemnbun-0.2.21-linux-x86_64.tar.gz': 'linux', 'SHA256SUMS.txt': None,
                    'eSemnBun-self-signed.cer': None, 'esemnbun-package-repositories.tar.gz': None,
                    'esemnbun-package-definitions.zip': None}
        for name, platform in expected.items():
            self.assertEqual(stats.platform_of(name), platform, name)

    def test_both_windows_editions_and_architectures_share_one_historic_event_total(self):
        state = {}
        first = stats.github([release((1, 'eSemnBun-0.2.21-x64.msi', 10),
                                     (2, 'eSemnBun-Windows7-0.2.24-x86.msi', 2),
                                     (3, 'eSemnBun-Windows7-0.2.24-x64.msi', 3),
                                     (4, 'eSemnBun-Windows7-0.2.24.zip', 5))], state)
        # The ZIP is one download event, regardless of the two installers inside it.
        self.assertEqual(first, {'android': 0, 'macos': 0, 'windows': 20, 'linux': 0})
        self.assertNotIn('windows-legacy', first)
        # Removed/replaced release files retain their counts; an unchanged file is never added twice.
        second = stats.github([release((1, 'eSemnBun-0.2.21-x64.msi', 9),
                                      (4, 'eSemnBun-Windows7-0.2.24.zip', 6),
                                      (5, 'eSemnBun-Windows7-8-8.1-0.2.25-x86.msi', 1))], state)
        self.assertEqual(second['windows'], 22)
        self.assertEqual(len(state['assets']), 5)
        self.assertIsNone(stats.platform_of('eSemnBun-Windows7-not-an-installer.zip'))

    def test_a_deleted_file_keeps_its_last_count_and_no_count_goes_down(self):
        state = {}
        first = stats.github([release((1, 'a.dmg', 10), (2, 'a.apk', 4), (3, 'SHA256SUMS.txt', 99), (4, 'a.deb', 7))], state)
        self.assertEqual(first, {'android': 4, 'macos': 10, 'windows': 0, 'linux': 7})
        self.assertNotIn('3', state['assets'])
        # File 1 was deleted, file 2 lost downloads in GitHub's answer, file 5 is new.
        second = stats.github([release((2, 'a.apk', 3), (4, 'a.deb', 9), (5, 'b.dmg', 2))], state)
        self.assertEqual(second, {'android': 4, 'macos': 12, 'windows': 0, 'linux': 9})

    def test_every_page_of_releases_is_read(self):
        pages = {1: [release((n, f'{n}.dmg', 1)) for n in range(100)], 2: [release((100, 'last.dmg', 1))]}
        session = Session(lambda method, url, options: Reply(data=pages[options['params']['page']]))
        self.assertEqual(len(stats.github_releases(session)), 101)
        self.assertEqual([call[2]['params']['page'] for call in session.calls], [1, 2])
        with self.assertRaisesRegex(stats.SourceError, '^HTTP 403$'):
            stats.github_releases(Session(lambda *_: Reply(403, data={'message': 'secret words'})))


class AppleTests(unittest.TestCase):
    def test_only_first_downloads_of_the_two_apps_count(self):
        report = sales((IOS, '1F', 5), (IOS, '7F', 40), (IOS, '3F', 9), (IOS, '1', 1), (IOS, '1T', 2), (MAC, 'F1', '3.00'),
                       (MAC, 'F7', 20), ('999', '1F', 50))
        self.assertEqual(stats.apple_units(report), {'ios': 8, 'macos': 3})
        self.assertEqual(stats.apple_units(''), {})

    def test_finished_days_are_added_once_and_the_last_two_days_wait(self):
        asked = []

        def day_report(day):
            asked.append(day.isoformat())
            return sales((IOS, '1F', 1), (MAC, 'F1', 2))

        state = {'through': '2026-12-19', 'ios': 100, 'macos': 10}
        self.assertEqual(stats.apple(day_report, state, TODAY), {'ios': 104, 'macos': 18})
        self.assertEqual(asked, ['2026-12-20', '2026-12-21', '2026-12-22', '2026-12-23'])
        self.assertEqual(state['through'], '2026-12-23')
        self.assertEqual(stats.apple(day_report, state, TODAY), {'ios': 104, 'macos': 18})
        self.assertEqual(len(asked), 4)

    def test_the_first_run_starts_at_the_first_store_month(self):
        asked = []
        stats.apple(lambda day: asked.append(day) or '', {}, date(2026, 11, 5))
        self.assertEqual(asked, [date(2026, 11, 1), date(2026, 11, 2), date(2026, 11, 3)])

    def test_an_unpublished_recent_day_stops_the_run_and_an_old_one_counts_as_empty(self):
        missing = {'2026-12-10', '2026-12-22'}
        state = {'through': '2026-12-08'}
        stats.apple(lambda day: None if day.isoformat() in missing else sales((IOS, '1F', 1)), state, TODAY)
        # 10 December is older than a week: skipped. 22 December may still come: the run waits there.
        self.assertEqual(state, {'through': '2026-12-21', 'ios': 12})

    def test_a_day_is_read_empty_unpublished_or_refused(self):
        packed = gzip.compress(sales((IOS, '1F', 4)).encode())
        answers = {'2026-12-20': Reply(content=packed),
                   '2026-12-21': Reply(404, data={'errors': [{'detail': 'There were no sales for the date specified.'}]}),
                   '2026-12-22': Reply(404, data={'errors': [{'detail': 'Report is not available yet.'}]}),
                   '2026-12-23': Reply(404, content=b'not json'), '2026-12-24': Reply(500)}
        session = Session(lambda method, url, options: answers[options['params']['filter[reportDate]']])
        self.assertEqual(stats.apple_units(stats.apple_day(session, 'vendor', date(2026, 12, 20))), {'ios': 4})
        self.assertEqual(stats.apple_day(session, 'vendor', date(2026, 12, 21)), '')
        self.assertIsNone(stats.apple_day(session, 'vendor', date(2026, 12, 22)))
        self.assertIsNone(stats.apple_day(session, 'vendor', date(2026, 12, 23)))
        with self.assertRaisesRegex(stats.SourceError, '^HTTP 500$'):
            stats.apple_day(session, 'vendor', date(2026, 12, 24))
        method, url, options = session.calls[0]
        self.assertEqual(url, 'https://api.appstoreconnect.apple.com/v1/salesReports')
        self.assertEqual(options['params'], {'filter[frequency]': 'DAILY', 'filter[reportDate]': '2026-12-20',
                                             'filter[reportSubType]': 'SUMMARY', 'filter[reportType]': 'SALES',
                                             'filter[vendorNumber]': 'vendor', 'filter[version]': '1_0'})


class StoreTests(unittest.TestCase):
    ACCOUNT = {'tenant': 'tenant', 'client': 'client', 'secret': 'hidden'}

    def microsoft(self, rows, **extra):
        def answer(method, url, options):
            if method == 'POST':
                return Reply(data={'access_token': 'token'})
            return Reply(data={'Value': rows, **extra})
        return Session(answer)

    def test_microsoft_acquisitions_are_summed_from_the_first_store_month(self):
        session = self.microsoft([{'acquisitionQuantity': 5}, {'acquisitionQuantity': 13}, {'acquisitionQuantity': None}])
        self.assertEqual(stats.microsoft(session, self.ACCOUNT, TODAY), {'windows': 18})
        sign_in, query = session.calls
        self.assertEqual(sign_in[1], 'https://login.microsoftonline.com/tenant/oauth2/token')
        self.assertEqual(query[2]['headers'], {'Authorization': 'Bearer token'})
        self.assertEqual(query[2]['params'], {'applicationId': '9PDPR6RNT42S', 'startDate': '2026-11-01',
                                              'endDate': '2026-12-25', 'groupby': 'date', 'top': 10000})

    def test_microsoft_failures_name_only_the_status(self):
        with self.assertRaisesRegex(stats.SourceError, '^more rows than one page$'):
            stats.microsoft(self.microsoft([], **{'@nextLink': 'next'}), self.ACCOUNT, TODAY)
        with self.assertRaisesRegex(stats.SourceError, '^sign-in HTTP 401$'):
            stats.microsoft(Session(lambda *_: Reply(401, data={'error_description': 'tenant secret'})), self.ACCOUNT, TODAY)
        refused = Session(lambda method, *_: Reply(data={'access_token': 't'}) if method == 'POST' else Reply(403))
        with self.assertRaisesRegex(stats.SourceError, '^HTTP 403$'):
            stats.microsoft(refused, self.ACCOUNT, TODAY)

    def huawei(self, export, answers=None):
        def answer(method, url, options):
            if url.startswith(stats.HUAWEI_REPORT):
                return (answers or (lambda options: Reply(data={'ret': {'code': 0, 'msg': 'success'},
                                                                'fileURL': 'https://files.example/report'})))(options)
            return export
        return Session(answer)

    def test_huawei_new_downloads_are_summed_over_ranges_of_ninety_days(self):
        export = Reply(content='\ufeffDate,Total downloads,New downloads,Successful updates\n20261201,9,2,7\n20261202,1,,0\n'.encode())
        session = self.huawei(export)
        with patch.object(stats, 'huawei_token', return_value='signed') as token:
            self.assertEqual(stats.huawei(session, {'key_id': 'k'}, date(2027, 3, 1)), {'android': 4})
        token.assert_called_once_with({'key_id': 'k'})
        ranges = [(call[2]['params']['startTime'], call[2]['params']['endTime']) for call in session.calls
                  if call[1].startswith(stats.HUAWEI_REPORT)]
        self.assertEqual(ranges, [('20261101', '20270129'), ('20270130', '20270301')])
        self.assertEqual(session.calls[0][1], stats.HUAWEI_REPORT + '119651007')
        self.assertEqual(session.calls[0][2]['headers'], {'Authorization': 'Bearer signed'})

    def test_huawei_answers_without_a_report_or_with_a_refusal(self):
        with patch.object(stats, 'huawei_token', return_value='signed'):
            empty = self.huawei(None, lambda options: Reply(data={'ret': '{"code":0,"msg":"success"}'}))
            self.assertEqual(stats.huawei(empty, {}, TODAY), {'android': 0})
            for answers, error in [(lambda options: Reply(data={'ret': {'code': 204144647, 'msg': 'secret words'}}), '^report refused$'),
                                   (lambda options: Reply(data={'fileURL': 'https://files.example/report'}), '^report refused$'),
                                   (lambda options: Reply(502), '^HTTP 502$'),
                                   (lambda options: Reply(data={'ret': {'code': 0}, 'fileURL': 'http://files.example/r'}),
                                    '^report is not an HTTPS address$')]:
                with self.assertRaisesRegex(stats.SourceError, error):
                    stats.huawei(self.huawei(None, answers), {}, TODAY)
            with self.assertRaisesRegex(stats.SourceError, '^report HTTP 403$'):
                stats.huawei(self.huawei(Reply(403)), {}, TODAY)

    def google(self, reports):
        def answer(method, url, options):
            if method == 'POST':
                return Reply(data={'access_token': 'token'})
            month = re.search(r'_(\d{6})_overview\.csv$', url).group(1)
            return reports.get(month, Reply(404))
        return Session(answer)

    def test_google_user_installs_are_summed_over_the_months_that_have_a_report(self):
        report = lambda *installs: Reply(content=('Date,Package Name,Daily Device Installs,Daily User Installs\n' + ''.join(
            f'2026-11-0{n + 1},md.esemnbun.app,99,{count}\n' for n, count in enumerate(installs))).encode('utf-16'))
        session = self.google({'202611': report(3, 4), '202612': report(10, '')})
        encode = Mock(return_value='assertion')
        with patch.dict(sys.modules, {'jwt': Mock(encode=encode)}):
            self.assertEqual(stats.google(session, {'client_email': 'robot', 'private_key': 'key'}, date(2027, 1, 3), now=1000),
                             {'android': 17})
        claims = encode.call_args.args[0]
        self.assertEqual(claims, {'iss': 'robot', 'scope': 'https://www.googleapis.com/auth/devstorage.read_only',
                                  'aud': 'https://oauth2.googleapis.com/token', 'iat': 1000, 'exp': 4000})
        asked = [call[1] for call in session.calls if call[0] == 'GET']
        self.assertEqual(asked, ['https://storage.googleapis.com/storage/v1/b/pubsite_prod_8344963402071617946/o/'
                                 f'stats%2Finstalls%2Finstalls_md.esemnbun.app_{month}_overview.csv'
                                 for month in ('202611', '202612', '202701')])
        self.assertTrue(all(call[2]['params'] == {'alt': 'media'} and call[2]['headers'] == {'Authorization': 'Bearer token'}
                            for call in session.calls if call[0] == 'GET'))

    def test_google_without_access_or_without_a_report_is_a_failure(self):
        with patch.dict(sys.modules, {'jwt': Mock(encode=Mock(return_value='assertion'))}):
            with self.assertRaisesRegex(stats.SourceError, '^HTTP 403$'):
                stats.google(self.google({'202611': Reply(403, data={'error': {'message': 'robot@example has no access'}})}),
                             {'client_email': 'robot', 'private_key': 'key'}, TODAY, now=1)
            with self.assertRaisesRegex(stats.SourceError, '^no install report$'):
                stats.google(self.google({}), {'client_email': 'robot', 'private_key': 'key'}, TODAY, now=1)
            with self.assertRaisesRegex(stats.SourceError, '^sign-in HTTP 400$'):
                stats.google(Session(lambda *_: Reply(400)), {'client_email': 'robot', 'private_key': 'key'}, TODAY, now=1)


class PublicationTests(unittest.TestCase):
    def sources(self, **overrides):
        answers = {'github': lambda: {'android': 77, 'macos': 137, 'windows': 143, 'linux': 442},
                   'apple': lambda: {'ios': 498, 'macos': 86}, 'microsoft': lambda: {'windows': 18},
                   'huawei': lambda: {'android': 2}, 'google': lambda: {'android': 217}}
        return answers | overrides

    def test_a_platform_is_published_only_when_all_its_sources_have_a_count(self):
        def refused():
            raise stats.SourceError('HTTP 403')

        state = {}
        with patch.object(stats, 'BASELINE', {}):
            failed = stats.collect(state, TODAY, self.sources(google=refused))
            self.assertEqual(failed, {'google': 'HTTP 403'})
            self.assertEqual(stats.published(state, TODAY), {'asOf': '2026-12-25', 'platforms': {
                'ios': 498, 'macos': 223, 'windows': 161, 'linux': 442}})
            self.assertEqual(stats.collect(state, date(2026, 12, 28), self.sources()), {})
        self.assertEqual(stats.published(state, date(2026, 12, 28)), {'asOf': '2026-12-28', 'platforms': {
            'ios': 498, 'android': 296, 'macos': 223, 'windows': 161, 'linux': 442}})
        self.assertEqual(stats.check(stats.published(state, TODAY))['platforms']['android'], 296)

    def test_google_play_starts_from_its_public_count_until_it_can_be_asked(self):
        def refused():
            raise stats.SourceError('HTTP 403')

        state = {}
        self.assertEqual(stats.collect(state, TODAY, self.sources(google=refused)), {'google': 'HTTP 403'})
        self.assertEqual(state['sources']['google'], {'asOf': '2026-12-24', 'counts': {'android': 217}, 'baseline': True})
        # GitHub 77, AppGallery 2 and the starting value 217.
        self.assertEqual(stats.published(state, TODAY)['platforms']['android'], 296)
        self.assertIn('| google | android 217 (starting value) | failed: HTTP 403 |',
                      stats.report(state, {'google': 'HTTP 403'}, stats.published(state, TODAY)))
        # A first answer below the starting value does not lower the count; a higher one replaces it.
        stats.collect(state, date(2026, 12, 28), self.sources(google=lambda: {'android': 180}))
        self.assertEqual(state['sources']['google'], {'asOf': '2026-12-28', 'counts': {'android': 217}})
        stats.collect(state, date(2026, 12, 31), self.sources(google=lambda: {'android': 260}))
        self.assertEqual(stats.published(state, date(2026, 12, 31))['platforms']['android'], 339)

    def test_a_failing_source_keeps_its_last_count_and_no_count_goes_down(self):
        def broken():
            raise RuntimeError('https://login.example/tenant-id?secret=1')

        state = {}
        stats.collect(state, date(2026, 12, 22), self.sources())
        failed = stats.collect(state, TODAY, self.sources(microsoft=broken, apple=lambda: {'ios': 400, 'macos': 90}))
        # Only the kind of fault is kept: its text can carry addresses and account names.
        self.assertEqual(failed, {'microsoft': 'RuntimeError'})
        self.assertEqual(state['sources']['microsoft'], {'asOf': '2026-12-22', 'counts': {'windows': 18}})
        self.assertEqual(state['sources']['apple'], {'asOf': '2026-12-25', 'counts': {'ios': 498, 'macos': 90}})
        self.assertEqual(stats.published(state, TODAY)['platforms']['windows'], 161)

    def test_a_platform_nobody_downloaded_is_left_out(self):
        state = {}
        with patch.object(stats, 'BASELINE', {}):
            stats.collect(state, TODAY, {'github': lambda: {'android': 0, 'macos': 0, 'windows': 0, 'linux': 3}, 'apple': lambda: {'ios': 0}})
        self.assertEqual(stats.published(state, TODAY)['platforms'], {'linux': 3})

    def test_only_a_date_and_positive_counts_reach_the_website(self):
        self.assertEqual(stats.check({'asOf': None, 'platforms': {}}), {'asOf': None, 'platforms': {}})
        for data in ([], {'platforms': {}}, {'asOf': '2026-12-25', 'platforms': {}, 'html': '<script>'},
                     {'asOf': '25 December', 'platforms': {}}, {'asOf': 20261225, 'platforms': {}},
                     {'asOf': '2026-12-25', 'platforms': []}, {'asOf': '2026-12-25', 'platforms': {'amiga': 1}},
                     {'asOf': '2026-12-25', 'platforms': {'ios': '12'}}, {'asOf': '2026-12-25', 'platforms': {'ios': 0}},
                     {'asOf': '2026-12-25', 'platforms': {'ios': True}}, {'asOf': '2026-12-25', 'platforms': {'ios': 1.5}}):
            with self.subTest(data=data), self.assertRaises(ValueError):
                stats.check(data)

    def test_the_summary_names_what_is_shown_and_what_waits(self):
        state = {}
        with patch.object(stats, 'BASELINE', {}):
            failed = stats.collect(state, TODAY, self.sources(google=lambda: (_ for _ in ()).throw(stats.SourceError('HTTP 403'))))
        text = stats.report(state, failed, stats.published(state, TODAY))
        self.assertIn('| google | nothing yet | failed: HTTP 403 |', text)
        self.assertIn('| apple | ios 498, macos 86 | answered |', text)
        self.assertIn('Published for 2026-12-25: ios 498, macos 223, windows 161, linux 442.', text)
        self.assertIn('Not published until every source has a count: android.', text)


class BranchTests(unittest.TestCase):
    def session(self, head):
        def answer(method, url, options):
            path = url.split('/repos/xfreebird/smartcard', 1)[1]
            if method == 'GET' and path == '/git/ref/heads/stats':
                return Reply(data={'object': {'sha': head}}) if head else Reply(404)
            if method == 'GET' and path == '/contents/downloads.json':
                return Reply(content=b'{"asOf":"2026-12-25","platforms":{"ios":5}}') if head else Reply(404)
            if method == 'GET':
                return Reply(500)
            return Reply(201, data={'sha': {'/git/trees': 'tree', '/git/commits': 'commit'}.get(path, 'ref')})
        return Session(answer)

    def test_the_first_run_creates_the_branch_without_history(self):
        session = self.session(None)
        stats.Branch(session).write({'state.json': '{}', 'downloads.json': '[]'}, 'Download counts for 2026-12-25')
        calls = [(method, url.split('/repos/xfreebird/smartcard', 1)[1], options.get('json')) for method, url, options in session.calls]
        self.assertEqual(calls[1:], [
            ('POST', '/git/trees', {'tree': [{'path': 'downloads.json', 'mode': '100644', 'type': 'blob', 'content': '[]'},
                                             {'path': 'state.json', 'mode': '100644', 'type': 'blob', 'content': '{}'}]}),
            ('POST', '/git/commits', {'message': 'Download counts for 2026-12-25', 'tree': 'tree', 'parents': []}),
            ('POST', '/git/refs', {'ref': 'refs/heads/stats', 'sha': 'commit'})])

    def test_later_runs_add_a_commit_and_reads_come_from_the_branch(self):
        session = self.session('head')
        branch = stats.Branch(session)
        branch.write({'state.json': '{}'}, 'next')
        self.assertEqual(session.calls[-2][2]['json']['parents'], ['head'])
        self.assertEqual((session.calls[-1][0], session.calls[-1][2]['json']), ('PATCH', {'sha': 'commit'}))
        self.assertTrue(session.calls[-1][1].endswith('/git/refs/heads/stats'))
        self.assertEqual(json.loads(branch.read('downloads.json'))['platforms'], {'ios': 5})
        self.assertEqual(session.calls[-1][2]['params'], {'ref': 'stats'})
        self.assertIsNone(stats.Branch(self.session(None)).read('downloads.json'))
        with self.assertRaisesRegex(stats.SourceError, '^GitHub HTTP 500$'):
            branch.read('state.json')


class CommandTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)

    def run_collect(self, sources, *arguments, environ=None):
        printed = io.StringIO()
        with patch.object(stats, 'readers', lambda state, today, environ, hub: sources), \
                patch.object(stats, 'github_session', return_value=Session(lambda *_: Reply(404))), redirect_stdout(printed):
            status = stats.main(['collect', '--state', str(self.root / 'state.json'), '--output', str(self.root / 'downloads.json'),
                                 *arguments], environ=environ or {}, today=TODAY)
        return status, printed.getvalue()

    def test_a_local_run_keeps_its_state_between_runs_and_fails_when_a_working_source_stops(self):
        def refused():
            raise stats.SourceError('HTTP 403')

        sources = {'github': lambda: {'linux': 442, 'android': 77, 'macos': 137, 'windows': 143},
                   'apple': lambda: {'ios': 498, 'macos': 86}, 'google': refused}
        summary = self.root / 'summary.md'
        status, printed = self.run_collect(sources, environ={'GITHUB_STEP_SUMMARY': str(summary)})
        # Google never answered and stays on its starting value: a known gap, not a failure of the run, on any run.
        self.assertEqual(status, 0)
        self.assertEqual(self.run_collect(sources)[0], 0)
        self.assertIn('::warning::google did not answer: HTTP 403', printed)
        self.assertIn('## Download counts', summary.read_text())
        self.assertEqual(json.loads((self.root / 'downloads.json').read_text()),
                         {'asOf': '2026-12-25', 'platforms': {'ios': 498, 'macos': 223, 'linux': 442}})
        status, printed = self.run_collect(sources | {'apple': refused})
        self.assertEqual(status, 1)
        self.assertIn('::error::apple did not answer: HTTP 403', printed)
        # The counts stay published from the last answer.
        self.assertEqual(json.loads((self.root / 'downloads.json').read_text())['platforms']['ios'], 498)
        self.assertEqual(json.loads((self.root / 'state.json').read_text())['version'], 1)

    def test_a_published_run_reads_and_writes_the_branch(self):
        written = {}
        branch = Mock(read=Mock(return_value=json.dumps({'version': 1, 'sources': {
            'github': {'asOf': '2026-12-22', 'counts': {'linux': 400}}}})), write=Mock(side_effect=lambda files, message: written.update(files)))
        with patch.object(stats, 'Branch', return_value=branch):
            status, _ = self.run_collect({'github': lambda: {'linux': 442}}, '--publish')
        self.assertEqual(status, 0)
        branch.read.assert_called_once_with('state.json')
        self.assertEqual(branch.write.call_args.args[1], 'Download counts for 2026-12-25')
        self.assertEqual(set(written), {'state.json', 'downloads.json', 'README.md'})
        self.assertEqual(json.loads(written['downloads.json']), {'asOf': '2026-12-25', 'platforms': {'linux': 442}})
        self.assertFalse((self.root / 'downloads.json').exists())

    def test_the_website_takes_only_checked_counts(self):
        counts, destination = self.root / 'downloads.json', self.root / 'download-stats.json'
        destination.write_text('{"asOf":null,"platforms":{}}\n')

        def site(text):
            counts.write_text(text)
            with redirect_stdout(io.StringIO()):
                return stats.main(['site', str(counts), str(destination)], environ={})

        for refused in ('{"asOf":"2026-12-25","platforms":{"ios":"<b>1</b>"}}', '<html>Not Found</html>', ''):
            with self.assertRaises(ValueError):
                site(refused)
            self.assertEqual(destination.read_text(), '{"asOf":null,"platforms":{}}\n')
        self.assertEqual(site('{"asOf": "2026-12-25", "platforms": {"ios": 498}}'), 0)
        self.assertEqual(json.loads(destination.read_text()), {'asOf': '2026-12-25', 'platforms': {'ios': 498}})

    def test_the_website_build_needs_no_store_client(self):
        # The website job installs no Python package: the module and its site command load with the standard library.
        code = ("import sys, importlib.abc\n"
                "class Refuse(importlib.abc.MetaPathFinder):\n"
                "    def find_spec(self, name, path, target=None):\n"
                "        if name.split('.')[0] in ('requests', 'jwt', 'cryptography'): raise ImportError(name)\n"
                "sys.meta_path.insert(0, Refuse())\n"
                "import download_stats\n"
                "sys.exit(download_stats.main(['site', sys.argv[1], sys.argv[2]]))\n")
        counts, destination = self.root / 'downloads.json', self.root / 'download-stats.json'
        counts.write_text('{"asOf": "2026-12-25", "platforms": {"linux": 442}}')
        done = subprocess.run([sys.executable, '-c', code, str(counts), str(destination)], cwd=ROOT / 'scripts',
                              capture_output=True, text=True)
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual(json.loads(destination.read_text())['platforms'], {'linux': 442})

    def test_a_source_without_its_credentials_fails_alone(self):
        hub = Session(lambda *_: Reply(data=[release((1, 'a.deb', 5))]))
        state = {}
        with patch.object(stats, 'apple_credentials', side_effect=ValueError('Set ASC_KEY_ID')):
            sources = stats.readers(state, TODAY, {'ASC_VENDOR_NUMBER': '1'}, hub)
            failed = stats.collect(state, TODAY, sources)
        self.assertEqual(failed, {name: 'not configured' for name in ('apple', 'microsoft', 'huawei', 'google')})
        self.assertEqual(stats.published(state, TODAY)['platforms'], {'linux': 5})
        self.assertEqual(stats.collect({}, TODAY, {'apple': stats.readers({}, TODAY, {}, hub)['apple']}), {'apple': 'not configured'})

    def test_the_token_reaches_github_only_as_a_header(self):
        self.assertEqual(stats.github_session({'GH_TOKEN': 'abc'}).headers['Authorization'], 'Bearer abc')
        self.assertEqual(stats.github_session({'GITHUB_TOKEN': 'def'}).headers['Authorization'], 'Bearer def')
        self.assertNotIn('Authorization', stats.github_session({}).headers)


if __name__ == '__main__':
    unittest.main()

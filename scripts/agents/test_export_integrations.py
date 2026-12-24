import json
from pathlib import Path
import re
import tempfile
import unittest
import zipfile

from export_integrations import CLIENTS, ENDPOINT, PLACEHOLDER, archive, examples

ROOT = Path(__file__).resolve().parents[2]
PUBLISHED = ROOT / 'website/static/downloads/esemnbun-agent-integrations.zip'


def json_blocks(markdown):
    return [json.loads(block) for block in re.findall(r'```json\n(.*?)\n```', markdown, re.DOTALL)]


class DesktopClientsTests(unittest.TestCase):
    def test_verification_example_and_skill_cover_the_public_offline_report(self):
        contract = (ROOT / 'spec/mcp.md').read_text(encoding='utf-8')
        with zipfile.ZipFile(PUBLISHED) as bundle:
            skill = bundle.read('skills/esemnbun-documents/SKILL.md').decode()
        report, = [block for block in json_blocks(contract) if 'signatures' in block]
        self.assertEqual(set(report), {'input_sha256', 'signature_count', 'status', 'mode',
                                       'revocation_checked', 'timestamp_signature_checked', 'signatures'})
        self.assertEqual(report['mode'], 'offline')
        self.assertIs(report['revocation_checked'], False)
        self.assertIs(report['timestamp_signature_checked'], False)
        self.assertEqual(report['signature_count'], '1')
        self.assertRegex(report['input_sha256'], r'^[0-9a-fA-F]{64}$')

        entry, = report['signatures']
        self.assertEqual(set(entry), {'index', 'kind', 'level', 'status', 'content_intact', 'signature_valid',
                                      'chain_trusted', 'signer_name', 'signing_time', 'timestamp_time', 'certificate'})
        self.assertIs(type(entry['index']), int)
        self.assertEqual(entry['index'], 1)
        self.assertEqual(entry['status'], report['status'])
        self.assertEqual(entry['status'], 'unconfirmed')
        self.assertIs(entry['content_intact'], True)
        self.assertIs(entry['signature_valid'], True)
        self.assertIs(entry['chain_trusted'], False)
        certificate = entry['certificate']
        self.assertEqual(set(certificate), {'issuer', 'serial_number', 'sha256', 'valid_from', 'valid_until'})
        self.assertRegex(certificate['serial_number'], r'^[0-9]+$')
        self.assertRegex(certificate['sha256'], r'^[0-9A-F]{64}$')
        for date in (entry['signing_time'], entry['timestamp_time'], certificate['valid_from'], certificate['valid_until']):
            self.assertRegex(date, r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$')
        for field in set(report) | set(entry) | set(certificate) | {'signatures_truncated'}:
            self.assertIn(f'`{field}`', skill)

    def test_distributed_skill_and_contract_describe_the_same_pending_job(self):
        with zipfile.ZipFile(PUBLISHED) as bundle:
            skill = bundle.read('skills/esemnbun-documents/SKILL.md').decode()
        contract = (ROOT / 'spec/mcp.md').read_text(encoding='utf-8')
        next_step = ('Call get_job now with this job_id. It waits up to 15 seconds and returns early when ready. '
                     'If pending, call get_job again immediately. Do not sleep or submit signing again.')
        for text in (skill, contract):
            self.assertIn(next_step, text)
            self.assertIn('`wait_seconds`', text)
            self.assertNotIn('Wait briefly between checks', text)

        calls = [call['params'] for call in json_blocks(contract) if call.get('method') == 'tools/call']
        status = [call['arguments'] for call in calls if call['name'] == 'get_job']
        cancel, = [call['arguments'] for call in calls if call['name'] == 'cancel_job']
        self.assertEqual(set(cancel), {'job_id'})
        self.assertIn(cancel, status)
        self.assertIn({**cancel, 'wait_seconds': 0}, status)
        for args in status:
            seconds = args.get('wait_seconds', 15)
            self.assertIs(type(seconds), int)
            self.assertIn(seconds, range(16))

    def test_distributed_batch_example_binds_every_pdf_and_stamps_only_the_agreement(self):
        with zipfile.ZipFile(PUBLISHED) as bundle:
            skill = bundle.read('skills/esemnbun-documents/SKILL.md').decode()
        self.assertIn('`prepare_signing_batch`', skill)
        contract = (ROOT / 'spec/mcp.md').read_text(encoding='utf-8')
        batch, = [example for example in json_blocks(skill) if 'documents' in example]
        self.assertIn({'name': 'prepare_signing_batch', 'arguments': batch},
                      [call['params'] for call in json_blocks(contract) if call.get('method') == 'tools/call'])
        self.assertEqual(set(batch), {'documents'})
        agreement, annex = batch['documents']
        self.assertEqual(set(agreement), {'filename', 'expected_sha256', 'stamp'})
        self.assertEqual(set(annex), {'filename', 'expected_sha256'})
        self.assertEqual(agreement['stamp'], {'pages': 'last'})
        self.assertNotEqual(agreement['filename'].casefold(), annex['filename'].casefold())
        for doc in batch['documents']:
            self.assertRegex(doc['expected_sha256'], r'^[a-fA-F0-9]{64}$')

    def test_examples_are_loopback_only_and_have_no_executable_or_secret(self):
        entries = examples()
        self.assertEqual({key.split('/')[0] for key in entries}, set(CLIENTS))
        self.assertEqual(len(entries), 10)
        for name, snippet in entries.items():
            with self.subTest(client=name):
                self.assertEqual(snippet.count(ENDPOINT), 1)
                self.assertEqual(snippet.count(PLACEHOLDER), 1)
                self.assertNotRegex(snippet, r'command|args|stdio|--pin|unattended|esemnbun-mcp')
                if name.endswith('.toml'):
                    self.assertIn('[mcp_servers.esemnbun]', snippet)
                    self.assertIn('http_headers = { "Authorization"', snippet)
                    continue
                client = name.split('/')[0]
                config = json.loads(snippet)
                if client == 'opencode':
                    server = config['mcp']['servers']['esemnbun']
                    self.assertFalse(server['oauth'])
                else:
                    server = config['context_servers' if client == 'zed' else 'mcpServers']['esemnbun']
                self.assertEqual(server['headers']['Authorization'], PLACEHOLDER)
                if client == 'copilot':
                    self.assertEqual(server['tools'], ['*'])
                key = {'gemini': 'httpUrl', 'antigravity': 'serverUrl'}.get(client, 'url')
                self.assertEqual(server[key], ENDPOINT)

    def test_export_and_published_zip_have_only_current_examples_and_guides(self):
        expected = examples()
        for name in ('README.md', 'skills/esemnbun-documents/SKILL.md'):
            expected[name] = (ROOT / 'distribution/agents' / name).read_text(encoding='utf-8')
        with tempfile.TemporaryDirectory() as directory:
            generated = Path(directory) / 'integrations.zip'
            archive(generated)
            for path in (generated, PUBLISHED):
                with self.subTest(path=path), zipfile.ZipFile(path) as bundle:
                    self.assertEqual(bundle.namelist(), sorted(expected))
                    self.assertEqual({name: bundle.read(name).decode() for name in bundle.namelist()}, expected)

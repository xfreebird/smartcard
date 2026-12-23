import json
from pathlib import Path
import unittest
import zipfile

from export_integrations import CLIENTS, ENDPOINT, PLACEHOLDER, examples


class DesktopClientsTests(unittest.TestCase):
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
                key = {'gemini': 'httpUrl', 'antigravity': 'serverUrl'}.get(client, 'url')
                self.assertEqual(server[key], ENDPOINT)

    def test_published_zip_has_only_current_examples(self):
        published = Path(__file__).resolve().parents[2] / 'website/static/downloads/esemnbun-agent-integrations.zip'
        with zipfile.ZipFile(published) as archive:
            self.assertEqual(archive.namelist(), sorted(examples()))
            self.assertEqual({name: archive.read(name).decode() for name in archive.namelist()}, examples())

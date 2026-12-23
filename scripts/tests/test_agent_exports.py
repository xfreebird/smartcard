"""The public ZIP contains inert templates. Client enrollment belongs to the app."""
import io
import sys
from unittest.mock import patch
import zipfile

from support import TempCase, load


class ExportCommandTests(TempCase):
    def setUp(self):
        super().setUp()
        self.exporter = load('scripts/agents/export_integrations.py', 'export_integrations')

    def test_template_archive(self):
        output = self.tmp / 'clients.zip'
        with patch('sys.argv', ['export_integrations.py', '--archive', str(output)]):
            self.exporter.main()
        with zipfile.ZipFile(output) as archive:
            self.assertEqual(archive.namelist(), sorted(self.exporter.examples()))

    def test_legacy_command_setup_cannot_emit_a_working_configuration(self):
        output = self.tmp / 'clients.zip'
        for flag in ('--client', '--command', '--platform', '--root', '--broker-directory', '--output'):
            with self.subTest(flag=flag), patch('sys.stderr', io.StringIO()), \
                 patch('sys.argv', ['export_integrations.py', '--archive', str(output), flag, 'legacy']), \
                 self.assertRaises(SystemExit) as result:
                self.exporter.main()
            self.assertEqual(result.exception.code, 2)
            self.assertFalse(output.exists())

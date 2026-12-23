"""Regression checks for the shared PDF inputs and the independent signed-output checker."""
import hashlib
import json
import sys
from unittest.mock import patch

from support import REPO, TempCase, load, run

GENERATOR = 'scripts/pdf-corpus.py'
MANIFEST = 'spec/pdf/corpus/manifest.json'


class PdfCorpusTests(TempCase):
    def setUp(self):
        super().setUp()
        self.entries = json.loads((REPO / MANIFEST).read_text(encoding='utf-8'))['files']
        self.manifest = self.tmp / MANIFEST
        self.manifest.parent.mkdir(parents=True)
        self.destination = self.tmp / 'export'

    def save(self):
        self.manifest.write_text(json.dumps({'files': self.entries}), encoding='utf-8')

    def export(self):
        return run(GENERATOR, '--export', self.destination, root=self.tmp)

    def test_export_preserves_names_and_bytes_without_pikepdf(self):
        self.save()
        with patch.dict(sys.modules, {'pikepdf': None}):
            result = self.export()
        self.assertEqual(result.code, 0, result.stderr)
        self.assertEqual(len(self.entries), 44)
        self.assertEqual({p.name for p in self.destination.iterdir()}, {name + '.pdf' for name in self.entries})
        for name, entry in self.entries.items():
            data = (self.destination / (name + '.pdf')).read_bytes()
            self.assertEqual(hashlib.sha256(data).hexdigest(), entry['sha256'], name)

    def test_export_refuses_existing_files_before_writing_anything(self):
        self.save()
        self.destination.mkdir()
        existing = self.destination / 'xref-stream.pdf'
        existing.write_bytes(b'keep')
        self.assertNotEqual(self.export().code, 0)
        self.assertEqual(list(self.destination.iterdir()), [existing])
        self.assertEqual(existing.read_bytes(), b'keep')

    def test_corruption_of_a_deliberately_damaged_pdf_fails_export(self):
        for field, value in [('pdfBase64', '!'), ('sha256', '0' * 64)]:
            with self.subTest(field=field), patch.dict(self.entries['truncated'], {field: value}):
                self.save()
                self.assertNotEqual(self.export().code, 0)
                self.assertFalse(self.destination.exists())

    def test_export_rejects_unsafe_names(self):
        self.entries['../escape'] = self.entries.pop('pdf-2.0')
        self.save()
        self.assertNotEqual(self.export().code, 0)
        self.assertFalse(self.destination.exists())
        self.assertFalse((self.tmp / 'escape.pdf').exists())

    def test_no_pikepdf_and_missing_variant_leaves_manifest_untouched(self):
        del self.entries['encrypted-aes256']
        self.save()
        before = self.manifest.read_bytes()
        with patch.dict(sys.modules, {'pikepdf': None}):
            self.assertNotEqual(run(GENERATOR, root=self.tmp).code, 0)
        self.assertEqual(self.manifest.read_bytes(), before)


class PdfSignatureExtractionTests(TempCase):
    def test_zero_bytes_in_the_der_value_are_retained(self):
        verifier = load('scripts/pdf-corpus-verify.py')
        for value in [b'\x30\x03\x02\x01\x00', b'\x30\x82\x01\x00' + bytes(256)]:
            self.assertEqual(verifier.unpad_cms(value + bytes(100)), value)

    def test_incomplete_der_or_nonzero_padding_is_rejected(self):
        verifier = load('scripts/pdf-corpus-verify.py')
        for value in [b'', b'\x30\x80', b'\x30\x82\x01', b'\x30\x03\x02\x01', b'\x30\x00\x01']:
            with self.subTest(value=value), self.assertRaises(ValueError):
                verifier.unpad_cms(value)

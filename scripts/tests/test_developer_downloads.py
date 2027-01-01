"""The two small programs of the developer pages do what the pages say."""
import importlib.util
import json
import re
import unittest

from support import REPO

FOLDER = REPO / 'website/static/downloads/developers'
PAGES = REPO / 'website/docs/developers/build-by-hand'


def program(name):
    spec = importlib.util.spec_from_file_location(name, FOLDER / f'{name}.py')
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


@unittest.skipUnless(importlib.util.find_spec('cryptography'), 'needs the cryptography package')
class SecureMessagingTests(unittest.TestCase):
    def setUp(self):
        self.module = program('secure_messaging')
        self.vectors = json.loads((REPO / 'spec/vectors/card-crypto.json').read_text())['sm']

    def channel(self):
        return self.module.Channel(*(bytes.fromhex(self.vectors[key]) for key in ('sess_enc', 'sess_mac', 'ssc_initial')))

    def test_it_writes_the_golden_bytes_of_the_three_cores(self):
        self.assertGreater(len(self.vectors['wrap']), 8)
        for case in self.vectors['wrap']:
            command = bytes.fromhex(case['apdu'])
            header, rest, data, wanted = command[:4], command[4:], b'', None
            if len(rest) == 1:
                wanted = rest[0]
            elif rest:
                data, tail = rest[1:1 + rest[0]], rest[1 + rest[0]:]
                wanted = tail[0] if tail else None
            with self.subTest(case['name']):
                self.assertEqual(self.channel().wrap(*header, data, wanted).hex().upper(), case['wrapped'])

    def test_it_opens_an_answer_and_refuses_a_changed_one(self):
        case = self.vectors['unwrap']
        answer = bytes.fromhex(case['response'])[:-2]
        for position in (None, *range(len(answer))):
            channel = self.channel()
            channel.wrap(0x00, 0xB0, 0x00, 0x00, le=5)
            if position is None:
                self.assertEqual(channel.unwrap(answer), (bytes.fromhex(case['data']), bytes.fromhex(case['sw'])))
                continue
            changed = bytearray(answer)
            changed[position] ^= 1
            with self.subTest(position), self.assertRaises((ValueError, IndexError)):
                channel.unwrap(bytes(changed))
        with self.assertRaises((ValueError, IndexError)):
            self.channel().unwrap(b'')

    def test_the_example_is_printed_on_the_page_and_drawn_in_the_animation(self):
        line = self.module.example().hex(' ').upper()
        self.assertIn(line, (PAGES / 'protected-session.md').read_text(encoding='utf-8'))
        steps = json.loads((REPO / 'website/src/data/protocols.json').read_text(encoding='utf-8'))['secure-messaging']['steps']
        shown = next(step['code'] for step in steps if step.get('label') == 'Protected command')
        for part in shown.split(' … '):
            self.assertIn(part, line)


class OpenSignatureTests(unittest.TestCase):
    def setUp(self):
        self.open = program('open_signature').open_signature

    def pdf(self, hole=b'<3003020105>', after=b' >> %%EOF\n', start=0, more=0):
        head = b'%%PDF-1.7 /ByteRange [%d %04d %04d %04d] /Contents '
        length = len(head % (start, 0, 0, 0))
        return head % (start, length, length + len(hole), len(after) + more) + hole + after

    def test_it_separates_the_signature_from_the_covered_bytes(self):
        covered, signature = self.open(self.pdf())
        self.assertEqual(signature, bytes.fromhex('3003020105'))
        self.assertEqual(covered, self.pdf().replace(b'<3003020105>', b''))

    def test_it_refuses_what_the_page_warns_about(self):
        for name, file in {'appended': self.pdf() + b'more', 'large gap': self.pdf(b'<30> /Hidden <30>'), 'late start': self.pdf(start=1),
                           'too long': self.pdf(more=1), 'unsigned': b'%PDF-1.7'}.items():
            with self.subTest(name), self.assertRaises(ValueError):
                self.open(file)


class PageTests(unittest.TestCase):
    def test_links_to_programs_and_pictures_exist(self):
        for page in PAGES.glob('*.md'):
            text = page.read_text(encoding='utf-8')
            for path in re.findall(r'(?:https://esemnbun\.md)?/((?:downloads/developers|img/developers)/[\w.-]+)', text):
                with self.subTest(page=page.name, path=path):
                    self.assertTrue((REPO / 'website/static' / path).is_file())


if __name__ == '__main__':
    unittest.main()

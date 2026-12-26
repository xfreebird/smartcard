"""Synthetic signing-handoff byte binding; no actual keys or signatures."""
import json
import struct
import tempfile
import unittest
from pathlib import Path

import seal
from test_installer import executable


def signed_image(data, certificate=b"synthetic-cert!!!"):
    result = bytearray(data)
    pe = struct.unpack_from("<I", result, 60)[0]
    optional = pe + 24
    magic = struct.unpack_from("<H", result, optional)[0]
    security = optional + (96 if magic == 0x10b else 112) + 4 * 8
    # Synthetic trailing WIN_CERTIFICATE-shaped bytes. Authenticode verification
    # is intentionally separate and cannot succeed for this fixture.
    old_start, _ = struct.unpack_from("<II", result, security)
    if old_start:
        del result[old_start:]
    result += bytes((-len(result)) % 8)
    start = len(result)
    result += certificate
    struct.pack_into("<II", result, security, start, len(certificate))
    struct.pack_into("<I", result, optional + 64, 0x12345678)
    return bytes(result)


class SigningHandoffTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory(dir=Path(seal.__file__).parent)
        self.addCleanup(work.cleanup)
        self.kit = Path(work.name)
        for arch in ("x86", "x64"):
            for name in ("app/eSemnBun.exe", "cli/esemnbun.exe", "app/MoldSign.Legacy.Core.dll"):
                target = self.kit / "payload" / arch / name
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(executable(arch))
            helper = self.kit / "work" / ("ShellCleanup-" + arch + ".exe")
            helper.parent.mkdir(exist_ok=True)
            helper.write_bytes(executable(arch))
        self.resource = self.kit / "payload/x86/app/eSemnBun.exe.config"
        self.resource.write_text("synthetic resource")
        self.target = self.kit / "payload/x86/app/eSemnBun.exe"

    def test_signing_metadata_and_replacement_are_allowed(self):
        seal.record(self.kit)
        seal.verify(self.kit)
        self.target.write_bytes(signed_image(self.target.read_bytes()))
        seal.verify(self.kit)
        self.target.write_bytes(signed_image(self.target.read_bytes(), b"replacement-cert"))
        seal.verify(self.kit)

    def test_existing_signature_can_be_replaced_without_source_changes(self):
        self.target.write_bytes(signed_image(self.target.read_bytes()))
        seal.record(self.kit)
        self.target.write_bytes(signed_image(self.target.read_bytes(), b"replacement-cert"))
        seal.verify(self.kit)

    def test_both_pe_formats_allow_only_zero_alignment(self):
        for arch in ("x86", "x64"):
            target = self.kit / "payload" / arch / "app/eSemnBun.exe"
            target.write_bytes(executable(arch) + b"x")
        seal.record(self.kit)
        for arch in ("x86", "x64"):
            target = self.kit / "payload" / arch / "app/eSemnBun.exe"
            target.write_bytes(signed_image(target.read_bytes()))
        seal.verify(self.kit)
        damaged = bytearray(self.target.read_bytes())
        damaged[1025] = 1
        self.target.write_bytes(damaged)
        with self.assertRaises(ValueError):
            seal.verify(self.kit)

    def test_changed_executable_or_resource_is_rejected(self):
        seal.record(self.kit)
        original = self.target.read_bytes()
        changed = bytearray(signed_image(original))
        changed[700] ^= 1
        self.target.write_bytes(changed)
        with self.assertRaises(ValueError):
            seal.verify(self.kit)
        self.target.write_bytes(original)
        self.resource.write_text("changed resource")
        with self.assertRaises(ValueError):
            seal.verify(self.kit)

    def test_added_missing_and_linked_inputs_are_rejected(self):
        seal.record(self.kit)
        extra = self.kit / "payload/x86/app/extra.dll"
        extra.write_bytes(executable("x86"))
        with self.assertRaises(ValueError):
            seal.verify(self.kit)
        extra.unlink()
        self.target.unlink()
        with self.assertRaises(ValueError):
            seal.verify(self.kit)
        self.target.symlink_to(self.kit / "payload/x64/app/eSemnBun.exe")
        with self.assertRaises(ValueError):
            seal.verify(self.kit)

    def test_certificate_table_must_remain_trailing(self):
        seal.record(self.kit)
        self.target.write_bytes(signed_image(self.target.read_bytes()) + b"overlay")
        with self.assertRaises(ValueError):
            seal.verify(self.kit)

    def test_record_includes_helpers_and_cannot_overwrite(self):
        seal.record(self.kit)
        entries = json.loads((self.kit / "prepared-inputs.json").read_text())["files"]
        self.assertIn("work/ShellCleanup-x86.exe", entries)
        self.assertIn("work/ShellCleanup-x64.exe", entries)
        with self.assertRaises(FileExistsError):
            seal.record(self.kit)


if __name__ == "__main__":
    unittest.main()

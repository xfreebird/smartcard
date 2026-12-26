"""Offline installer checks. No Windows calls, real identities, compilers or downloads."""
import argparse
import contextlib
import hashlib
import io
import struct
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path, PureWindowsPath
from unittest.mock import patch

import collect
import stage


def executable(arch, flags=None):
    # One header-only synthetic PE section. No executable code or user files.
    magic, directories = (0x10b, 96) if arch == "x86" else (0x20b, 112)
    optional = 64 + 24
    size = directories + 16 * 8
    image = bytearray(1024)
    struct.pack_into("<2s58xI", image, 0, b"MZ", 64)
    struct.pack_into("<4sHH12xH", image, 64, b"PE\0\0", stage.MACHINE[arch], 1, size)
    struct.pack_into("<H", image, optional, magic)
    struct.pack_into("<I", image, optional + directories - 4, 16)
    struct.pack_into("<II", image, optional + directories + 14 * 8, 0x2020, 72)
    struct.pack_into("<IIII", image, optional + size + 8, 512, 0x2000, 512, 512)
    if flags is None:
        flags = 3 if arch == "x86" else 1
    struct.pack_into("<I12xI", image, 512 + 32, 72, flags)
    return bytes(image)


class InstallerTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory(dir=stage.HERE)
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)
        self.payload = self.root / "source"
        self.kit = self.root / "kit"
        self.args = argparse.Namespace(payload=self.payload, include_tls=False, version="0.2.21",
                                       previous_version="0.2.20", wix_zip=None)
        for arch in stage.MACHINE:
            for role, exe in stage.EXE.items():
                folder = self.payload / arch / role
                folder.mkdir(parents=True)
                (folder / exe).write_bytes(executable(arch))
                (folder / (exe + ".config")).write_text(
                    '<configuration><startup><supportedRuntime version="v4.0" '
                    'sku=".NETFramework,Version=v4.6.1"/></startup></configuration>')
                for name in stage.RUNTIME:
                    (folder / name).write_bytes(executable(arch) if name == "MoldSign.Legacy.Core.dll" else b"synthetic")
            app = self.payload / arch / "app"
            (app / "native").mkdir()
            (app / "native/pdfium.dll").write_bytes(executable(arch))
            (app / "licenses").mkdir()
            (app / "licenses/LICENSE").write_bytes(b"notice")
        for change in (patch.object(stage, "tools"), patch.object(stage, "managed_notices"),
                       patch.object(stage, "PDFIUM", {a: stage.digest(executable(a)) for a in stage.MACHINE}),
                       patch.object(stage, "NOTICES", stage.digest((stage.digest(b"notice") + "  LICENSE\n").encode()))):
            change.start()
            self.addCleanup(change.stop)

    def test_two_architectures_and_upgrade_fixtures(self):
        stage.stage(self.args, self.kit)
        self.assertEqual(4, (self.kit / "jobs.cmd").read_text().count("call build.cmd"))
        for arch in stage.MACHINE:
            xml = ET.parse(self.kit / f"Payload-{arch}.wxi")
            names = {f.attrib["Id"]: f.attrib["Source"] for f in xml.findall(".//{*}File")}
            self.assertEqual(names["LegacyExe"], rf"payload\{arch}\app\eSemnBun.exe")
            self.assertIn(rf"payload\{arch}\cli\esemnbun.exe", names.values())
            self.assertFalse(any(path.endswith(".p12") for path in names.values()))
            self.assertEqual(len(names), len(xml.findall(".//{*}File")))

    def test_explicit_identity_only_and_both_processes(self):
        for arch in stage.MACHINE:
            (self.payload / arch / "app/localhost.p12").write_bytes(b"synthetic")
        with self.assertRaises(ValueError):
            stage.stage(self.args, self.root / "rejected")
        self.args.include_tls = True
        stage.stage(self.args, self.kit)
        for arch in stage.MACHINE:
            self.assertEqual(b"synthetic", (self.kit / "payload" / arch / "cli/localhost.p12").read_bytes())
        (self.payload / "x86/app/localhost.p12").write_bytes(b"mismatch")
        with self.assertRaises(ValueError):
            stage.stage(self.args, self.root / "mismatch")

    def test_unexpected_files_and_wrong_architecture_fail(self):
        for index, (path, bad_data) in enumerate((
            ("app/extra.pfx", b"synthetic"), ("app/eTPKCS11.dll", b"synthetic"),
            ("cli/esemnbun.exe", executable("x64")), ("app/native/pdfium.dll", b"corrupt"),
            ("app/licenses/LICENSE", b"modified"), ("app/System.Memory.dll", b"wrong"),
        )):
            with self.subTest(path=path):
                source = self.payload / "x86" / path
                original = source.read_bytes() if source.exists() else None
                source.write_bytes(bad_data)
                with self.assertRaises(ValueError):
                    stage.stage(self.args, self.root / str(index))
                if original is None:
                    source.unlink()
                else:
                    source.write_bytes(original)

    def test_same_wrong_core_in_both_folders_fails(self):
        for arch, other in (("x86", "x64"), ("x64", "x86")):
            for index, bad in enumerate((executable(other), executable(arch, 1 if arch == "x86" else 3))):
                with self.subTest(arch=arch, index=index):
                    for role in stage.EXE:
                        (self.payload / arch / role / "MoldSign.Legacy.Core.dll").write_bytes(bad)
                    with self.assertRaises(ValueError):
                        stage.payload(self.root / f"bad-{arch}-{index}", self.payload, arch, False)

    def test_reject_anycpu_preferred32_native_or_missing_clr(self):
        for arch in stage.MACHINE:
            stage.check_managed(executable(arch), arch)
            invalid = [executable(arch, flags) for flags in (0, 0x20003, 0x11)]
            invalid.extend((executable(arch)[:520], executable(arch)[:512] + bytes(512)))
            for index, bad in enumerate(invalid):
                with self.subTest(arch=arch, index=index), self.assertRaises(ValueError):
                    stage.check_managed(bad, arch)

    def test_collection_checks_digest_and_excludes_other_files(self):
        names = []
        for arch in stage.MACHINE:
            name = f"eSemnBun-Windows7-0.2.21-{arch}.msi"
            names.append(name)
            data = bytes.fromhex("d0cf11e0a1b11ae1") + arch.encode()
            (self.root / name).write_bytes(data)
            (self.root / (name + ".sha256")).write_text(hashlib.sha256(data).digest().hex(" "))
        (self.root / "eSemnBun-Windows7-0.2.20-x86.msi").write_bytes(b"old fixture")
        argv = ["collect.py", "--input", str(self.root), "--out", str(self.kit), "--version", "0.2.21"]
        with patch.object(sys, "argv", argv), contextlib.redirect_stdout(io.StringIO()):
            collect.main()
        with zipfile.ZipFile(self.kit / "eSemnBun-Windows7-0.2.21.zip") as archive:
            self.assertEqual(names, archive.namelist())
        (self.root / (names[0] + ".sha256")).write_text("0" * 64)
        with self.assertRaises(ValueError):
            collect.package(self.root / names[0], self.kit)


class WindowsEntry(PureWindowsPath):
    """A directory entry with the real case-folding WindowsPath comparison, on any host."""

    def is_symlink(self):
        return False


class WindowsFolder:
    """Duck-typed payload folder. No file system access."""

    def __init__(self, *names):
        self.entries = [WindowsEntry("C:/payload/x86/app/licenses", name) for name in names]

    def resolve(self):
        return self

    def is_dir(self):
        return True

    def iterdir(self):
        return iter(self.entries)


class NoticeOrderTests(unittest.TestCase):
    """The pinned notice manifest was recorded in case-sensitive file name order."""

    def test_windows_paths_keep_case_sensitive_name_order(self):
        # Listed in neither order, so the result depends on the sort alone.
        folder = WindowsFolder("zlib.txt", "abseil.txt", "LICENSE")
        # Bare Windows path comparison case-folds. That order breaks the pinned digest.
        self.assertEqual(["abseil.txt", "LICENSE", "zlib.txt"], [p.name for p in sorted(folder.iterdir())])
        self.assertEqual(["LICENSE", "abseil.txt", "zlib.txt"], [p.name for p in stage.files(folder)])


if __name__ == "__main__":
    unittest.main()

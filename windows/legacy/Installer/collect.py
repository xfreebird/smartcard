#!/usr/bin/env python3
"""Collect the requested pair of locally validated packages, never a whole build tree."""
import argparse
import hashlib
import re
import tempfile
import zipfile
from pathlib import Path

from stage import version


def package(source, target):
    sidecar = source.with_suffix(".msi.sha256")
    if (source.resolve() != source or sidecar.resolve() != sidecar or not source.is_file() or
            not sidecar.is_file() or sidecar.stat().st_size > 8192 or not 0 < source.stat().st_size <= 256 * 1024**2):
        raise ValueError("Missing or invalid MSI or SHA-256 sidecar.")
    data = source.read_bytes()
    if not data.startswith(bytes.fromhex("d0cf11e0a1b11ae1")):
        raise ValueError("Expected a Windows Installer compound document.")
    # Win7 certutil prints spaced bytes. Its headings depend on the system language.
    lines = [b"".join(line.split()).lower() for line in sidecar.read_bytes().splitlines()]
    digests = [line for line in lines if re.fullmatch(b"[0-9a-f]{64}", line)]
    if digests != [hashlib.sha256(data).hexdigest().encode("ascii")]:
        raise ValueError("MSI digest differs from the Windows build output.")
    (target / source.name).write_bytes(data)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", type=version, required=True)
    parser.add_argument("--input", type=Path, required=True, help="Windows kit's out directory")
    parser.add_argument("--out", type=Path, required=True, help="New local output directory")
    args = parser.parse_args()
    source, out = args.input.absolute(), args.out.absolute()
    if out.exists() or out.is_symlink():
        parser.error("--out must be a fresh directory")
    out.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as temp:
        target = Path(temp) / "packages"
        target.mkdir()
        stem = "eSemnBun-Windows7-" + args.version
        with zipfile.ZipFile(target / (stem + ".zip"), "x", compression=zipfile.ZIP_STORED) as archive:
            for arch in ("x86", "x64"):
                name = f"{stem}-{arch}.msi"
                package(source / name, target)
                archive.write(target / name, name)
        checksums = "".join(f"{hashlib.sha256(p.read_bytes()).hexdigest()}  {p.name}\n"
                            for p in sorted(target.iterdir()))
        (target / "SHA256SUMS").write_text(checksums, encoding="ascii")
        target.rename(out)
    print("Collected both digest-checked MSI packages, combined ZIP and SHA256SUMS.")


if __name__ == "__main__":
    main()

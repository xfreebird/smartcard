#!/usr/bin/env python3
"""Opt-in staging for offline PDF preview. No download occurs during build or at runtime."""
import hashlib
import io
import tarfile
import tempfile
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2] / ".local" / "pdfium"
RELEASE = "https://github.com/bblanchon/pdfium-binaries/releases/download/chromium/8230/"
# GitHub release asset SHA-256 and extracted DLL SHA-256. Update the runtime pins in
# App/Preview/Pdfium.cs and retest both Windows processes when changing the release.
PINS = {
    "x86": ("fe89d2aa48ffbe7bd5ae9e10dd20b5ed2551820ec940b06c080ff6699355ca00",
            "1b6527cd7a9d07bf50489369434ab2bc70b4a71a5a046a781256562700d1a5c3"),
    "x64": ("87e9e231c61305fb571cd18e2fa19f9d95a2f3604bd2214a82153da9bfaebdfa",
            "1e87882fd4e480fc1ced12d6fb5c1b39f0d920f00a228832422cc8bbc128cb8f"),
}


def stage(arch, archive_hash, dll_hash):
    name = f"pdfium-win-{arch}.tgz"  # no V8 or XFA
    cache = ROOT / name
    if cache.is_symlink():
        raise ValueError("Refusing a linked archive")
    if cache.exists():
        data = cache.read_bytes()
    else:
        with urllib.request.urlopen(RELEASE + name, timeout=60) as response:
            data = response.read(32 * 1024 * 1024)
    if hashlib.sha256(data).hexdigest() != archive_hash:
        raise ValueError(f"Unexpected SHA-256 for {name}")
    if not cache.exists():
        with cache.open("xb") as output:
            output.write(data)

    # Only copy the verified library and its notices, never extract paths from the tar.
    files = {}
    with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as package:
        for entry in package:
            if not entry.isfile():
                continue
            if entry.name == "bin/pdfium.dll":
                target = "native/pdfium.dll"
            elif entry.name == "LICENSE":
                target = "licenses/LICENSE"
            elif entry.name.startswith("licenses/") and entry.name.count("/") == 1:
                target = entry.name
            else:
                continue
            files[target] = package.extractfile(entry).read()
    if hashlib.sha256(files["native/pdfium.dll"]).hexdigest() != dll_hash:
        raise ValueError(f"Unexpected DLL for {arch}")
    if not files.get("licenses/LICENSE") or not files.get("licenses/pdfium.txt"):
        raise ValueError("Missing license notices")

    destination = ROOT / arch
    if destination.is_symlink():
        raise ValueError("Refusing a linked destination")
    if destination.exists():
        paths = list(destination.rglob("*"))
        if (any(p.is_symlink() for p in paths)
                or {p.relative_to(destination).as_posix() for p in paths if p.is_file()} != files.keys()
                or any((destination / key).read_bytes() != value for key, value in files.items())):
            raise ValueError(f"Unexpected files in {destination}. Move it aside and run again.")
    else:
        with tempfile.TemporaryDirectory(dir=ROOT) as temp:
            staging = Path(temp) / arch
            for key, value in files.items():
                target = staging / key
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(value)
            staging.rename(destination)
    print(f"Verified {arch} PDFium and {len(files)-1} license files in {destination}")


if __name__ == "__main__":
    if ROOT.parent.is_symlink() or ROOT.is_symlink():
        raise ValueError("Refusing a linked staging directory")
    ROOT.mkdir(parents=True, exist_ok=True)
    for architecture, pins in PINS.items():
        stage(architecture, *pins)

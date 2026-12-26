#!/usr/bin/env python3
"""Prepare a private, offline WiX build kit from clean Windows release payloads."""
import argparse
import hashlib
import io
import json
import re
import shutil
import struct
import tempfile
import urllib.request
import uuid
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
LEGACY = HERE.parent
WIX_URL = "https://github.com/wixtoolset/wix3/releases/download/wix3141rtm/wix314-binaries.zip"
WIX_SHA256 = "6ac824e1642d6f7277d0ed7ea09411a508f6116ba6fae0aa5f2c7daa2ff43d31"
WIX_FILES = (
    "candle.exe", "candle.exe.config", "light.exe", "light.exe.config", "wix.dll",
    "wconsole.dll", "winterop.dll", "darice.cub", "mergemod.cub", "mergemod.dll",
    "mspatchc.dll", "Microsoft.Deployment.Compression.dll",
    "Microsoft.Deployment.Compression.Cab.dll", "Microsoft.Deployment.Resources.dll",
    "Microsoft.Deployment.WindowsInstaller.dll", "Microsoft.Deployment.WindowsInstaller.Package.dll",
    "WixUIExtension.dll", "LICENSE.TXT",
)
# Keep in sync with fetch-pdfium.py, prepare-guest.py and the preview worker.
PDFIUM = {
    "x86": "1b6527cd7a9d07bf50489369434ab2bc70b4a71a5a046a781256562700d1a5c3",
    "x64": "1e87882fd4e480fc1ced12d6fb5c1b39f0d920f00a228832422cc8bbc128cb8f",
}
NOTICES = "0353a25bb5ce71116e76715e34503ee6f3f4be25df79e06936bdb4a9ec0866c5"
UPGRADE = uuid.UUID("930a7dc7-6e63-49e4-8abc-1a6b878b25e1")
MACHINE = {"x86": 0x14c, "x64": 0x8664}
EXE = {"app": "eSemnBun.exe", "cli": "esemnbun.exe"}
RUNTIME = {
    "MoldSign.Legacy.Core.dll", "BouncyCastle.Cryptography.dll", "Microsoft.Bcl.AsyncInterfaces.dll",
    "System.Buffers.dll", "System.Formats.Asn1.dll", "System.Memory.dll", "System.Numerics.Vectors.dll",
    "System.Runtime.CompilerServices.Unsafe.dll", "System.Text.Encodings.Web.dll", "System.Text.Json.dll",
    "System.Threading.Channels.dll", "System.Threading.Tasks.Extensions.dll", "System.ValueTuple.dll",
}


def version(value):
    if (not re.fullmatch(r"(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,4})", value) or
            any(int(n) > m for n, m in zip(value.split("."), (255, 255, 65535)))):
        raise argparse.ArgumentTypeError("MSI versions must be major.minor.build (max 255.255.65535).")
    return value


def guid(name):
    return str(uuid.uuid5(UPGRADE, name)).upper()


def digest(data):
    return hashlib.sha256(data).hexdigest()


def tools(kit, offline):
    with (offline.open("rb") if offline else urllib.request.urlopen(WIX_URL, timeout=90)) as source:
        data = source.read(42 * 1024 * 1024)
    if digest(data) != WIX_SHA256:
        raise ValueError("The WiX archive does not match the pinned release.")
    target = kit / "tools"
    target.mkdir()
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        for name in WIX_FILES:
            (target / name).write_bytes(archive.read(name))


def check_machine(data, arch):
    if data[:2] != b"MZ" or len(data) < 64:
        raise ValueError("Missing executable header.")
    offset = struct.unpack_from("<I", data, 60)[0]
    if (offset < 64 or offset + 24 > len(data) or
            data[offset:offset + 6] != b"PE\0\0" + struct.pack("<H", MACHINE[arch])):
        raise ValueError(f"Expected a Windows {arch} executable.")
    return offset


def check_managed(data, arch):
    """Check the PE and CLR architecture of our /platform-specific Roslyn outputs."""
    pe = check_machine(data, arch)
    sections, optional_size = struct.unpack_from("<H12xH", data, pe + 6)
    optional = pe + 24
    table = optional + optional_size
    magic, directories = (0x10b, 96) if arch == "x86" else (0x20b, 112)
    if (not 1 <= sections <= 96 or table + 40 * sections > len(data) or
            optional_size < directories + 15 * 8 or struct.unpack_from("<H", data, optional)[0] != magic or
            struct.unpack_from("<I", data, optional + directories - 4)[0] < 15):
        raise ValueError(f"Invalid {arch} managed PE header.")
    # Data directory 14 points to IMAGE_COR20_HEADER by virtual address, not file offset.
    rva, length = struct.unpack_from("<II", data, optional + directories + 14 * 8)
    for section in range(table, table + 40 * sections, 40):
        size, address, raw_size, start = struct.unpack_from("<IIII", data, section + 8)
        delta = rva - address
        if delta < 0 or delta + length > min(size, raw_size):
            continue
        if length < 72 or start < table + 40 * sections or start + raw_size > len(data):
            break
        header_size, flags = struct.unpack_from("<I12xI", data, start + delta)
        if not 72 <= header_size <= length:
            break
        # Both AnyCPU and x86 use IMAGE_FILE_MACHINE_I386. Require IL-only with
        # 32BITREQUIRED for x86, and neither 32BITREQUIRED nor 32BITPREFERRED for x64.
        il_only, required32, preferred32, native_entry = 1, 2, 0x20000, 0x10
        expected = il_only | required32 if arch == "x86" else il_only
        if flags & (il_only | required32 | preferred32 | native_entry) != expected:
            raise ValueError(f"Expected a managed assembly compiled with /platform:{arch}.")
        return
    raise ValueError(f"Invalid {arch} CLR header.")


def files(folder):
    if folder.resolve() != folder or not folder.is_dir():
        raise ValueError("A payload folder is missing or linked.")
    # Case-sensitive name order on every host. WindowsPath comparison case-folds.
    entries = sorted(folder.iterdir(), key=lambda p: p.name)
    if (any(p.is_symlink() for p in entries) or
            len({p.name.lower() for p in entries}) != len(entries)):
        raise ValueError("Refusing a link or case collision in the payload.")
    return entries


def copy_file(src, dst, limit=64 * 1024 * 1024):
    if not src.is_file() or src.resolve() != src or not 0 < src.stat().st_size <= limit:
        raise ValueError("Missing, empty, linked or oversized payload file.")
    data = src.read_bytes()
    dst.parent.mkdir(parents=True, exist_ok=True)
    dst.write_bytes(data)
    return data


def managed_notices(staged):
    """Pair the allow-listed net461 DLLs with licenses from the same restored NuGet packages."""
    assets = json.loads((LEGACY / "Core/obj/project.assets.json").read_text(encoding="utf-8-sig"))
    missing = RUNTIME - {"MoldSign.Legacy.Core.dll"}
    notices = {}
    for package, entry in assets["targets"]["net461"].items():
        for name in entry.get("runtime", {}):
            dll = Path(name).name
            if (dll not in missing or not re.fullmatch(r"lib/net46[1]?/[A-Za-z0-9.]+\.dll", name) or
                    not re.fullmatch(r"[A-Za-z0-9.]+/[0-9.]+", package)):
                raise ValueError("Review the net461 dependencies before adjusting the installer allow-list.")
            folder = next((Path(root) / package.lower() for root in assets["packageFolders"]
                           if (Path(root) / package.lower() / name).is_file()), None)
            if folder is None or (folder / name).read_bytes() != (staged / "app" / dll).read_bytes():
                raise ValueError(f"Restore the exact {package} package used by the Windows payload.")
            missing.remove(dll)
            files = ("LICENSE.md",) if dll == "BouncyCastle.Cryptography.dll" else (
                "LICENSE.TXT", "THIRD-PARTY-NOTICES.TXT")
            for filename in files:
                text = (folder / filename).read_text(encoding="utf-8-sig")
                notices.setdefault(text, []).append(package + " " + filename)
    if missing:
        raise ValueError("The restored net461 dependencies do not match the installer.")
    licenses = staged / "app/licenses"
    (licenses / "Managed-Notices.txt").write_text(
        "\n\n".join("\n".join(packages) + "\n\n" + text for text, packages in notices.items()),
        encoding="utf-8-sig")
    copy_file(LEGACY.parents[1] / "swift/MoldSignKit/Sources/MoldSignKit/Resources/PDFStamp/LICENSE.txt",
              licenses / "LiberationSerif.txt")


def payload(kit, root, arch, include_tls):
    staged = kit / "payload" / arch
    for role, exe in EXE.items():
        source = root / arch / role if root else LEGACY / role.title() / "bin" / arch / "Release/net461"
        required = {exe, exe + ".config", *RUNTIME}
        if role == "app" and include_tls:
            required.add("localhost.p12")
        for src in files(source):
            if role == "app" and src.name in ("native", "licenses") and src.is_dir():
                continue
            if src.suffix.lower() == ".pdb" and src.is_file():
                continue
            if src.name not in required:
                raise ValueError(f"Unexpected {arch} {role} input. Supply clean release directories only.")
            required.remove(src.name)
            data = copy_file(src, staged / role / src.name, 1024 * 1024 if src.name == "localhost.p12" else 64 * 1024 * 1024)
            if src.name in (exe, "MoldSign.Legacy.Core.dll"):
                check_managed(data, arch)
            elif src.name.endswith(".config"):
                settings = ET.fromstring(data)
                if not settings.findall(".//supportedRuntime[@sku='.NETFramework,Version=v4.6.1']"):
                    raise ValueError(f"Unexpected {arch} {role} runtime configuration.")
        if required:
            raise ValueError(f"Missing {arch} {role} release files: {', '.join(sorted(required))}")
        if role == "app":
            native = source / "native"
            if [p.name for p in files(native)] != ["pdfium.dll"]:
                raise ValueError("Expected only PDFium in the native directory.")
            data = copy_file(native / "pdfium.dll", staged / "app/native/pdfium.dll")
            check_machine(data, arch)
            if digest(data) != PDFIUM[arch]:
                raise ValueError(f"Unexpected {arch} PDFium DLL.")
            manifest = hashlib.sha256()
            for license_file in files(source / "licenses"):
                data = copy_file(license_file, staged / "app/licenses" / license_file.name)
                manifest.update(f"{digest(data)}  {license_file.name}\n".encode("ascii"))
            if manifest.hexdigest() != NOTICES:
                raise ValueError("Incomplete or modified PDFium licenses.")
    for name in RUNTIME:
        if (staged / "app" / name).read_bytes() != (staged / "cli" / name).read_bytes():
            raise ValueError(f"App and CLI must use the same {arch} dependencies.")
    managed_notices(staged)
    if include_tls:
        # Both processes resolve bundled identities relative to their own base directory.
        shutil.copyfile(staged / "app/localhost.p12", staged / "cli/localhost.p12")
    return staged


def author(kit, staged, arch):
    include = ET.Element("Include", xmlns="http://schemas.microsoft.com/wix/2006/wi")
    count = 0
    for role, folder, subdir in (
        ("AppFiles", "app", None), ("CliFiles", "cli", "cli"),
        ("PdfiumFiles", "app/native", "native"), ("NoticeFiles", "app/licenses", "licenses"),
    ):
        parent = include if not subdir else ET.SubElement(include, "Directory", Id=role + "Dir", Name=subdir)
        component = ET.SubElement(parent, "Component", Id=role, Guid=guid(arch + ":" + role))
        ET.SubElement(component, "RegistryValue", Root="HKCU", Key=r"Software\MoldSign\Legacy\Installer",
                      Name=role, Type="string", Value="[ProductVersion]", KeyPath="yes")
        ET.SubElement(component, "RemoveFolder", Id="Remove" + role, On="uninstall")
        for source in files(staged / folder):
            if source.is_dir():
                continue
            count += 1
            rel = str(source.relative_to(kit)).replace("/", "\\")
            file_id = "LegacyExe" if source.name == EXE["app"] else "F" + digest(rel.encode("ascii"))[:24]
            ET.SubElement(component, "File", Id=file_id, Name=source.name, Source=rel)
    ET.indent(include)
    ET.ElementTree(include).write(kit / f"Payload-{arch}.wxi", encoding="utf-8", xml_declaration=True)
    return count


def stage(args, kit):
    counts = {}
    for arch in MACHINE:
        staged = payload(kit, args.payload, arch, args.include_tls)
        counts[arch] = author(kit, staged, arch)
    if args.include_tls:
        if ((kit / "payload/x86/app/localhost.p12").read_bytes() !=
                (kit / "payload/x64/app/localhost.p12").read_bytes()):
            raise ValueError("The two staged bridge identities must match.")
    for name in ("Package.wxs", "ShellCleanup.cs", "verify.vbs", "verify-signatures.ps1", "seal.py"):
        shutil.copyfile(HERE / name, kit / name)
    (kit / "build.cmd").write_bytes((HERE / "build.cmd").read_text().replace("\n", "\r\n").encode("ascii"))
    shutil.copyfile(LEGACY.parent / "src/MoldSign.App/Assets/AppIcon.ico", kit / "AppIcon.ico")
    tools(kit, args.wix_zip)
    jobs = ["@echo off"]
    for number in [args.version, args.previous_version]:
        if number is None:
            continue
        for arch, count in counts.items():
            product = guid(f"{arch}:{number}")
            jobs.append(f"call build.cmd package {arch} {number} {product} {str(UPGRADE).upper()} {count} || exit /b 1")
    (kit / "jobs.cmd").write_bytes(("\r\n".join(jobs) + "\r\nexit /b 0\r\n").encode("ascii"))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", required=True, type=Path, help="New local directory")
    parser.add_argument("--version", required=True, type=version)
    parser.add_argument("--previous-version", type=version, help="Add older MSI packages for upgrade testing only")
    parser.add_argument("--payload", type=Path, help="Clean guest payload, containing {x86,x64}/{app,cli}/")
    parser.add_argument("--include-tls", action="store_true", help="Require staged app/localhost.p12 in both payloads")
    parser.add_argument("--wix-zip", type=Path, help="Use a local, pinned wix314-binaries.zip instead of downloading")
    args = parser.parse_args()
    if args.include_tls and args.payload is None:
        parser.error("--include-tls requires an explicit --payload")
    if (args.previous_version and
            tuple(map(int, args.previous_version.split("."))) >= tuple(map(int, args.version.split(".")))):
        parser.error("--previous-version must precede --version")
    if args.payload:
        args.payload = args.payload.absolute()
    out = args.out.absolute()
    if out.exists() or out.is_symlink():
        parser.error("--out must be a fresh directory")
    out.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as temp:
        kit = Path(temp) / "kit"
        stage(args, kit)
        kit.rename(out)
    print("Offline installer kit ready. Copy to a writable Windows folder and run build.cmd.")


if __name__ == "__main__":
    main()

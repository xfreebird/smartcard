#!/usr/bin/env python3
"""Stage offline Windows guest compiler inputs in a new local folder using the pinned host SDK."""
import argparse
import hashlib
import json
import re
import shutil
import subprocess
import tempfile
from pathlib import Path

LEGACY = Path(__file__).resolve().parent
WINDOWS = LEGACY.parent
SPEC = WINDOWS.parent / "spec"
SHARED = WINDOWS / "src/MoldSign.Core"
APP = WINDOWS / "src/MoldSign.App"
DESKTOP = WINDOWS / "src/MoldSign.Desktop"
STAMP = WINDOWS.parent / "swift/MoldSignKit/Sources/MoldSignKit/Resources/PDFStamp"
PDFIUM = WINDOWS.parent / ".local/pdfium"
# Chromium 8230, no V8. Match fetch-pdfium.py and the preview worker's runtime checks.
DLL_SHA256 = {
    "x86": "1b6527cd7a9d07bf50489369434ab2bc70b4a71a5a046a781256562700d1a5c3",
    "x64": "1e87882fd4e480fc1ced12d6fb5c1b39f0d920f00a228832422cc8bbc128cb8f",
}
# SHA-256 of the sorted sha256sum listing for the 21 notices, identical on both architectures.
NOTICES_SHA256 = "0353a25bb5ce71116e76715e34503ee6f3f4be25df79e06936bdb4a9ec0866c5"
COMPILER = "5.6.0"
RESOURCES = {
    SHARED / "Signing/Certificates/mdqsign.der", SHARED / "Signing/Certificates/mdtrustca.der",
    APP / "Assets/AppIcon.ico", LEGACY / "App/app.manifest",
    APP / "Assets/EPass2003.png", APP / "Assets/SafeNet.png",
    *(APP / f"Strings/{locale}/Resources.resw" for locale in ("ro-RO", "en-US", "ru-RU")),
    SPEC / "browser/services.json", SPEC / "bridge/allowed-origins.properties",
    *(SPEC / "browser/icons").glob("*.png"),
    *(STAMP / name for name in ("LiberationSerif-Regular.ttf", "LICENSE.txt", "metrics.txt",
                               "coat-of-arms.txt", "coat-of-arms.svg")),
    SPEC / "pdf/corpus/manifest.json", SPEC / "vectors/card-crypto.json",
    SPEC / "vectors/epass2003.json", SPEC / "vectors/epass2003-tdea.json", SPEC / "vectors/idprime.json", SPEC / "vectors/phone-signer.json",
}


def dotnet(*args):
    return subprocess.check_output(["dotnet", *args], cwd=WINDOWS, text=True).strip()


def copy(source, target):
    target.parent.mkdir(parents=True, exist_ok=True)
    if target.exists():
        if source.read_bytes() != target.read_bytes():
            raise ValueError(f"Conflicting dependencies for {target.name}")
    else:
        shutil.copyfile(source, target)


def pdfium(payload):
    for arch, expected in DLL_SHA256.items():
        folder = PDFIUM / arch
        dll = folder / "native/pdfium.dll"
        notices = folder / "licenses"
        if not dll.is_file() or not notices.is_dir():
            raise ValueError(f"Missing {arch} PDFium. Stage both architectures with fetch-pdfium.py first.")
        manifest = hashlib.sha256()
        for source in (dll, *sorted(notices.iterdir())):
            if source.resolve() != source or not source.is_file():
                raise ValueError(f"Unexpected {arch} PDFium input.")
            target = payload / "pdfium" / arch / source.relative_to(folder)
            copy(source, target)
            digest = hashlib.sha256(target.read_bytes()).hexdigest()
            if source == dll:
                if digest != expected:
                    raise ValueError(f"Unexpected {arch} PDFium DLL.")
            else:
                manifest.update(f"{digest}  {source.name}\n".encode("ascii"))
        if manifest.hexdigest() != NOTICES_SHA256:
            raise ValueError(f"Unexpected or incomplete {arch} PDFium notices.")


def compiler(work, payload):
    project = work / "Compiler.csproj"
    project.write_text(f"""<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup><TargetFramework>net10.0</TargetFramework></PropertyGroup>
  <ItemGroup><PackageDownload Include="Microsoft.Net.Compilers.Toolset" Version="[{COMPILER}]" /></ItemGroup>
</Project>""", encoding="utf-8")
    dotnet("restore", project)
    assets = json.loads((work / "obj/project.assets.json").read_text(encoding="utf-8-sig"))
    packages = Path(assets["project"]["restore"]["packagesPath"]).resolve()
    tools = packages / f"microsoft.net.compilers.toolset/{COMPILER}/tasks/net472"
    for name in ("csc.exe", "csc.exe.config", "Microsoft.CodeAnalysis.dll", "Microsoft.CodeAnalysis.CSharp.dll",
                 *(f.name for f in tools.glob("System.*.dll"))):
        copy(tools / name, payload / "compiler" / name)
    return packages


def stage(project, work, payload, packages):
    base = LEGACY / project
    # A separate artifacts tree prevents stale binaries and unrelated files from entering the kit.
    build = json.loads(dotnet("msbuild", base, "-restore", "-t:Rebuild", f"-p:ArtifactsPath={work}/build",
                              "-p:Configuration=Release", "-p:Platform=x64", "-p:TargetFramework=net461",
                              "-p:ProvideCommandLineArgs=true", "-getProperty:TargetPath",
                              "-getItem:CscCommandLineArgs,ReferenceCopyLocalPaths"))
    target = Path(build["Properties"]["TargetPath"])
    destination = "out/cli" if project == "Cli" else "out"
    executable = f"/out:{destination}/{target.name}"
    items = build["Items"]
    args = ["/codepage:65001", "/nologo"]
    for index, item in enumerate(items["CscCommandLineArgs"]):
        arg = item["Identity"]
        if arg.startswith(("/noconfig", "/analyzerconfig:", "/sourcelink:", "/debug:", "/platform:",
                           "/errorreport:", "/highentropyva")):
            continue
        if arg.startswith("/out:"):
            arg = executable
        elif arg.startswith(("/reference:", "/resource:", "/win32icon:", "/win32manifest:", "/analyzer:")):
            option, value = arg.split(":", 1)
            name, comma, resource = value.partition(",")
            source = (base / name).resolve()
            if option == "/reference" and source.name == "MoldSign.Legacy.Core.dll":
                name = "out/MoldSign.Legacy.Core.dll"  # Compiled by check.cmd before App and FrameworkSmoke.
            else:
                library = option in ("/reference", "/analyzer") and source.suffix == ".dll" and source.is_relative_to(packages)
                if source not in RESOURCES and not library:
                    raise ValueError(f"Unexpected compiler input {source.name}")
                # The three translations share a physical filename. Preserve each logical resource name.
                name = f"inputs/{project}/{index}/{source.name}" if option == "/resource" else f"inputs/{source.name}"
                copy(source, payload / name)
            arg = f"{option}:{name}{comma}{resource}"
        elif arg.endswith(".cs"):
            source = (base / arg).resolve()
            roots = (SHARED, DESKTOP, LEGACY / project, LEGACY / "App", LEGACY / "Cli/Shared", work / "build/obj")
            if source != APP / "Services/BridgeTls.cs" and not any(source.is_relative_to(root) for root in roots):
                raise ValueError(f"Unexpected source {source.name}")
            arg = f"src/{project}/{index}.cs"
            copy(source, payload / arg)
        elif not re.fullmatch(r"/[\w+.,:;=-]+", arg):
            raise ValueError("Unexpected compiler option")
        args.append(arg)
    if executable not in args:
        raise ValueError(f"Missing compiler invocation for {project}")
    (payload / f"{project}.rsp").write_text("\n".join(args) + "\n", encoding="utf-8")
    for item in items["ReferenceCopyLocalPaths"]:
        source = Path(item["FullPath"]).resolve()
        if item.get("NuGetPackageId") and source.suffix == ".dll" and source.is_relative_to(packages):
            copy(source, payload / destination / source.name)
    if target.suffix == ".exe":
        config = target.with_suffix(".exe.config")
        copy(config, payload / destination / config.name)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", type=Path, help="New local output directory")
    output = parser.parse_args().destination.resolve()
    if output.exists():
        parser.error("Destination already exists. Choose a new directory.")
    if not dotnet("--version").startswith("10."):
        parser.error("This script requires .NET SDK 10.")
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as temp:
        work = Path(temp)
        payload = work / "kit/payload"
        pdfium(payload)
        packages = compiler(work, payload)
        for project in ("Core", "App", "FrameworkSmoke", "Cli"):
            stage(project, work, payload, packages)
        script = (LEGACY / "check.cmd").read_text(encoding="ascii")
        (work / "kit/check.cmd").write_bytes(script.replace("\n", "\r\n").encode("ascii"))
        (work / "kit").rename(output)
    print(f"Staged {output}. Run check.cmd x86 or check.cmd x64 on the offline guest.")


if __name__ == "__main__":
    main()

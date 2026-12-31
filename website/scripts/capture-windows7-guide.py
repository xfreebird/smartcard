#!/usr/bin/env python3
"""Take the guide pictures of the separate Windows 7 app inside a disposable copy of the Windows 7 test guest.

  capture-windows7-guide.py build     patch a copy of the source, build it on this Mac, make guide.iso
  capture-windows7-guide.py fetch     read the pictures from results.img of the stopped guest
  capture-windows7-guide.py install   fetched pictures into website/static/img/guide/windows7

The app in the repository is not changed: only the copy gets the capture code (Windows7GuideCapture.cs) and the
replacements below. Between build and fetch: start the guest with KIT_ISO=<work>/guide.iso, run guide.cmd from the CD in
its desktop session, and shut it down. The preview library must be in .local/pdfium (windows/legacy/fetch-pdfium.py).
"""
import argparse
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).parent))
from guide_evidence import ROOT, SCENES, install, patch, record  # noqa: E402

WORK = ROOT / ".local/windows7-guide"
RUNNER = """@echo off
rem Copies the capture program to the guest and takes every picture of the three languages.
set drive=%~d0
rmdir /s /q C:\\guide 2>nul
xcopy /e /i /q /y %drive%\\app C:\\guide\\app >nul
xcopy /e /i /q /y %drive%\\samples C:\\guide\\samples >nul
rem The guest keeps its small exchange disk at F:.
set out=F:
rmdir /s /q %out%\\guide 2>nul
mkdir %out%\\guide
for %%l in (en ro ru) do (
  C:\\guide\\app\\MoldSign.Legacy.FrameworkSmoke.exe --guide %%l C:\\guide\\samples %out%\\guide\\%%l %1 > %out%\\guide\\%%l.log 2>&1
  echo %%l exit %%errorlevel%% >> %out%\\guide\\done.txt
)
echo finished >> %out%\\guide\\done.txt
"""


def patched_copy(target):
    shutil.rmtree(target, ignore_errors=True)
    skip = shutil.ignore_patterns("bin", "obj", ".vs")
    for folder in ("windows", "spec", "localization", "swift/MoldSignKit/Sources/MoldSignKit/Resources", "swift/MoldSignKit/Resources"):
        shutil.copytree(ROOT / folder, target / folder, ignore=skip)
    shutil.copytree(ROOT / ".local/pdfium", target / ".local/pdfium")
    legacy = target / "windows/legacy"
    shutil.copy(Path(__file__).with_name("Windows7GuideCapture.cs"), legacy / "FrameworkSmoke/GuideCapture.cs")
    patch(legacy / "FrameworkSmoke/Program.cs",
          ('if (args.Length == 1 && args[0] == "--preview")', 'if (args.Length >= 4 && args[0] == "--guide") return TakeGuide(args);\n        if (args.Length == 1 && args[0] == "--preview")'))
    # The fictional holders got their cards before the date of the fictional signatures.
    patch(legacy / "FrameworkSmoke/Pdf.cs", ("DateTime.UtcNow.AddDays(-1)", "DateTime.UtcNow.AddDays(holder == null ? -1 : -195)"))
    # The words and the enabled button of real use; the harness window otherwise says that it is a demonstration.
    patch(legacy / "App/Pages/BrowserPage.cs", ("go.IsEnabled = !_preview;", "go.IsEnabled = true;"), ("var note = _preview ?", "var note = false ?"))
    # The result of a fictional signature. The page that shows it is the real one.
    patch(legacy / "App/Pages/VerificationPage.cs",
          ("LegacyVerification.VerifyFile(file.Path, originals)", "GuideReports.Current"))


def build():
    copy = WORK / "source"
    patched_copy(copy)
    project = copy / "windows/legacy/FrameworkSmoke"
    subprocess.run(["dotnet", "build", project, "-c", "Debug", "-p:Platform=x64", "-v", "q", "-nologo", "-maxcpucount:2"], check=True)
    disc = WORK / "disc"
    shutil.rmtree(disc, ignore_errors=True)
    program = next(project.glob("bin/**/MoldSign.Legacy.FrameworkSmoke.exe"))
    shutil.copytree(program.parent, disc / "app")
    shutil.copytree(ROOT / "docs/user-guide/samples", disc / "samples")
    (disc / "guide.cmd").write_text(RUNNER.replace("\n", "\r\n"), encoding="ascii", newline="")
    (WORK / "guide.iso").unlink(missing_ok=True)
    subprocess.run(["mkisofs", "-quiet", "-R", "-J", "-joliet-long", "-V", "GUIDE", "-o", WORK / "guide.iso", disc], check=True)
    print(WORK / "guide.iso")


def fetch(image):
    attached = subprocess.check_output(["hdiutil", "attach", "-readonly", "-nobrowse", "-plist", "-imagekey", "diskimage-class=CRawDiskImage", image])
    entities = plistlib.loads(attached)["system-entities"]
    try:
        volume = next(Path(entity["mount-point"]) for entity in entities if entity.get("mount-point"))
        shutil.rmtree(WORK / "raw", ignore_errors=True)
        shutil.copytree(volume / "guide", WORK / "raw")
    finally:
        subprocess.run(["hdiutil", "detach", "-quiet", entities[0]["dev-entry"]], check=True)
    print(*(f"{path}: {path.read_text(errors='replace')[:600]}" for path in sorted((WORK / "raw").rglob("*.txt"))), sep="\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("step", choices=["patch", "build", "fetch", "install"])
    parser.add_argument("--results", type=Path, default=WORK / "vm/results.img")
    parser.add_argument("--languages", nargs="+", default=["en", "ro", "ru"])
    parser.add_argument("--scenes", nargs="+", default=SCENES, choices=SCENES)
    args = parser.parse_args()
    if args.step == "patch":
        patched_copy(WORK / "source")
    elif args.step == "build":
        build()
    elif args.step == "fetch":
        fetch(args.results)
    else:
        # The question before a file is deleted is a box of Windows itself: its buttons speak the guest's language, English.
        for language in args.languages:
            install("windows7", WORK / "raw", [language], [s for s in args.scenes if s != "protect-remove" or language == "en"])
        record("windows7", "Windows 7 SP1 x64 test guest, .NET Framework app, Debug build", WORK / "raw", {
            "details": "The Windows 7 app has no page with the details of a saved document.",
            "protect-remove": "Only in English: Windows draws this question, and the guest has English buttons."})


if __name__ == "__main__":
    main()

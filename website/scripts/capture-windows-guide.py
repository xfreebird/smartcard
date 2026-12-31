#!/usr/bin/env python3
"""Take the guide pictures of the Windows 11 app inside the Windows test VM.

  capture-windows-guide.py build                  copy the source, patch the copy, build it in the VM
  capture-windows-guide.py capture [--languages en ro ru] [--scenes ...]
  capture-windows-guide.py install                fetched pictures into website/static/img/guide/windows

The app in the repository is not changed: only the copy gets the capture code (WindowsGuideCapture.cs) and the
replacements below, which show the wording of real use where the demo has its own. Start the VM with
VM_RES=2720x1840, so that a 1280 by 860 point window fits at 200 %.
"""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
import sys
import time

sys.path.insert(0, str(Path(__file__).parent))
from guide_evidence import ROOT, SCENES, install, patch, record  # noqa: E402

HOST, PORT, GUEST = "user@127.0.0.1", "2223", "docs-guide"
WORK = ROOT / ".local/windows-guide"


def ssh(command, **options):
    return subprocess.run(["ssh", "-p", PORT, "-o", "ConnectTimeout=60", "-o", "ServerAliveInterval=30", "-o", "ServerAliveCountMax=40", HOST, command], check=True, **options)


def scp(*arguments):
    subprocess.run(["scp", "-q", "-r", "-P", PORT, *map(str, arguments)], check=True)


def patched_copy(target):
    shutil.rmtree(target, ignore_errors=True)
    skip = shutil.ignore_patterns("bin", "obj", ".build", ".vs", "legacy")
    for folder in ("windows", "spec", "localization", "swift/MoldSignKit/Sources/MoldSignKit/Resources", "swift/MoldSignKit/Resources",
                   "docs/user-guide/samples"):
        shutil.copytree(ROOT / folder, target / folder, ignore=skip)
    app, desktop = target / "windows/src/MoldSign.App", target / "windows/src/MoldSign.Desktop"
    shutil.copy(Path(__file__).with_name("WindowsGuideCapture.cs"), app / "Services/GuideCapture.cs")
    shutil.copy(Path(__file__).with_name("capture-windows-guide.ps1"), target)

    # The start of the app: fixed culture, then the scene instead of the demo's own page handling.
    patch(app / "App.xaml.cs",
          ('AppLog.Stage("App constructor");', 'AppLog.Stage("App constructor");\n        GuideCapture.SetCulture();'),
          ("void Prepare() => dispatcher.TryEnqueue(DispatcherQueuePriority.Low,",
           "void Prepare() { if (GuideCapture.Scene is not null) { _ = GuideCapture.RunAsync(_main!); return; } PrepareDemo(); }\n"
           "                void PrepareDemo() => dispatcher.TryEnqueue(DispatcherQueuePriority.Low,"))
    patch(app / "MainWindow.xaml.cs",
          ("public AppState State => AppState.Current;", "public AppState State => AppState.Current;\n    internal Page? GuidePage => ContentFrame.Content as Page;"))

    # Fictional people with the issuer of the national card, and readers named as Windows names them.
    patch(desktop / "Identity/DemoIdentity.cs",
          ('IssuerName = "DEMO CA"', 'IssuerName = "MDQSign"'), ('Issuer = "CN=Demo CA"', 'Issuer = "CN=MDQSign"'),
          ('Subject = "CN=Fictional demonstration card"', 'Subject = second ? "CN=RUSU ANA" : "CN=POPESCU ION"'),
          ('$"TEST-0{person}"', '$"200000000000{person}"'))
    patch(app / "Services/DemoReaderSource.cs", ("Demo reader", "USB Smart Card Reader"))
    patch(app / "Services/DemoCardDataProvider.cs",
          ('CommonName = company ? "Fictional MARGARETA-LUMINIȚA FLORESCU-LUNGĂ" : "Fictional MARGARETA FLORESCU"', 'CommonName = "POPESCU ION"'),
          ('"Fictional organization with a long display name"', "null"))
    patch(app / "Services/DemoMode.cs",
          ('"POPESCU ANA", "RUSU ION", "MUNTEANU MARIA", "CEBAN MIHAI"', '"RUSU ANA", "POPESCU ION", "RUSU ANA", "POPESCU ION"'),
          ("var problem = index == 1;", "var problem = false;"),
          ('index % 2 == 0 ? new Dictionary<string, string> { ["Subject · Organization"] = "Exemplu de Companie SRL 1000000000000" } : new Dictionary<string, string>()',
           "new Dictionary<string, string>()"),
          ("return [new(new(\"epass2003\", \"user\", new string('a', 64)), sample with { IsEPass2003 = true }),",
           "if (GuideCapture.Scene is not null) return [new(new(\"epass2003\", \"user\", string.Concat(Enumerable.Repeat(\"4be17c\", 11))[..64]), sample with { IsEPass2003 = true })];\n"
           "                return [new(new(\"epass2003\", \"user\", new string('a', 64)), sample with { IsEPass2003 = true }),"))
    patch(app / "Services/PhonePreview.cs", ('"iPhone 13 Pro"', '"iPhone"'), ("&n=Exemplu", "&n=eSemnBun"))

    # The sample contract, and names of signed files as the app gives them.
    patch(desktop / "DemoSession.cs",
          ("File.WriteAllBytes(pdf, SamplePdf());",
           'var sample = File.ReadAllBytes(Environment.GetEnvironmentVariable("MSIGN_GUIDE_CONTRACT")!);\n        File.WriteAllBytes(pdf, sample);\n'
           '        var saved = Environment.GetEnvironmentVariable("MSIGN_GUIDE_SAVED")!.Split(\';\').Select(name => Path.Combine(DirectoryPath, name)).ToArray();\n'
           "        foreach (var path in saved) { File.WriteAllBytes(path, sample); _owned.Add(path); }"),
          ("Documents = [pdf, text];", "Documents = [pdf, text, .. saved];"),
          ('"-DEMO-NOT-SIGNED"', '"-semnat"'), ("File.WriteAllBytes(output, SamplePdf());", "File.Copy(input, output, true);"),
          ('["Issuer · Name"] = "DEMO CA"', '["Issuer · Name"] = "MDQSign"'), ('["Serial number"] = "01"', '["Serial number"] = "4B E1 7C 02"'),
          ('"01.01.2025"', 'new DateTime(2025, 1, 1).ToString("d")'), ('"01.01.2030"', 'new DateTime(2030, 1, 1).ToString("d")'),
          ('SigningTime = "2026-11-07T12:00:00+02:00", TimestampTime = "2026-11-07T12:00:02+02:00"',
           'SigningTime = "2026-12-29T09:41:00+02:00", TimestampTime = "2026-12-29T09:41:02+02:00"'))
    patch(app / "Services/ScenarioDocumentSigner.cs",
          ('or "sign-picture"))', 'or "sign-picture" or "sign-network"))'),
          ('if (scenario == "sign-mixed")', 'if (scenario == "sign-network") throw new CardException(CardErrorKind.Network, "No timestamp");\n            if (scenario == "sign-mixed")'))

    # The views as in real use: the choice of card or phone, enabled controls, the usual words.
    views = app / "Views"
    patch(views / "SignPage.xaml.cs",
          ("SourceBar.Visibility = Services.IsDemo || !Choosing", "SourceBar.Visibility = !Choosing"),
          ('Loc.Get(Services.IsDemo ? "demo_sign_success" : "saved_signed")', 'Loc.Get("saved_signed")'),
          ("UsePhone ? _phonePreview is null && PhoneState.CanSign", "UsePhone ? PhoneState.CanSign"),
          ("private async Task SignRowsAsync", "internal async Task SignRowsAsync"))
    patch(views / "SettingsPage.xaml.cs", ("App.Current.Services.IsDemo", "App.Current.Services.ShowsDemo"),
          # The two cards on this page have saved PINs.
          ("RememberPinToggle.IsOn = settings.RememberPin;", "RememberPinToggle.IsOn = true;"))
    patch(views / "BrowserPage.xaml.cs", ("!Services.IsDemo && !Services.Bridge.HasTls", "false"), ("Services.IsDemo", "Services.ShowsDemo"))
    patch(app / "Services/AppServices.cs", ("public bool IsDemo { get; }", "public bool IsDemo { get; }\n    internal bool ShowsDemo => false;"))
    patch(views / "SavedCardsPanel.cs",
          ('_services.IsDemo ? "demo_card_source" : (card', "(card"), ("_services.IsDemo ? null : Loc.Get(detail)", "Loc.Get(detail)"),
          ("IsEnabled = !_services.IsDemo", "IsEnabled = true"), ("&& !_services.IsDemo }", "}"))
    patch(views / "CardDetailsDialog.cs", ('_services.IsDemo ? "demo_card_source" : ', '_services.IsDemo ? "identity_preview_source" : '),
          ("if (!_services.IsDemo && (_target.Saved", "if ((_target.Saved"))
    patch(views / "ChangePinDialog.cs", ('_new.Password = "135724";', '_new.Password = "13572468";\n            if (state == "form") _repeat.Password = "13572468";'), ('_current.Password = "00000000";', '_current.Password = "24681357";'))
    patch(views / "PdfStampEditor.cs", ("var editor = new Window { Title = title };", "var editor = new Window { Title = title };\n        GuideCapture.Editor = editor; GuideCapture.Square(editor);"))
    # The settings show the sample stamp in the first language of Windows, not in the language of the app.
    patch(views / "StampSettingsPanel.cs", ("Microsoft.Windows.Globalization.ApplicationLanguages.Languages.FirstOrDefault()",
                                            "Microsoft.Windows.Globalization.ApplicationLanguages.PrimaryLanguageOverride"))
    patch(app / "Services/AppState.cs", ("public bool BrowserAvailable => !_isDemo;", "public bool BrowserAvailable => true;"))
    patch(app / "Services/PinWindow.cs",
          ('internal void ClearPreviewPlaceholder() => _box.PlaceholderText = " ";',
           'internal void ClearPreviewPlaceholder() => _box.PlaceholderText = " ";\n    internal void FillGuidePin() => _box.Password = "135724";'),
          ("WindowHelpers.ApplyMica(this);", "WindowHelpers.ApplyMica(this);\n        GuideCapture.Square(this);"))


def build():
    copy = WORK / "source"
    patched_copy(copy)
    archive = WORK / "source.tgz"
    subprocess.run(["tar", "czf", archive, "--no-xattrs", "-C", copy, "."], check=True, env={"COPYFILE_DISABLE": "1", "PATH": "/usr/bin:/bin"})
    scp(archive, f"{HOST}:{GUEST}.tgz")
    # Extracted over the last copy, so a rebuild only compiles what changed.
    ssh(f"New-Item -ItemType Directory {GUEST} -Force | Out-Null; tar -xmzf {GUEST}.tgz -C {GUEST}; Remove-Item {GUEST}.tgz")
    ssh(f"$env:DOTNET_CLI_TELEMETRY_OPTOUT='1'; cd {GUEST}\\windows; & $HOME\\dotnet-ci-arm64\\dotnet.exe build src\\MoldSign.App\\MoldSign.App.csproj "
        "-c Debug -p:Platform=ARM64 -v q -nologo; exit $LASTEXITCODE")


def capture(languages, scenes):
    # Pictures need the desktop session; the scheduled task runs the script there.
    arguments = f"-Languages {','.join(languages)} -Scenes {','.join(scenes)}"
    ssh(f"$root = \"$HOME\\{GUEST}\"; Remove-Item \"$root\\shots\\done.txt\" -ErrorAction SilentlyContinue; "
        f"$a = New-ScheduledTaskAction -Execute conhost.exe -Argument \"--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File $root\\capture-windows-guide.ps1 {arguments}\"; "
        "$p = New-ScheduledTaskPrincipal -UserId user -LogonType Interactive; "
        "Register-ScheduledTask -TaskName esemnbun-docs-guide -Action $a -Principal $p -Force | Out-Null; Start-ScheduledTask esemnbun-docs-guide")
    # Short calls that may fail: a busy Mac can stop the guest for minutes.
    done = ""
    while not done:
        time.sleep(15)
        try:
            done = ssh(f"$f = \"$HOME\\{GUEST}\\shots\\done.txt\"; if (Test-Path $f) {{ Get-Content $f }}", capture_output=True, text=True, timeout=120).stdout
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
            pass
    print(done)
    ssh("Unregister-ScheduledTask esemnbun-docs-guide -Confirm:$false -ErrorAction SilentlyContinue; exit 0")
    raw = WORK / "raw"
    raw.mkdir(parents=True, exist_ok=True)
    for language in languages:
        scp(f"{HOST}:{GUEST}/shots/{language}", raw)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("step", choices=["patch", "build", "capture", "install"])
    parser.add_argument("--languages", nargs="+", default=["en", "ro", "ru"])
    parser.add_argument("--scenes", nargs="+", default=SCENES, choices=SCENES)
    args = parser.parse_args()
    if args.step == "patch":
        patched_copy(WORK / "source")
    elif args.step == "build":
        build()
    elif args.step == "capture":
        capture(args.languages, args.scenes)
    else:
        install("windows", WORK / "raw", args.languages, args.scenes)
        version = json.loads(json.dumps((ROOT / "windows/Directory.Build.props").read_text())).split("<Version>")
        record("windows", "Windows 11 ARM64 test VM, WinUI 3 app, Debug" + (f", {version[1].split('<')[0]}" if len(version) > 1 else ""), WORK / "raw")


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Take the guide pictures of the GNOME app inside the Fedora test VM.

  capture-linux-guide.py build                  copy the source, patch the copy, build it in the VM
  capture-linux-guide.py capture [--languages en ro ru] [--scenes ...]
  capture-linux-guide.py install                fetched pictures into website/static/img/guide/linux

The app in the repository is not changed: only the copy gets the capture code (LinuxGuideCapture.swift) and the
replacements below, which show the wording of real use where the demo has its own. Someone must be signed in to the
desktop of the VM (it signs in by itself), and the screen must not be locked.
"""
import argparse
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).parent))
from guide_evidence import ROOT, SCENES, install, patch, record  # noqa: E402

HOST, PORT, GUEST = "user@127.0.0.1", "2222", "docs-guide"
WORK = ROOT / ".local/linux-guide"
LOCALE = {"en": "en_GB.UTF-8", "ro": "ro_RO.UTF-8", "ru": "ru_RU.UTF-8"}
SAVED = {"en": "invoice-semnat.pdf;report-semnat.xml", "ro": "factura-semnat.pdf;raport-semnat.xml", "ru": "счёт-semnat.pdf;отчёт-semnat.xml"}


def ssh(command, check=True):
    return subprocess.run(["ssh", "-p", PORT, "-o", "ConnectTimeout=60", "-o", "ServerAliveInterval=30", "-o", "ServerAliveCountMax=40", HOST, command], check=check)


def patched_copy(target):
    shutil.rmtree(target, ignore_errors=True)
    skip = shutil.ignore_patterns(".build", ".swiftpm", "Tests")
    for folder in ("linux", "spec", "localization", "swift/MoldSignKit", "docs/user-guide/samples"):
        shutil.copytree(ROOT / folder, target / folder, ignore=skip, symlinks=True)
    # The test targets are named in both manifests.
    for folder, name in (("linux", "MoldSignGnomeTests"), ("swift/MoldSignKit", "MoldSignKitTests")):
        (target / folder / "Tests" / name).mkdir(parents=True)
        (target / folder / "Tests" / name / "Empty.swift").write_text("")
    app = target / "linux/Sources/MoldSignGnome"
    shutil.copy(Path(__file__).with_name("LinuxGuideCapture.swift"), app / "Presentation/Preview/GuideCapture.swift")

    patch(app / "App.swift", ("        controller.start()\n", "        controller.start()\n        GuideCapture.run(window, controller)\n"))
    controller = app / "Application/AppController.swift"
    text = controller.read_text(encoding="utf-8")
    controller.write_text(re.sub(r"private\(set\) var|private let preferences\b|private func changed\b",
                                 lambda found: found.group().replace("private(set) ", "").replace("private ", ""), text), encoding="utf-8")
    patch(controller,
          ("    var isDemo: Bool { demo != nil }", "    var isDemo: Bool { demo != nil }\n    var showsDemo: Bool { false }"),
          ("var bridgeState: BridgeState { bridge.state }", "var bridgeState: BridgeState { .running }"),
          ("        #endif\n        return !isDemo\n    }", "        #endif\n        return true\n    }"),
          ("let reports = verifier.verify(url, companions: companions)\n            onMain { completion(FileManager",
           "let reports = GuideCapture.scene == nil ? verifier.verify(url, companions: companions) : [GuideCapture.report(valid: true)]\n"
           "            onMain { completion(FileManager"))
    core = target / "swift/MoldSignKit/Sources/MoldSignKit"
    # The fictional certificate and document name the demo.
    patch(core / "Services/SigningService.swift", ("organization = subjectDER.flatMap(X509Name.organization)", "organization = nil"))
    patch(core / "Card/IdentityDocument.swift", ('"TEST-%02d"', '"20000000000%02d"'))

    preview = app / "Presentation/Preview"
    patch(preview / "DemoMode.swift",
          ('        case "error":', '        case "epass":\n            let name = "FS USB Token 00 00"\n'
           "            let token = SigningService.CertificateSummary(der: Data(base64Encoded: Self.certificatesBase64[0])!, isEPass2003: true)\n"
           "            snapshot = ReaderSnapshot(slots: [.init(name: name, state: .card, generation: 1)])\n"
           '            certificates = [name: token]\n            savedTokens = [token]\n        case "error":'))
    patch(preview / "DemoScenario.swift",
          ('[("RUSU ANA", 11, false, ""), ("MUNTEANU ION", 12, true, "EXEMPLU S.R.L."), ("CEBAN OLGA", 13, true, "")]',
           '[("RUSU ANA", 11, true, ""), ("POPESCU ION", 12, true, "")]'))
    patch(preview / "DemoDocuments.swift",
          ("    let text: URL\n", "    let text: URL\n    private(set) var saved = [URL]()\n"),
          ('"Contract.pdf"', '"contract.pdf"'), ('"Contract-result.pdf"', '"contract-semnat.pdf"'),
          ("let pdf = Self.pdf()", 'let pdf = try Data(contentsOf: URL(fileURLWithPath: ProcessInfo.processInfo.environment["MSIGN_GUIDE_CONTRACT"]!))'),
          ("        try pdf.write(to: result)\n",
           '        try pdf.write(to: result)\n        saved = [result] + ProcessInfo.processInfo.environment["MSIGN_GUIDE_SAVED"]!.split(separator: ";")'
           ".map { directory.appendingPathComponent(String($0)) }\n        for url in saved.dropFirst() { try pdf.write(to: url) }\n"))
    patch(preview / "PhonePreview.swift", ('"iPhone 13 Pro"', '"iPhone"'), ("&n=Fedora", "&n=eSemnBun"))
    patch(preview / "ProtectionPreview.swift", ('"Contract.pdf', '"contract.pdf'))

    # The views as in real use.
    views = app / "Presentation/Views"
    patch(views / "MainWindow.swift",
          ("controller.isDemo ? nil : BrowserEmbedding(", "controller.showsDemo ? nil : BrowserEmbedding("),
          ("canLaunch: !controller.isDemo", "canLaunch: !controller.showsDemo"))
    for name in ("SavedCards.swift", "CardPage.swift", "DiagnosticsSettings.swift", "MCPSettingsDialog.swift"):
        patch(views / name, ("isDemo", "showsDemo"))
    patch(views / "Dialogs.swift", ("if !controller.isDemo {", "if !controller.showsDemo {"),
          ("gtk_widget_set_sensitive(agents, controller.isDemo ? 0 : 1)", "gtk_widget_set_sensitive(agents, 1)"),
          ("controller.configuringLoginStartup || controller.isDemo ? 0 : 1", "controller.configuringLoginStartup ? 0 : 1"))
    patch(views / "IdentitySheet.swift",
          ("if !controller.isDemo || !DemoMode.screenshotCapture {\n            let source: L10n.Key = controller.isDemo",
           "if !controller.showsDemo || !DemoMode.screenshotCapture {\n            let source: L10n.Key = controller.showsDemo"),
          ("setSensitive(export, !controller.isDemo)", "setSensitive(export, true)"),
          ("if !controller.isDemo { append(body", "if !controller.showsDemo { append(body"))
    patch(app / "Infrastructure/MCP/MCPService.swift",
          ("guard let controller, !controller.isDemo else { return L10n.text(.automation_mcp_demo) }",
           "guard let controller else { return L10n.text(.automation_mcp_demo) }"),
          ("var running: Bool { listener != nil }", "var running: Bool { controller?.settings.mcp.enabled == true }"))


def build():
    copy = WORK / "source"
    patched_copy(copy)
    archive = WORK / "source.tgz"
    subprocess.run(["tar", "czf", archive, "--no-xattrs", "-C", copy, "."], check=True, env={"COPYFILE_DISABLE": "1", "PATH": "/usr/bin:/bin"})
    subprocess.run(["scp", "-q", "-P", PORT, archive, f"{HOST}:{GUEST}.tgz"], check=True)
    # Without the times of the archive (-m), so files of a changed copy are always newer than the last build.
    ssh(f"mkdir -p {GUEST} && tar -xmzf {GUEST}.tgz -C {GUEST} && rm {GUEST}.tgz && . /etc/profile.d/swift.sh; "
        f"cd {GUEST}/linux && swift build --product esemnbun-gnome 2>&1 | grep -E 'error|Compiling|Build|warning: unre' | tail -40; test ${{PIPESTATUS[0]}} -eq 0")


def scene_environment(language, scene):
    cards = {"connect": "noreader", "cards": "2", "sign-token": "epass", "tokens": "epass", "pin-change": "epass", "pin-changed": "epass"}.get(scene, "1")
    base = f"/home/user/{GUEST}"
    values = {
        "XDG_RUNTIME_DIR": "/run/user/1000", "WAYLAND_DISPLAY": "wayland-0", "DBUS_SESSION_BUS_ADDRESS": "unix:path=/run/user/1000/bus",
        "XDG_CONFIG_HOME": f"{base}/profile/config", "XDG_DATA_HOME": f"{base}/profile/data", "LC_ALL": LOCALE[language], "LANGUAGE": language,
        "MSIGN_SCREENSHOT_CAPTURE": "1", "MSIGN_DEMO_WORK_DIR": f"{base}/profile", "MSIGN_DEMO_CARDS": cards, "MSIGN_DEMO_LANGUAGE": language,
        "MSIGN_DEMO_WINDOW": "1280x860", "MSIGN_GUIDE_SCENE": scene, "MSIGN_GUIDE_OUTPUT": f"{base}/shots/{language}/{scene}",
        "MSIGN_GUIDE_CONTRACT": f"{base}/docs/user-guide/samples/contract-{language}.pdf", "MSIGN_GUIDE_SAVED": SAVED[language],
    }
    if scene == "sign-signers":
        values["MSIGN_DEMO_SIGNERS"] = "1"
    if scene == "sign-phone":
        values["MSIGN_DEMO_PHONE"] = "connected"
    if scene.startswith("phone-"):
        values["MSIGN_DEMO_PAIRING"] = scene.removeprefix("phone-")
        values["MSIGN_DEMO_PHONE"] = "intro"
    if scene == "protect-decrypt":
        values["MSIGN_CAPTURE_DIALOG"] = scene
    return " ".join(f"{name}={shlex.quote(value)}" for name, value in values.items())


def capture(languages, scenes):
    lines = [f"cd /home/user/{GUEST}"]
    for language in languages:
        lines.append(f"mkdir -p shots/{language}")
        for scene in scenes:
            lines += [f"rm -rf profile shots/{language}/{scene}.*; mkdir -p profile/config profile/data",
                      f"env {scene_environment(language, scene)} timeout 300 linux/.build/debug/esemnbun-gnome > app.log 2>&1 < /dev/null"
                      f" && test -s shots/{language}/{scene}.json || {{ echo 'FAILED {language} {scene}'; grep -iE 'fatal|error' app.log | head -3; }}"]
    script = WORK / "capture.sh"
    script.parent.mkdir(parents=True, exist_ok=True)
    script.write_text("\n".join(lines) + "\nrm -rf profile\n", encoding="utf-8")
    subprocess.run(["scp", "-q", "-P", PORT, script, f"{HOST}:{GUEST}/capture.sh"], check=True)
    ssh(f"bash {GUEST}/capture.sh")
    raw = WORK / "raw"
    raw.mkdir(parents=True, exist_ok=True)
    for language in languages:
        subprocess.run(["scp", "-q", "-r", "-P", PORT, f"{HOST}:{GUEST}/shots/{language}", raw], check=True)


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
        install("linux", WORK / "raw", args.languages, args.scenes)
        record("linux", "Fedora 44 GNOME test VM (ARM64), GTK 4 app, Debug", WORK / "raw")


if __name__ == "__main__":
    main()

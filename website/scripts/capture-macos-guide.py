#!/usr/bin/env python3
"""Build a private macOS screenshot target and render documentation with native views.

Run capture-macos-guide.py OUTPUT. Nothing is written to the live app or its defaults.
"""
import argparse
from datetime import date
import hashlib
import json
import os
from pathlib import Path
import plistlib
import shutil
import struct
import subprocess
import tempfile
import uuid

ROOT = Path(__file__).resolve().parents[2]
SCENARIOS = {
    "connect": "no-reader", "empty-reader": "empty-reader", "reader-error": "error",
    "file-error": "sign-failure", "progress": "signing", "success": "success",
    "consent": "consent", "pin": "pin", "verify": "verify-valid", "verify-original": "verify-incomplete",
    "verify-invalid": "verify-invalid", "verify-unsigned": "verify-unsigned",
    "verify-untrusted": "verify-untrusted", "technical": "verify-valid", "certificate": "verify-valid",
    "documents": "documents-valid", "history": "history-populated", "details": "documents-details-valid",
    "documents-protection-light": "documents-protection", "protect-rsa-decrypt": "protect-decrypt-certificate",
    "sign-signers": "ready-multiple", "signers": "ready-multiple",
}
TABS = {"verify-empty": "verify", "cards-current": "card", "cards": "card", "browser": "browser",
        "documents": "activity", "history": "activity", "documents-protection-light": "activity"}
SCENES = sorted(set(SCENARIOS) | set(TABS) | {
    "sign", "stamp", "stamp-settings", "menu-bar", "settings", "saved-cards", "onboarding", "export-folder",
    "mcp", "mcp-client", "mcp-review", "identity", "phone", "bridge-settings", "diagnostics",
    "protect-password-light", "protect-certificate-light", "protect-complete-light", "protect-decrypt-light",
    "protect-decrypt-complete-light", "protect-remove-light",
    "sign-empty", "sign-signers", "signers", "sign-token", "tokens", "pin-change", "pin-changed",
    "sign-phone", "phone-scan", "phone-code",
})
TOKEN_SCENES = {"sign-token", "tokens", "pin-change", "pin-changed"}
LANDING = {"disconnected": "connect", "reader": "empty-reader", "ready": "sign"}
BINARY = "derived/Build/Products/Debug/eSemnBun.app/Contents/MacOS/eSemnBun"


def build(work):
    project = work / "source/apple"
    project.parent.mkdir(parents=True, exist_ok=True)
    shutil.copytree(ROOT / "apple", project, ignore=shutil.ignore_patterns(".build", "xcuserdata"))
    (project.parent / "swift").symlink_to(ROOT / "swift")
    # Substitute the entry point. No launch agent, hardware, listeners, or foreground UI.
    main = project / "Apps/macOS/MoldSignMacApp.swift"
    main.write_text(main.read_text().replace("@main\n", "", 1))
    shutil.copy(Path(__file__).with_name("MacGuideCapture.swift"), main.parent)
    # In this copy only, let AppKit host the panels independently of the Settings tab strip.
    settings = main.parent / "SettingsView.swift"
    settings.write_text(settings.read_text().replace("private struct GeneralSettings:", "struct GeneralSettings:")
                        .replace("private struct BridgeSettings:", "struct BridgeSettings:"))
    # Pictures show what a person sees: the issuer of the national card instead of the fixture's label.
    for source in (project / "Apps/Shared/Services/Demo").glob("*.swift"):
        source.write_text(source.read_text().replace("DEMO ONLY", "MDQSign"))
    # Demo mode hides the reader/phone switch that people have in the toolbar. Bluetooth stays off.
    model = project / "Apps/Shared/Model/AppModel.swift"
    text = model.read_text()
    for old, new in (("        return !demoMode\n        #else\n        return false", "        return true\n        #else\n        return false"),
                     ("return signingSource == .phone && !demoMode", "return signingSource == .phone")):
        assert text.count(old) == 1, old
        text = text.replace(old, new)
    model.write_text(text)
    change = project / "Apps/Shared/Screens/ChangePINView.swift"
    change.write_text(change.read_text().replace('repeated = preview == .typed ? "8765" : new', "repeated = new"))
    # A typed PIN (made up, shown as dots), so the Sign button is active.
    sheets = project / "Apps/Shared/Screens/AuthSheets.swift"
    text = sheets.read_text()
    assert text.count("@State private var pin = L10n.text(.ui_)") == 1
    sheets.write_text(text.replace("@State private var pin = L10n.text(.ui_)", '@State private var pin = "000000"'))
    # The QR step of the connection sheet, with an address that pairs with nothing.
    computer = main.parent / "PhoneSigner/PhoneSignerComputer.swift"
    computer.write_text(computer.read_text().replace(
        'case "code"?: screenshotPairing', 'case "scan"?: screenshotPairing = Pairing(url: URL(string: "https://esemnbun.md/phone/#sample"), '
        'stage: .waiting)\n        case "code"?: screenshotPairing', 1).replace('phone: "iPhone"', 'phone: "Telefon"')
        .replace("func setWanted(_ wanted: Bool) { controller.setWanted(wanted) }", "func setWanted(_ wanted: Bool) {}"))
    # Exercise the native Hide Sidebar state without using the keyboard or
    # activating a window. The scene, toolbar and card views remain unchanged.
    menu = main.parent / "MenuBarPopover.swift"
    split = 'NavigationSplitView(columnVisibility: .constant(ProcessInfo.processInfo.environment["MSIGN_GUIDE_COLLAPSE"] == "1" ? .detailOnly : .all)) {'
    # A private bitmap misses the blue fill of the selected half of a toolbar switch: draw it.
    switch = '''HStack(spacing: 0) { ForEach(AppModel.SigningSource.allCases, id: \\.self) { source in
                        Text(source.title).foregroundStyle(model.signingSource == source ? .white : .primary)
                            .padding(.horizontal, 14).padding(.vertical, 5)
                            .background(Capsule().fill(model.signingSource == source ? Color.accentColor : .clear)) } }.fixedSize()'''
    text = menu.read_text()
    toolbar = "SigningSourcePicker().environment(model)"
    assert text.count(toolbar) == 1
    menu.write_text(text.replace(toolbar, switch).replace("NavigationSplitView {", split, 1))
    plist = main.parent / "Info.plist"
    info = plistlib.loads(plist.read_bytes())
    info.pop("ReaderWatcherPreferencesSuite", None)
    plist.write_bytes(plistlib.dumps(info))
    command = ["xcodebuild", "-project", str(project / "eSemnBun.xcodeproj"), "-scheme", "eSemnBun-macOS",
               "-configuration", "Debug", "-destination", "platform=macOS", "-jobs", "1",
               "-derivedDataPath", str(work / "derived"), "ONLY_ACTIVE_ARCH=YES", "CODE_SIGNING_ALLOWED=NO",
               "DEVELOPMENT_TEAM=QAISOLATED",
               "PRODUCT_BUNDLE_IDENTIFIER=md.esemnbun.qa.macguide", "SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG APP_STORE",
               "OTHER_SWIFT_FLAGS=$(inherited) -j1", "build"]
    subprocess.run(command, check=True)
    return work / BINARY


def capture(binary, work, target, scene, language, theme, landing=False):
    target.parent.mkdir(parents=True, exist_ok=True)
    scenario = SCENARIOS.get(scene, scene.removesuffix("-light") if scene.startswith("protect-") else "ready")
    tab = "verify" if scenario.startswith("verify-") else TABS.get(scene, "sign")
    suite = "md.esemnbun.qa.guide." + uuid.uuid4().hex
    environment = {k: v for k, v in os.environ.items() if not k.startswith("MSIGN_")}
    environment.update(MSIGN_DEMO_CARDS="2" if scene in ("cards", "saved-cards") else "1",
                       MSIGN_QA_NO_HARDWARE="1", MSIGN_SCREENSHOT_CAPTURE="1", MSIGN_QA_HIDE_TRAY="1",
                       MSIGN_DEMO_PREVIEW="0",
                       MSIGN_DEMO_PREFERENCES_SUITE=suite, MSIGN_DEMO_SCENARIO=scenario, MSIGN_GUIDE_SCENE=scene,
                       TMPDIR=str(work) + "/")
    if scene in TOKEN_SCENES:
        environment.update(MSIGN_DEMO_TOKENS="1", MSIGN_DEMO_CARDS="0")
    if scene in ("phone-scan", "phone-code"):
        environment["MSIGN_DEMO_PAIRING"] = scene.removeprefix("phone-")
    if scene == "saved-cards":
        environment["MSIGN_DEMO_SHARED_PINS"] = "1"
    if scene == "diagnostics":
        del environment["MSIGN_DEMO_CARDS"]
    if landing or scene in {"cards", "empty-reader"}:
        environment["MSIGN_GUIDE_COLLAPSE"] = "1"
    if scene in ("certificate", "technical"):
        environment["MSIGN_CAPTURE_EXPAND"] = scene
    if scene in ("connect", "empty-reader", "sign", "stamp", "mcp-review", "progress",
                 "reader-error", "file-error", "pin", "success", "sign-signers", "sign-token", "sign-phone"):
        filename = "Sample-contract.pdf" if landing else "contract-semnat.pdf" if scene == "success" else "contract.pdf"
        environment["MSIGN_DEMO_FILES"] = str(work / filename)
    command = [str(binary), "-mainSection", tab, "-appTheme", theme, "-appLanguage", language,
               "-AppleLanguages", f"({language})"]
    if landing:
        command.append("--show-main-window")
    result = subprocess.run(command, env=environment, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            timeout=30, text=True, errors="replace")
    rows = result.stdout.splitlines()
    found = [line for line in rows if line.startswith("GUIDE_WINDOW ")]
    if result.returncode != 0 or len(found) != 1:
        raise RuntimeError("Failed to render " + scene + "\n" + "\n".join(rows[-16:]))
    window = json.loads(found[0][len("GUIDE_WINDOW "):])
    shutil.move(work / "mac-window.png", target)
    data = target.read_bytes()
    dimensions = struct.unpack(">II", data[16:24])
    assert min(dimensions) >= 160, (scene, dimensions)
    print(language, theme, scene, dimensions, flush=True)
    return dict(window, file=target.name, dimensions=dimensions, sha256=hashlib.sha256(data).hexdigest(),
                sourceScenario=scenario)


def story(binary, work, folder):
    rows = []
    for theme in ["light", "dark"]:
        for state, scene in LANDING.items():
            output = folder / f"landing/macos/{state}-{theme}.png"
            metadata = capture(binary, work, output, scene, "en", theme, True)
            if state == "ready":
                legacy = folder / "docs/v0.2.0/macos" / output.name
                legacy.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(output, legacy)
            if theme == "light":
                name = "macos.png" if state == "ready" else f"macos-{state}.png"
                shutil.copyfile(output, folder / name)
                metadata.pop("sourceScenario")
                rows.append(dict(metadata, file=name))
            if len({tuple(row["dimensions"]) for row in [metadata, *rows]}) > 1:
                raise ValueError("Native window dimensions changed between states")
    manifest = dict(locale="en", theme="light", document="Sample-contract.pdf", states=rows,
                    captureDate=date.today().isoformat(), mock=True, bannerHidden=True)
    (folder / "macos-story.json").write_text(json.dumps(manifest, indent=2) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--binary", type=Path, help="Reuse an isolated MacGuideCapture build")
    parser.add_argument("--languages", nargs="+", choices=["en", "ro", "ru"], default=["en", "ro", "ru"])
    parser.add_argument("--scenes", nargs="+", choices=SCENES + ["landing"], default=SCENES + ["landing"])
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="esemnbun-guide-") as temporary:
        work = Path(temporary)
        binary = args.binary or build(work)
        binaries = [binary, *binary.parent.glob("*.debug.dylib")]
        if not any(b"MSIGN_GUIDE_SCENE" in f.read_bytes() for f in binaries):
            raise SystemExit("A dedicated Debug guide binary is required")
        for filename in ["contract.pdf", "Sample-contract.pdf", "contract-semnat.pdf"]:
            shutil.copy(ROOT / "swift/MoldSignKit/Resources/test.pdf", work / filename)
        if "landing" in args.scenes:
            story(binary, work, args.output)
        for language in args.languages:
            for filename in ["contract.pdf", "contract-semnat.pdf"]:
                shutil.copy(ROOT / f"docs/user-guide/samples/contract-{language}.pdf", work / filename)
            for scene in args.scenes:
                if scene == "landing":
                    continue
                output = args.output / f"guide/macos/{language}/{scene}.png"
                meta = capture(binary, work, output, scene, language, "light")
                output.with_suffix(".json").write_text(json.dumps(meta, indent=2) + "\n")


if __name__ == "__main__":
    main()

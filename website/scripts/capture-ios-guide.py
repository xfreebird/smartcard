#!/usr/bin/env python3
"""Capture the user-guide pictures of the iPhone and iPad app on a simulator.

Run capture-ios-guide.py --asset iphone --device UDID [--app APP] [--languages en ro ru] [--scenes ...]
Builds a private Debug copy of the app (the shipped source stays unchanged), starts every scene of
docs/user-guide/capture-contract.md with fictional cards, and writes the pictures and their record.
The simulator runs without its window: nothing comes to the front.
"""
import argparse
from datetime import date
import hashlib
import json
from pathlib import Path
import os
import shutil
import struct
import subprocess
import tempfile
import time
import uuid

ROOT = Path(__file__).resolve().parents[2]
BUNDLE = "md.esemnbun.ios"
LANGUAGES = {"en": "en_GB", "ro": "ro_MD", "ru": "ru_MD"}
DOCUMENTS = {"en": ["contract", "application", "declaration"], "ro": ["contract", "cerere", "declaratie"],
             "ru": ["contract", "заявление", "декларация"]}
# scene: (demo scenario, tab, extra environment)
READER = {"MSIGN_CAPTURE_METHOD": "reader"}
FILE = dict(READER, files="contract.pdf")
TOKEN = dict(READER, MSIGN_DEMO_TOKENS="1", MSIGN_DEMO_CARDS="0")
SCENES = {
    "connect": ("no-reader", "sign", dict(READER, MSIGN_DEMO_CARDS="0")),
    "sign-empty": ("ready", "sign", READER),
    "sign": ("ready", "sign", FILE),
    "sign-signers": ("ready-multiple", "sign", FILE),
    "sign-token": ("ready", "sign", dict(TOKEN, files="contract.pdf")),
    "nfc-sign": ("ready", "sign", {"MSIGN_CAPTURE_METHOD": "nfc", "files": "contract.pdf"}),
    "phone-scan": ("ready", "settings", {"MSIGN_CAPTURE_SHEET": "computer"}),
    "phone-code": ("ready", "settings", {"MSIGN_DEMO_PAIRING": "code"}),
    "stamp": ("ready", "sign", dict(FILE, MSIGN_QA_STAMP_PREVIEW="1")),
    "pin": ("pin", "sign", FILE),
    "progress": ("signing", "sign", FILE),
    "success": ("success", "sign", dict(READER, files="contract-semnat.pdf")),
    "sign-failure": ("sign-offline", "sign", FILE),
    "verify-empty": ("verify-empty", "verify", {}),
    "verify": ("verify-valid", "verify", {}),
    "verify-details": ("verify-valid", "verify", {"MSIGN_CAPTURE_EXPAND": "signature"}),
    "verify-invalid": ("verify-invalid", "verify", {}),
    "documents": ("documents-valid", "documents", {}),
    "details": ("documents-details-valid", "documents", {}),
    "browser": ("ready", "browser", READER),
    "browser-consent": ("consent", "browser", READER),
    "browser-settings": ("ready", "browser", READER),
    "cards": ("ready", "settings", dict(READER, MSIGN_DEMO_CARDS="2", MSIGN_DEMO_SHARED_PINS="1")),
    "card-details": ("ready", "settings", dict(READER, MSIGN_DEMO_CARDS="2", MSIGN_DEMO_SHARED_PINS="1")),
    "tokens": ("ready", "settings", TOKEN),
    "pin-change": ("ready", "settings", dict(TOKEN, MSIGN_CAPTURE_SHEET="tokenPIN-typed")),
    "pin-changed": ("ready", "settings", dict(TOKEN, MSIGN_CAPTURE_SHEET="tokenPIN-changed")),
    "protect-password": ("protect-password", "documents", {}),
    "protect-decrypt": ("protect-decrypt", "documents", {}),
    "settings": ("ready", "settings", {}),
    "stamp-settings": ("ready", "settings", {}),
}
PHONE_ONLY = {"nfc-sign"}   # An iPad has no NFC reader.


def patch(path, *changes):
    """Every change must still find its text: a silent miss would capture the wrong screen."""
    text = path.read_text()
    for old, new in changes:
        if old not in text:
            raise SystemExit(f"{path.name} no longer contains: {old}")
        text = text.replace(old, new)
    path.write_text(text)


def build(work, jobs):
    project = work / "source/apple"
    project.parent.mkdir(parents=True, exist_ok=True)
    shutil.copytree(ROOT / "apple", project, ignore=shutil.ignore_patterns(".build", "xcuserdata"))
    for folder in ("swift", "spec"):
        (project.parent / folder).symlink_to(ROOT / folder)
    ios, shared = project / "Apps/iOS", project / "Apps/Shared"
    shutil.copy(Path(__file__).with_name("IOSGuideCapture.swift"), ios)
    # Pictures show what a person sees: the issuer of the national card, and everyday file names.
    for source in (shared / "Services/Demo").glob("*.swift"):
        source.write_text(source.read_text().replace("DEMO ONLY", "MDQSign"))
    patch(shared / "Services/Demo/DemoScenarioState.swift", ("/capture/Contract-semnat.pdf", "/capture/contract-semnat.pdf"))
    patch(shared / "Services/Demo/ProtectionPreview.swift", ('"Contract.pdf', '"contract.pdf'))
    patch(shared / "Services/Demo/ScreenshotFixtures.swift",
          ("        let names = unavailable ?", "        if !unavailable, !xml { return GuideCapture.documents(in: directory) }\n"
           "        let names = unavailable ?"),
          ("ok: true,\n            fileURL: $0", "ok: true,\n            date: GuideCapture.signedAt, fileURL: $0"))
    # A typed PIN (made up, shown as dots), so the Sign button is active.
    patch(shared / "Screens/AuthSheets.swift", ("@State private var pin = L10n.text(.ui_)", '@State private var pin = "000000"'))
    patch(shared / "Screens/ChangePINView.swift", ('repeated = preview == .typed ? "8765" : new', "repeated = new"))
    patch(ios / "PhoneSigner/PhoneSignerPhone.swift", ('"MacBook Air"', '"Laptop"'))
    patch(ios / "PhoneSigner/ComputerSigningViews.swift", (".disabled(!model.canReadCardDetails || model.demoMode)", ""))
    # Rows and controls the demo mode hides or greys out, as they are in normal use.
    patch(shared / "Screens/Components/DiagnosticsSettings.swift", ("if !model.demoMode {", "if true {"))
    patch(shared / "Screens/SavedCardPINsView.swift",
          ("if !model.demoMode && (windowSize", "if (windowSize"),
          ("            if !model.demoMode {\n                ToolbarItem", "            if true {\n                ToolbarItem"),
          (".listStyle(.insetGrouped)", ".listStyle(.insetGrouped).guideCardRoute()"))
    patch(ios / "MobileSettingsView.swift",
          ("if !model.demoMode {", "if true {"), ("nfcAvailable && !model.demoMode", "nfcAvailable"),
          ("[.details, .pins, .identity, .cards, .tokens, .help]", "[.details, .pins, .identity, .cards, .tokens, .help, .computer]"),
          ("            .navigationTitle(L10n.text(.ui_settings))", """            .task { await GuideCapture.showStampSettings() }
            .guideSettingsRoute()
            .navigationTitle(L10n.text(.ui_settings))"""))
    patch(shared / "Screens/Components/StampOptions.swift",
          ("placement.preview(holder: holder)", "placement.preview(holder: holder, date: GuideCapture.clock)"))
    patch(shared / "Screens/USBTokenSettingsView.swift",
          ("        .formStyle(.grouped)", """        .formStyle(.grouped)
        .task {
            guard GuideCapture.scene.hasPrefix("pin-change"), let card = model.cards.last else { return }
            model.selectCard(card.reader)
            try? await Task.sleep(for: .milliseconds(900))
            tokenActions.changingPIN = card
            if GuideCapture.scene == "pin-change" { await GuideCapture.reveal(section: 1, clearance: 12) }
        }"""))
    patch(shared / "Screens/FileProtectionScreen.swift",
          ("            .onAppear { if input == nil { input = initialURL } }", """            .onAppear { if input == nil { input = initialURL } }
            .task { if GuideCapture.scene == "protect-password" { await GuideCapture.reveal(section: 2, clearance: 12) } }"""))
    patch(ios / "BrowserScreen.swift", ("return !model.demoMode", "return true"), (".disabled(model.demoMode)", ".disabled(false)"),
          (".disabled(model.demoMode || ", ".disabled("),
          ("                model.browserNFC.visible = true\n",
           '                model.browserNFC.visible = true\n                if GuideCapture.scene == "browser-settings" { showingAuthentication = true }\n'))
    subprocess.run(["xcodebuild", "-project", str(project / "eSemnBun.xcodeproj"), "-scheme", "eSemnBun-iOS",
                    "-configuration", "Debug", "-destination", "generic/platform=iOS Simulator", "-jobs", str(jobs),
                    "-derivedDataPath", str(work / "derived"), "ARCHS=arm64", "CODE_SIGNING_ALLOWED=NO",
                    "DEVELOPMENT_TEAM=QAISOLATED", "-quiet", "build"], check=True)
    return work / "derived/Build/Products/Debug-iphonesimulator/eSemnBun.app"


def simctl(*arguments, **options):
    return subprocess.run(["xcrun", "simctl", *map(str, arguments)], check=options.pop("check", True),
                          text=True, capture_output=True, **options)


def device_info(udid):
    for runtime, devices in json.loads(simctl("list", "devices", "-j").stdout)["devices"].items():
        for device in devices:
            if device["udid"] == udid:
                if not device["name"].startswith("eSemnBun"):
                    raise SystemExit("Only a simulator named eSemnBun... may be used")
                kinds = json.loads(simctl("list", "devicetypes", "-j").stdout)["devicetypes"]
                model = next((k["name"] for k in kinds if k["identifier"] == device["deviceTypeIdentifier"]), "")
                return device["state"], model, "iOS " + runtime.split("iOS-")[1].replace("-", ".")
    raise SystemExit("No such simulator")


def prepare(asset, udid, language):
    """The date of the status bar and the keyboard follow the system's language, which needs a restart."""
    simctl("spawn", udid, "defaults", "write", "-g", "AppleLanguages", "-array", language)
    simctl("spawn", udid, "defaults", "write", "-g", "AppleLocale", LANGUAGES[language])
    if asset == "ipad":
        # Settings > Multitasking > Full Screen Apps: without it iPadOS draws a window corner over the app.
        for key in ("SBMedusaMultitaskingEnabled", "SBChamoisWindowingEnabled"):
            simctl("spawn", udid, "defaults", "write", "com.apple.springboard", key, "-bool", "false")
    simctl("shutdown", udid)
    simctl("boot", udid)
    simctl("bootstatus", udid)
    simctl("ui", udid, "appearance", "light")
    simctl("status_bar", udid, "override", "--time", "9:41", "--dataNetwork", "wifi", "--wifiMode", "active",
           "--wifiBars", "3", "--cellularMode", "active", "--cellularBars", "4", "--operatorName", "",
           "--batteryState", "discharging", "--batteryLevel", "100")


def capture(asset, udid, work, scene, language, settle):
    scenario, tab, extra = SCENES[scene]
    extra = dict(extra)
    environment = dict(MSIGN_DEMO_CARDS="1", MSIGN_QA_NO_HARDWARE="1", MSIGN_SCREENSHOT_CAPTURE="1",
                       MSIGN_DEMO_PREFERENCES_SUITE="md.esemnbun.qa.guide." + uuid.uuid4().hex,
                       MSIGN_DEMO_SCENARIO=scenario, MSIGN_DEMO_TAB=tab, MSIGN_GUIDE_SCENE=scene,
                       MSIGN_GUIDE_CONTRACT=str(work / "contract.pdf"),
                       MSIGN_GUIDE_NAMES=":".join(name + "-semnat.pdf" for name in DOCUMENTS[language]))
    if asset == "ipad":
        environment["MSIGN_STORE_READER_ONLY"] = "1"
    if "files" in extra:
        environment["MSIGN_DEMO_FILES"] = str(work / extra.pop("files"))
    environment.update(extra)
    simctl("terminate", udid, BUNDLE, check=False)
    child = dict(os.environ, **{"SIMCTL_CHILD_" + key: value for key, value in environment.items()})
    simctl("launch", udid, BUNDLE, "-appTheme", "light", "-appLanguage", language, "-AppleLanguages", f"({language})",
           "-AppleLocale", LANGUAGES[language], env=child)
    time.sleep(settle)
    target = ROOT / f"website/static/img/guide/{asset}/{language}/{scene}.png"
    target.parent.mkdir(parents=True, exist_ok=True)
    # A busy computer needs longer: wait until two pictures in a row are the same. A spinner or a caret never settles.
    data = b""
    for _ in range(6):
        simctl("io", udid, "screenshot", "--type=png", target)
        previous, data = data, target.read_bytes()
        if previous == data:
            break
        time.sleep(1.2)
    print(asset, language, scene, struct.unpack(">II", data[16:24]), flush=True)
    return target


def record(asset, targets, info, work):
    """Merge the new pictures into docs/user-guide/evidence/<asset>.json."""
    tool = work / "label-boxes"
    if not tool.exists():
        subprocess.run(["swiftc", "-O", str(Path(__file__).with_name("label-boxes.swift")), "-o", str(tool)], check=True)
    commit = subprocess.run(["git", "-C", str(ROOT), "log", "-1", "--format=%H", "--", "apple", "swift"],
                            check=True, text=True, capture_output=True).stdout.strip()
    file = ROOT / f"docs/user-guide/evidence/{asset}.json"
    file.parent.mkdir(parents=True, exist_ok=True)
    rows = {}
    if file.exists():
        rows = {(row["language"], row["scene"]): row for row in json.loads(file.read_text())["pictures"]}
    order = {"en": "en-US,ro-RO,ru-RU", "ro": "ro-RO,en-US,ru-RU", "ru": "ru-RU,en-US,ro-RO"}
    for language in order:
        paths = [str(path) for name, _, path in targets if name == language]
        if not paths:
            continue
        found = json.loads(subprocess.run([str(tool), "--languages", order[language], *paths], check=True, text=True,
                                          capture_output=True).stdout)
        for name, scene, path in targets:
            if name != language:
                continue
            data = path.read_bytes()
            labels = [{key: label[key] for key in ("text", "x", "y", "w", "h")} for label in found[str(path)]]
            rows[name, scene] = dict(language=name, scene=scene, file=str(path.relative_to(ROOT)),
                                     pixels=list(struct.unpack(">II", data[16:24])),
                                     sha256=hashlib.sha256(data).hexdigest(), labels=labels)
    scenes = list(SCENES)
    ordered = sorted(rows.values(), key=lambda row: (row["language"], scenes.index(row["scene"])))
    summary = dict(asset=asset, sourceCommit=commit, build="Debug, private capture copy (website/scripts/capture-ios-guide.py)",
                   device=info[1], system=info[2], theme="light", labelUnits="percent of the picture, from the top left",
                   labelSource="Vision text recognition (website/scripts/label-boxes.swift)", pictures=ordered)
    file.write_text(json.dumps(summary, indent=1, ensure_ascii=False) + "\n")


def refresh_clocks(targets):
    """The website test compares every published picture with this list of reviewed ones."""
    file = ROOT / "website/static/img/screenshot-clocks.json"
    manifest = json.loads(file.read_text())
    paths = {str(path.relative_to(ROOT)): path for _, _, path in targets}
    for number, row in enumerate(manifest["images"]):
        path = paths.get(row["path"])
        if path:
            data = path.read_bytes()
            digest = hashlib.sha256(data).hexdigest()
            manifest["images"][number] = dict(path=row["path"], dimensions=list(struct.unpack(">II", data[16:24])),
                sha256=digest, edited=False, originalSha256=digest, time="09:41", refreshed=date.today().isoformat(),
                method="Native simulator status bar", originalTime="09:41")
    file.write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--asset", choices=["iphone", "ipad"])
    parser.add_argument("--device", help="UDID of a simulator whose name starts with eSemnBun")
    parser.add_argument("--app", type=Path, help="Reuse a capture build")
    parser.add_argument("--build-only", type=Path, metavar="FOLDER", help="Build in this folder and stop")
    parser.add_argument("--jobs", type=int, default=3)
    parser.add_argument("--settle", type=float, default=5, help="Seconds between the start and the picture")
    parser.add_argument("--languages", nargs="+", choices=list(LANGUAGES), default=list(LANGUAGES))
    parser.add_argument("--scenes", nargs="+", choices=list(SCENES), default=list(SCENES))
    args = parser.parse_args()
    if args.build_only:
        print(build(args.build_only, args.jobs))
        return
    if not args.asset or not args.device:
        parser.error("--asset and --device are required")
    info = device_info(args.device)
    with tempfile.TemporaryDirectory(prefix="esemnbun-ios-guide-") as temporary:
        work = Path(temporary).resolve()
        app = args.app or build(work, args.jobs)
        if not any(b"MSIGN_GUIDE_SCENE" in f.read_bytes() for f in [app / "eSemnBun", *app.glob("*.debug.dylib")]):
            raise SystemExit("A dedicated Debug guide build is required")
        if info[0] != "Booted":
            simctl("boot", args.device)
        simctl("bootstatus", args.device)
        simctl("install", args.device, app)
        targets = []
        for language in args.languages:
            prepare(args.asset, args.device, language)
            for name in ("contract.pdf", "contract-semnat.pdf"):
                shutil.copy(ROOT / f"docs/user-guide/samples/contract-{language}.pdf", work / name)
            for scene in args.scenes:
                if args.asset == "ipad" and scene in PHONE_ONLY:
                    continue
                targets.append((language, scene, capture(args.asset, args.device, work, scene, language, args.settle)))
        simctl("terminate", args.device, BUNDLE, check=False)
        record(args.asset, targets, info, work)
        refresh_clocks(targets)


if __name__ == "__main__":
    main()

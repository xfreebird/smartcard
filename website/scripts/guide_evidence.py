"""Collect guide pictures from a capture run: check them, copy them, and write docs/user-guide/evidence/<asset>.json."""
from datetime import date
import hashlib
import json
from pathlib import Path
import struct
import subprocess

ROOT = Path(__file__).resolve().parents[2]
SCENES = """connect sign-empty sign sign-signers sign-token sign-phone phone-scan phone-code stamp pin progress success
sign-failure verify-empty verify verify-details verify-invalid documents details browser browser-consent browser-settings
cards card-details tokens pin-change pin-changed protect-password protect-decrypt protect-remove settings stamp-settings
mcp mcp-review""".split()


def patch(path, *pairs):
    """Replace text in a file of the disposable copy; every replacement must still find its target."""
    source = path.read_text(encoding="utf-8-sig")
    for old, new in pairs:
        if old not in source:
            raise SystemExit(f"{path.name}: the source changed, this is no longer there: {old[:90]}")
        source = source.replace(old, new)
    path.write_text(source, encoding="utf-8")


def size(path):
    data = path.read_bytes()
    assert data[:8] == b"\x89PNG\r\n\x1a\n", path
    return struct.unpack(">II", data[16:24])


def install(asset, raw, languages, scenes):
    """Copy <raw>/<language>/<scene>.png into the site. A scene may bring a .json with what the app reported."""
    for language in languages:
        for scene in scenes:
            source = raw / language / f"{scene}.png"
            if not source.exists():
                print("missing", asset, language, scene)
                continue
            target = ROOT / f"website/static/img/guide/{asset}/{language}/{scene}.png"
            target.parent.mkdir(parents=True, exist_ok=True)
            # Lossless: same pixels, no metadata.
            subprocess.run(["magick", source, "-strip", "-define", "png:compression-level=9", target], check=True)


def record(asset, build, raw=None, missing=None):
    """Write the record. Label positions come from <raw>, or stay as they were for pictures that did not change."""
    output = ROOT / f"docs/user-guide/evidence/{asset}.json"
    old = json.loads(output.read_text()) if output.exists() else {"records": []}
    before = {(row["language"], row["scene"]): row for row in old["records"]}
    records = []
    for language in ("en", "ro", "ru"):
        for scene in SCENES:
            path = ROOT / f"website/static/img/guide/{asset}/{language}/{scene}.png"
            key = (language, scene)
            if not path.exists():
                continue
            digest = hashlib.sha256(path.read_bytes()).hexdigest()
            row = {"language": language, "scene": scene, "file": str(path.relative_to(ROOT)), "pixels": size(path), "sha256": digest}
            reported = raw / language / f"{scene}.json" if raw else None
            if reported and reported.exists():
                row["labels"] = json.loads(reported.read_text(encoding="utf-8-sig")).get("Labels", [])
            elif before.get(key, {}).get("sha256") == digest and "labels" in before[key]:
                row["labels"] = before[key]["labels"]
            elif key not in before and not reported:
                continue
            records.append(row)
    commit = subprocess.check_output(["git", "-C", ROOT, "rev-parse", "HEAD"], text=True).strip()
    result = {"asset": asset, "date": date.today().isoformat(), "sourceCommit": commit, "build": build,
              "fixture": "Fictional people and sample documents, isolated settings, no card, token, PIN, account or website.",
              "labelUnits": "percent of the picture: x, y, width, height", "missing": missing or {}, "records": records}
    output.parent.mkdir(parents=True, exist_ok=True)
    text = json.dumps(result, ensure_ascii=False, indent=1)
    output.write_text(text + "\n", encoding="utf-8")
    print(output, len(records), "pictures")

#!/usr/bin/env python3
"""Bind a prepared payload to its build, allowing only later Authenticode changes."""
import argparse
import hashlib
import json
import struct
from pathlib import Path


def digest(data):
    return hashlib.sha256(data).hexdigest()


def image(data):
    """Return the pre-certificate bytes with the two signing fields cleared.

    This is a byte comparison against the prepared image, not signature verification.
    Windows independently verifies Authenticode and the publisher before linking.
    """
    if len(data) < 64 or data[:2] != b"MZ":
        raise ValueError("Missing PE header.")
    pe = struct.unpack_from("<I", data, 60)[0]
    if pe < 64 or pe + 24 > len(data) or data[pe:pe + 4] != b"PE\0\0":
        raise ValueError("Invalid PE header.")
    optional, size = pe + 24, struct.unpack_from("<H", data, pe + 20)[0]
    if optional + size > len(data) or size < 2:
        raise ValueError("Invalid optional header.")
    magic = struct.unpack_from("<H", data, optional)[0]
    directory = {0x10b: 96, 0x20b: 112}.get(magic)
    if directory is None or size < directory + 5 * 8:
        raise ValueError("Missing certificate directory.")
    security, checksum = optional + directory + 4 * 8, optional + 64
    start, length = struct.unpack_from("<II", data, security)
    if start or length:
        if start % 8 or length < 8 or start < optional + size or start + length != len(data):
            raise ValueError("Invalid trailing certificate table.")
    else:
        start = len(data)
    body = bytearray(data[:start])
    body[checksum:checksum + 4] = b"\0" * 4
    body[security:security + 8] = b"\0" * 8
    return bytes(body)


def files(kit):
    payload = kit / "payload"
    if not payload.is_dir() or payload.is_symlink():
        raise ValueError("Missing prepared payload.")
    entries = list(payload.rglob("*"))
    entries += [kit / "work" / ("ShellCleanup-" + arch + ".exe") for arch in ("x86", "x64")]
    if any(p.is_symlink() or p.resolve() != p for p in entries):
        raise ValueError("Linked prepared input.")
    result = {p.relative_to(kit).as_posix(): p for p in entries if p.is_file()}
    if len(result) < 6 or any(not (kit / "work" / ("ShellCleanup-" + a + ".exe")).is_file()
                              for a in ("x86", "x64")):
        raise ValueError("Prepare both cleanup helpers before recording the inputs.")
    return result


def record(kit):
    manifest = {"format": 1, "files": {}}
    for name, path in sorted(files(kit).items()):
        data = path.read_bytes()
        entry = {"sha256": digest(data)}
        if path.suffix.lower() in (".exe", ".dll"):
            body = image(data)
            entry.update(body_length=len(body), body_sha256=digest(body))
        manifest["files"][name] = entry
    destination = kit / "prepared-inputs.json"
    with destination.open("x", encoding="utf-8") as stream:
        json.dump(manifest, stream, indent=2)
        stream.write("\n")


def verify(kit):
    manifest = json.loads((kit / "prepared-inputs.json").read_text(encoding="utf-8"))
    current = files(kit)
    if manifest.get("format") != 1 or current.keys() != manifest["files"].keys():
        raise ValueError("The prepared file list changed.")
    for name, entry in manifest["files"].items():
        data = current[name].read_bytes()
        if "body_length" not in entry:
            if digest(data) != entry["sha256"]:
                raise ValueError("A prepared resource changed: " + name)
            continue
        body, length = image(data), entry["body_length"]
        if (len(body) < length or len(body) - length > 7 or any(body[length:]) or
                digest(body[:length]) != entry["body_sha256"]):
            raise ValueError("A prepared executable changed beyond Authenticode: " + name)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("operation", choices=("record", "verify"))
    parser.add_argument("--kit", required=True, type=Path)
    args = parser.parse_args()
    kit = args.kit.absolute()
    if kit.resolve() != kit:
        parser.error("The kit must be a local directory without links.")
    (record if args.operation == "record" else verify)(kit)
    print("Prepared input " + args.operation + " passed.")


if __name__ == "__main__":
    main()

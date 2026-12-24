#!/usr/bin/env python3
"""Validate the packaged Android distribution marker and shared browser support.

Both editions include the in-app browser and eID website bridge. The Gradle
source set embeds the destination in a signed asset. Only the standard build
produces an Android App Bundle. This check also runs before signing, so APK
signature and application ID verification are separate release checks.
"""
import argparse
from pathlib import Path
import re
import struct
import sys
import zipfile
import zlib

WEB_VIEW = b'Landroid/webkit/WebView;'
EDITIONS = ('standard', 'appgallery')
MARKER = 'assets/esemnbun-edition.txt'
BRIDGE_FILES = ('md/moldsign/core/localhost.p12', 'md/moldsign/core/allowed-origins.properties')


def _loads_web_pages(dex):
    """Require a real WebView.loadUrl reference, not the portrait sandbox's package lookup."""
    if (not dex.startswith(b'dex\n') or len(dex) < 112 or
            struct.unpack_from('<III', dex, 32) != (len(dex), 112, 0x12345678)):
        raise ValueError('invalid DEX header')
    if WEB_VIEW not in dex:
        return False

    def table(header_offset, item_size):
        count, start = struct.unpack_from('<II', dex, header_offset)
        if count and (start < 112 or start + count * item_size > len(dex)):
            raise ValueError('invalid DEX table')
        return range(start, start + count * item_size, item_size)

    strings = table(56, 4)
    types = table(64, 4)
    methods = table(88, 8)

    def uint(offset):
        return struct.unpack_from('<I', dex, offset)[0]

    def matches(index, name):
        # Both identifiers are short ASCII strings with a one-byte ULEB128 length.
        return dex.startswith(bytes([len(name)]) + name + b'\0', uint(strings[index]))

    try:
        owners = {i for i, entry in enumerate(types) if matches(uint(entry), WEB_VIEW)}
        for entry in methods:
            owner, _, name = struct.unpack_from('<HHI', dex, entry)
            if owner in owners and matches(name, b'loadUrl'):
                return True
        return False
    except IndexError as error:
        raise ValueError('invalid DEX reference') from error


def edition(package):
    bundle = Path(package).suffix == '.aab'
    marker = 'base/' + MARKER if bundle else MARKER
    manifest = 'base/manifest/AndroidManifest.xml' if bundle else 'AndroidManifest.xml'
    resources = 'base/root/' if bundle else ''
    code_dir = 'base/dex/' if bundle else ''
    with zipfile.ZipFile(package) as archive:
        names = archive.namelist()
        if len(names) != len(set(names)):
            raise ValueError('duplicate package entries')
        if [name for name in names if name.endswith(MARKER)] != [marker]:
            raise ValueError('missing or ambiguous distribution marker')
        if archive.getinfo(marker).file_size > 32:
            raise ValueError('invalid distribution marker')
        value = archive.read(marker)
        found = next((name for name in EDITIONS if value == (name + '\n').encode('ascii')), None)
        if not found or (bundle and found != 'standard'):
            raise ValueError('invalid distribution marker')
        for name in [manifest, *(resources + path for path in BRIDGE_FILES)]:
            if name not in names or not archive.getinfo(name).file_size:
                raise ValueError(f'missing or empty package resource: {name}')
        if archive.testzip() is not None:
            raise ValueError('corrupt package entry')
        code = [name for name in names if re.fullmatch(code_dir + r'classes(?:[2-9]|[1-9][0-9]+)?\.dex', name)]
        if code_dir + 'classes.dex' not in code:
            raise ValueError('no DEX code in the base application')
        browser = False
        for name in code:
            if _loads_web_pages(archive.read(name)):
                browser = True
        if not browser:
            raise ValueError('missing in-app browser')
        return found


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('package', type=Path)
    parser.add_argument('--expect', choices=EDITIONS, required=True)
    args = parser.parse_args()
    try:
        found = edition(args.package)
    except (OSError, ValueError, zipfile.BadZipFile, zlib.error) as error:
        parser.exit(1, f'Android edition: {args.package.name}: {error}\n')
    if found != args.expect:
        parser.exit(1, f'Android edition: {args.package.name} is the {found} edition, expected {args.expect}\n')
    print(f'{args.package.name}: {found} edition with in-app browser and eID bridge resources')


if __name__ == '__main__':
    sys.exit(main())

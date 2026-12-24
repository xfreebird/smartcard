#!/usr/bin/env python3
"""Tell the two Android editions apart by the code inside a package.

The standard edition (Google Play, direct download) has the in-app browser. The AppGallery edition must not:
there every site opens in the phone's browser (PLAN.md D-20). Both editions use the isolated AndroidX
JavaScript sandbox to decode JPEG 2000 portraits. Its package lookup is the only permitted WebView method
in the browser-free edition. Reads the package only: it never builds, signs or uploads.
"""
import argparse
from pathlib import Path
import struct
import sys
import zipfile

WEB_VIEW = b'Landroid/webkit/WebView;'
SANDBOX_SERVICE = b'org.chromium.android_webview.js_sandbox.service.JsSandboxService0'
EDITIONS = {'standard': True, 'appgallery': False}


def _sandbox_lookup_only(dex):
    """Confirm the exact WebView method reference in the DEX tables, even after R8.

    Merely finding the sandbox strings is insufficient since the standard edition also
    includes the decoder. Any additional WebView method, including a constructor, fails.
    """
    if SANDBOX_SERVICE not in dex or not dex.startswith(b'dex\n'):
        return False

    def table(header_offset, item_size):
        count, start = struct.unpack_from('<II', dex, header_offset)
        if start < 112 or start + count * item_size > len(dex):
            raise ValueError('invalid DEX table')
        return range(start, start + count * item_size, item_size)

    def uint(offset):
        return struct.unpack_from('<I', dex, offset)[0]

    def matches(index, ascii_name):
        # These short ASCII identifiers have a one-byte ULEB128 length.
        return dex.startswith(bytes([len(ascii_name)]) + ascii_name + b'\0', uint(strings[index]))

    try:
        if uint(32) != len(dex) or uint(36) != 112 or uint(40) != 0x12345678:
            return False
        strings = table(56, 4)
        types = table(64, 4)
        prototypes = table(72, 12)
        methods = table(88, 8)
        web_types = [i for i, entry in enumerate(types) if matches(uint(entry), WEB_VIEW)]
        if len(web_types) != 1:
            return False
        found = False
        for entry in methods:
            owner, prototype, name = struct.unpack_from('<HHI', dex, entry)
            if owner != web_types[0]:
                continue
            if found or not matches(name, b'getCurrentWebViewPackage'):
                return False
            _, result, parameters = struct.unpack_from('<III', dex, prototypes[prototype])
            if parameters or not matches(uint(types[result]), b'Landroid/content/pm/PackageInfo;'):
                return False
            found = True
        return found
    except (IndexError, ValueError, struct.error):
        # A broken or unknown layout cannot establish the exception.
        return False


def has_in_app_browser(package):
    """Whether any DEX uses WebView beyond the sandbox package lookup."""
    with zipfile.ZipFile(package) as archive:
        code = [name for name in archive.namelist()
                if name.endswith('.dex') and name.rsplit('/', 1)[-1].startswith('classes')]
        if not code:
            raise ValueError('the package has no DEX code')
        for name in code:
            dex = archive.read(name)
            if WEB_VIEW in dex and not _sandbox_lookup_only(dex):
                return True
        return False


def edition(package):
    return 'standard' if has_in_app_browser(package) else 'appgallery'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('package', type=Path)
    parser.add_argument('--expect', choices=sorted(EDITIONS), required=True)
    args = parser.parse_args()
    try:
        found = edition(args.package)
    except (OSError, ValueError, zipfile.BadZipFile) as error:
        parser.exit(1, f'Android edition: {args.package.name}: {error}\n')
    if found != args.expect:
        parser.exit(1, f'Android edition: {args.package.name} is the {found} edition '
                       f'({"with" if EDITIONS[found] else "without"} the in-app browser), expected {args.expect}\n')
    print(f'{args.package.name}: {found} edition, {"with" if EDITIONS[found] else "without"} the in-app browser')


if __name__ == '__main__':
    sys.exit(main())

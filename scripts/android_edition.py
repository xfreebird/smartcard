#!/usr/bin/env python3
"""Tell the two Android editions apart by the code inside a package.

The standard edition (Google Play, direct download) has the in-app browser. The AppGallery edition must not:
there every site opens in the phone's browser (PLAN.md D-20). The in-app browser is the app's only use of
android.webkit.WebView and R8 never renames platform classes, so that type's descriptor in a DEX string table
shows which edition a package is. Reads the package only: it never builds, signs or uploads.
"""
import argparse
from pathlib import Path
import sys
import zipfile

WEB_VIEW = b'Landroid/webkit/WebView;'
EDITIONS = {'standard': True, 'appgallery': False}


def has_in_app_browser(package):
    """Whether the code of an APK or AAB refers to android.webkit.WebView."""
    with zipfile.ZipFile(package) as archive:
        code = [name for name in archive.namelist()
                if name.endswith('.dex') and name.rsplit('/', 1)[-1].startswith('classes')]
        if not code:
            raise ValueError('the package has no DEX code')
        return any(WEB_VIEW in archive.read(name) for name in code)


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

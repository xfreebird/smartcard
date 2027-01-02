#!/usr/bin/env python3
"""Describe the published release files that the downloads page links to on GitHub.

Nothing is downloaded and nothing is copied to the website. Every address written here is the
release file's own address, https://github.com/<repository>/releases/download/v<version>/<name>,
which GitHub redirects to the file. A release that lacks a platform keeps that platform's file
from the checked-in data, after the release it names has confirmed that the file is still there.
"""
import argparse
import json
from pathlib import Path
import re
import subprocess

REPOSITORY = 'xfreebird/smartcard'
RELEASES = f'https://github.com/{REPOSITORY}/releases/'
DOWNLOADS = RELEASES + 'download/'
# GitHub accepts no larger release file; a size outside this range is not a size GitHub reported.
LARGEST_FILE = 2 * 1024 ** 3
# x.y.z, or x.y.z.r for a package revision of x.y.z: the same apps in new packages (0.2.28.1).
STABLE_TAG = re.compile(r'v\d+\.\d+\.\d+(?:\.\d+)?')
FILE_NAME = re.compile(r'[A-Za-z0-9][A-Za-z0-9._-]{0,199}')
NAMED_VERSION = re.compile(r'[-_](\d+\.\d+\.\d+(?:\.\d+)?)(?=[._-])')
UNVERSIONED = ('SHA256SUMS.txt', 'eSemnBun-self-signed.cer')
LEGACY_WINDOWS = re.compile(r'esemnbun-windows7(?:-8-8\.1)?-\d+\.\d+\.\d+(?:-(?:x86|x64)\.msi|\.zip)', re.I)

parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
parser.add_argument('release', type=Path, help='GitHub releases/latest API response')
parser.add_argument('--out', type=Path, default=Path(__file__).resolve().parents[1] / 'src/data/release.json')
args = parser.parse_args()


def family(name):
    # The compatibility MSI must never replace a modern Windows MSI of the same architecture.
    if name.lower().startswith('esemnbun-windows7-'):
        return 'windows-legacy' if LEGACY_WINDOWS.fullmatch(name) else None
    if name.endswith('.dmg') or ('macos' in name and name.endswith('.tar.gz')): return 'macos'
    if name.endswith('.msi') or ('windows' in name and name.endswith('.zip')): return 'windows'
    if name.endswith('.apk'): return 'android'
    if name.endswith('.flatpak'): return 'flatpak'
    if name.endswith(('.deb', '.rpm', '.tar.gz')): return 'linux'
    return None


def offered(name):
    """Whether the page offers this release file. Package feeds and unknown files are left out."""
    return (isinstance(name, str) and not name.startswith('esemnbun-package-')
            and (family(name) is not None or name in UNVERSIONED))


def published_tag(candidate):
    """The tag of a published stable release of this repository, or None."""
    tag = candidate.get('tag_name')
    if not isinstance(tag, str) or not STABLE_TAG.fullmatch(tag):
        return None
    if candidate.get('draft') is not False or candidate.get('prerelease') is not False:
        return None
    return tag if candidate.get('html_url') == f'{RELEASES}tag/{tag}' else None


def link(source, tag):
    """What the page needs to know about one file of the release `tag`: name, address, size, SHA-256.

    The address is rebuilt from the repository, the tag and the name and must be the one GitHub lists.
    """
    name = source.get('name')
    if not isinstance(name, str) or not FILE_NAME.fullmatch(name):
        parser.error(f'Invalid download path for {name}')
    url = f'{DOWNLOADS}{tag}/{name}'
    named = NAMED_VERSION.search(name)
    if source.get('browser_download_url') != url or (named and named.group(1) != tag[1:]):
        parser.error('Unexpected release asset host or tag')
    size, digest = source.get('size'), source.get('digest')
    if source.get('state', 'uploaded') != 'uploaded' or type(size) is not int or not 0 < size <= LARGEST_FILE:
        parser.error(f'Incomplete release asset {tag}/{name}')
    if not isinstance(digest, str) or not re.fullmatch(r'sha256:[0-9a-f]{64}', digest):
        parser.error(f'No SHA-256 digest for {tag}/{name}')
    return {'name': name, 'url': url, 'size': size, 'sha256': digest[7:]}


release = json.loads(args.release.read_text())
tag = published_tag(release)
if tag is None:
    parser.error('Expected a published stable x.y.z or x.y.z.r release')
version = tag[1:]
releases = {tag: release}


def published(other):
    """The published stable release with the tag `other`, read once."""
    if other not in releases:
        try:
            found = json.loads(subprocess.check_output(['gh', 'api', f'repos/{REPOSITORY}/releases/tags/{other}']))
        except (OSError, subprocess.CalledProcessError, ValueError):
            parser.error(f'Could not read the published release {other}')
        if not isinstance(found, dict) or published_tag(found) != other:
            parser.error(f'No stable release {other}')
        releases[other] = found
    return releases[other]


def carried(entry):
    """A file kept from the checked-in data, confirmed by the release that its address names."""
    name, url = entry.get('name'), entry.get('url')
    if not isinstance(name, str) or not FILE_NAME.fullmatch(name) or not isinstance(url, str):
        parser.error(f'Invalid download path for {name}')
    address = re.fullmatch(re.escape(DOWNLOADS) + f'({STABLE_TAG.pattern})/' + re.escape(name), url)
    if not address:
        parser.error(f'Invalid download path for {name}')
    other = address.group(1)
    source = next((item for item in published(other).get('assets', []) if item.get('name') == name), None)
    if source is None:
        parser.error(f'No matching stable release asset for {other}/{name}')
    found = link(source, other)
    if (entry.get('size'), entry.get('sha256')) != (found['size'], found['sha256']):
        parser.error(f'Checked-in size or SHA-256 differs from the published asset {other}/{name}')
    return found


def package(name):
    """Platform, format and architecture of an installer name: the page offers one file for each."""
    kind = family(name)
    if not kind:
        return None
    platform = 'linux' if kind in ('flatpak', 'linux') else kind
    if kind == 'linux' and (name.startswith('esemnbun-cli') or name.endswith('.tar.gz')):
        platform = 'linux-cli'
    return (platform, 'TAR.GZ' if name.endswith('.tar.gz') else name.rsplit('.', 1)[1].upper(),
            'x64' if re.search(r'amd64|x86_64|x64', name) else
            'ARM64' if re.search(r'aarch64|arm64', name) else
            'x86' if re.search(r'(?:^|[-_.])x86(?:[-_.]|$)', name) else
            'x86 / x64' if kind == 'windows-legacy' and name.endswith('.zip') else
            'Apple silicon / Intel' if kind == 'macos' else None)


def describe(asset):
    kind = package(asset['name'])
    if not kind:
        return asset
    named = NAMED_VERSION.search(asset['name'])
    return {**asset, 'platform': kind[0],
            'version': named.group(1) if named else asset['url'][len(DOWNLOADS) + 1:].split('/')[0],
            'format': kind[1], 'architecture': kind[2]}


def version_key(entry):
    named = NAMED_VERSION.search(entry['name']) if isinstance(entry.get('name'), str) else None
    return tuple(map(int, named.group(1).split('.'))) if named else (0, 0, 0)


manifest = Path(__file__).resolve().parents[1] / 'src/data/release.json'
previous = json.loads((args.out if args.out.exists() else manifest).read_text())

assets = [link(source, tag) for source in release['assets'] if offered(source.get('name'))]
if len({asset['name'] for asset in assets}) != len(assets):
    parser.error('A release asset is listed twice')
current_packages = {package(asset['name']) for asset in assets}
# A release without a platform keeps that platform's newest earlier file.
for entry in sorted(previous['assets'], key=version_key, reverse=True):
    kind = package(entry['name']) if isinstance(entry.get('name'), str) else None
    if kind is not None and kind not in current_packages:
        assets.append(carried(entry))
        current_packages.add(kind)

args.out.parent.mkdir(parents=True, exist_ok=True)
args.out.write_text(json.dumps({**previous, 'version': version, 'url': release['html_url'],
                               'assets': [describe(asset) for asset in assets]}, ensure_ascii=False, indent=2) + '\n')
sources = sorted({asset['url'][len(DOWNLOADS):].split('/')[0] for asset in assets})
print(f'Linked {len(assets)} release files on GitHub from {", ".join(sources)}; nothing was copied')

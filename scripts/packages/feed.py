#!/usr/bin/env python3
"""What a release must hold before the package feeds on esemnbun.md are rebuilt from it.

The feeds are the signed APT and RPM repositories (desktop app and CLI) and the package definitions
(Homebrew, Scoop, Chocolatey, Arch). Two kinds of release feed them:

  x.y.z     a release of every platform. The repositories take its Linux packages and the definitions
            are written from its three CLI archives.
  x.y.z.r   a package revision of x.y.z: the same apps in new packages (0.2.28.1). The repositories take
            its Linux packages; the definitions and the Chocolatey package stay the ones published with
            x.y.z, and the CLI archives they name under downloads/ are taken from x.y.z again.

  feed.py select release.json [base.json]   lines for $GITHUB_OUTPUT: ready, tag, base_tag, revision, arm64
  feed.py base-tag release.json             the tag of the release the definitions belong to
  feed.py fetch release.json NAME FILE      one release file, written once its SHA-256 is the listed one
"""
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys

REPOSITORY = 'xfreebird/smartcard'
VERSION = re.compile(r'\d+\.\d+\.\d+(?:\.\d+)?')
# RPM architecture, then Debian's name for it.
ARCHITECTURES = {'x86_64': 'amd64', 'aarch64': 'arm64'}
# The first version with ARM64 packages. From it on they are required: a release without them would
# take the repository of the people on ARM64 away.
ARM64_SINCE = (0, 2, 28, 1)
DEFINITIONS = 'esemnbun-package-definitions.zip'
REPOSITORIES = 'esemnbun-package-repositories.tar.gz'


def order(version):
    """0.2.28 < 0.2.28.1 < 0.2.29."""
    return tuple(map(int, version.split('.')))


def stable_version(release):
    """The version of a published stable release, or None."""
    tag = release.get('tag_name')
    if not isinstance(tag, str) or not tag.startswith('v') or not VERSION.fullmatch(tag[1:]):
        return None
    if release.get('draft') is not False or release.get('prerelease') is not False:
        return None
    return tag[1:]


def base_version(version):
    """The version whose CLI archives and definitions a release uses: its own, or x.y.z for x.y.z.r."""
    return '.'.join(version.split('.')[:3])


def is_revision(version):
    return version != base_version(version)


def architectures(version):
    return ['x86_64'] + (['aarch64'] if order(version) >= ARM64_SINCE else [])


def rpm_packages(version, architecture):
    return [f'esemnbun-{version}-1.{architecture}.rpm', f'esemnbun-cli-{version}-1.{architecture}.rpm']


def deb_packages(version, architecture):
    debian = ARCHITECTURES[architecture]
    return [f'esemnbun_{version}-1_{debian}.deb', f'esemnbun-cli_{version}-1_{debian}.deb']


def linux_archive(version, architecture):
    return f'esemnbun-{version}-linux-{architecture}.tar.gz'


def linux_files(version):
    """Every Linux file the repositories are built from."""
    return [name for architecture in architectures(version)
            for name in rpm_packages(version, architecture) + deb_packages(version, architecture)
            + [linux_archive(version, architecture)]]


def definition_files(version):
    """The CLI archives that the definitions of `version` (x.y.z) name under downloads/v<version>/."""
    return ([f'esemnbun-{version}-macos-universal.tar.gz', f'esemnbun-cli-{version}-windows-x64.zip']
            + [linux_archive(version, architecture) for architecture in architectures(version)])


def chocolatey_package(version):
    return f'esemnbun-cli.{base_version(version)}.nupkg'


def names(release):
    return {asset.get('name') for asset in release.get('assets', [])}


def missing(release, base=None):
    """The files still to be published before the feeds can be rebuilt from `release`, sorted.

    `base` is the release of x.y.z for a revision x.y.z.r; it must already carry its own feeds.
    """
    version = stable_version(release)
    if version is None:
        raise ValueError('Expected a published stable x.y.z or x.y.z.r release')
    absent = set(linux_files(version)) - names(release)
    if not is_revision(version):
        return sorted(absent | (set(definition_files(version)) - names(release)))
    if base is None or stable_version(base) != base_version(version):
        return sorted(absent | {f'release v{base_version(version)}'})
    earlier = set(definition_files(base_version(version))) | {DEFINITIONS, chocolatey_package(version)}
    return sorted(absent | {f'v{base_version(version)}/{name}' for name in earlier - names(base)})


def download(release, name):
    """One file of a release, once its address and SHA-256 are the ones this repository's release lists."""
    tag = release['tag_name']
    asset = next((item for item in release.get('assets', []) if item.get('name') == name), None)
    url = f'https://github.com/{REPOSITORY}/releases/download/{tag}/{name}'
    if (asset is None or asset.get('browser_download_url') != url
            or not re.fullmatch(r'sha256:[0-9a-f]{64}', str(asset.get('digest')))):
        raise SystemExit(f'Invalid asset metadata: {tag}/{name}')
    data = subprocess.check_output(['gh', 'api', asset['url'], '-H', 'Accept: application/octet-stream'])
    if 'sha256:' + hashlib.sha256(data).hexdigest() != asset['digest']:
        raise SystemExit(f'Asset digest mismatch: {tag}/{name}')
    return data


def main(arguments):
    if len(arguments) < 2 or arguments[0] not in ('select', 'base-tag', 'fetch'):
        raise SystemExit(__doc__)
    release = json.loads(Path(arguments[1]).read_text())
    if arguments[0] == 'fetch':
        if len(arguments) != 4 or stable_version(release) is None:
            raise SystemExit(__doc__)
        Path(arguments[3]).write_bytes(download(release, arguments[2]))
        return
    version = stable_version(release)
    if version is None:
        raise SystemExit('Expected a published stable x.y.z or x.y.z.r release')
    if arguments[0] == 'base-tag':
        print('v' + base_version(version))
        return
    base = json.loads(Path(arguments[2]).read_text()) if len(arguments) > 2 else None
    waiting = missing(release, base)
    print(f'ready={str(not waiting).lower()}')
    print(f'tag={release["tag_name"]}')
    print(f'base_tag=v{base_version(version)}')
    print(f'revision={str(is_revision(version)).lower()}')
    print(f'arm64={str("aarch64" in architectures(version)).lower()}')
    if waiting:
        print('Waiting for remaining release artifacts: ' + ', '.join(waiting), file=sys.stderr)


if __name__ == '__main__':
    main(sys.argv[1:])

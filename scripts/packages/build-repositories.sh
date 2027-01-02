#!/usr/bin/env bash
# Build the signed APT and RPM repositories (desktop app and CLI, every architecture the release has)
# from verified published assets.
#   build-repositories.sh release.json <output> [base.json]
# base.json is the release of x.y.z when release.json is a package revision x.y.z.r (scripts/packages/feed.py):
# the CLI archives under downloads/ and the version that package managers are told stay those of x.y.z.
set -euo pipefail
release_json="$1"
repo_out="$2"
base_json="${3:-$1}"
here="$(cd "$(dirname "$0")" && pwd)"
: "${GNUPGHOME:?Set an isolated signing key directory}"
: "${PACKAGE_SIGNING_FINGERPRINT:?Set the expected signing fingerprint}"
mkdir -p "$repo_out/apt/pool/main/e/esemnbun" "$repo_out/rpm"
python3 - "$release_json" "$repo_out" "$base_json" "$here" <<'PY'
import json,sys
from pathlib import Path
sys.path.insert(0,sys.argv[4])
import feed
r=json.load(open(sys.argv[1]));base=json.load(open(sys.argv[3]));out=Path(sys.argv[2])
v=feed.stable_version(r)
if v is None:raise SystemExit('Expected stable published release')
b=feed.base_version(v)
if feed.stable_version(base)!=b:raise SystemExit('The definitions release is not the base of this release')
if feed.missing(r,base):raise SystemExit('Incomplete release: '+', '.join(feed.missing(r,base)))
body=feed.download
for architecture in feed.architectures(v):
 (out/'rpm'/architecture).mkdir(parents=True,exist_ok=True)
 for name in feed.rpm_packages(v,architecture):(out/'rpm'/architecture/name).write_bytes(body(r,name))
 for name in feed.deb_packages(v,architecture):(out/'apt/pool/main/e/esemnbun'/name).write_bytes(body(r,name))
# Published definitions name these files on the website (PLAN.md X-19).
downloads=out/'downloads'/('v'+b);downloads.mkdir(parents=True,exist_ok=True)
for name in feed.definition_files(b):(downloads/name).write_bytes(body(base,name))
(downloads/'LICENSE').write_bytes(Path('LICENSE').read_bytes())
# `version` is what Homebrew, Scoop and the definitions are told; `packages` is what APT and DNF install.
(out/'version.json').write_text(json.dumps({'version':b,'packages':v}))
(out/'architectures.txt').write_text(''.join(a+' '+feed.ARCHITECTURES[a]+'\n' for a in feed.architectures(v)))
PY
gpg --batch --armor --export "$PACKAGE_SIGNING_FINGERPRINT" > "$repo_out/signing-key.asc"
gpg --batch --export "$PACKAGE_SIGNING_FINGERPRINT" > "$repo_out/signing-key.gpg"
rpm_architectures=()
deb_architectures=()
while read -r rpm_architecture deb_architecture; do
 rpm_architectures+=("$rpm_architecture")
 deb_architectures+=("$deb_architecture")
done < "$repo_out/architectures.txt"
rm "$repo_out/architectures.txt"
(
 cd "$repo_out/apt"
 for architecture in "${deb_architectures[@]}"; do
  mkdir -p "dists/stable/main/binary-$architecture"
  dpkg-scanpackages --multiversion --arch "$architecture" pool /dev/null > "dists/stable/main/binary-$architecture/Packages"
  # An architecture without its two packages must never be published as an empty index.
  test "$(grep -c '^Package: ' "dists/stable/main/binary-$architecture/Packages")" -eq 2
  gzip -n -9 -c "dists/stable/main/binary-$architecture/Packages" > "dists/stable/main/binary-$architecture/Packages.gz"
 done
 apt-ftparchive -o APT::FTPArchive::Release::Origin=eSemnBun \
   -o APT::FTPArchive::Release::Label=eSemnBun \
   -o APT::FTPArchive::Release::Suite=stable -o APT::FTPArchive::Release::Codename=stable \
   -o "APT::FTPArchive::Release::Architectures=${deb_architectures[*]}" -o APT::FTPArchive::Release::Components=main \
   release dists/stable > dists/stable/Release
 # Refresh weekly; expired metadata is rejected instead of silently trusted forever.
 printf 'Valid-Until: %s\n' "$(date -u -d '+90 days' -R)" >> dists/stable/Release
 gpg --batch --yes --local-user "$PACKAGE_SIGNING_FINGERPRINT" --digest-algo SHA256 --clearsign -o dists/stable/InRelease dists/stable/Release
 gpg --batch --yes --local-user "$PACKAGE_SIGNING_FINGERPRINT" --digest-algo SHA256 --armor --detach-sign -o dists/stable/Release.gpg dists/stable/Release
)
for architecture in "${rpm_architectures[@]}"; do
 for package in "$repo_out/rpm/$architecture"/*.rpm; do
  rpmsign --define "_gpg_name $PACKAGE_SIGNING_FINGERPRINT" --define "_gpg_path $GNUPGHOME" --define '__gpg /usr/bin/gpg' --addsign "$package"
 done
 createrepo_c "$repo_out/rpm/$architecture"
 gpg --batch --yes --local-user "$PACKAGE_SIGNING_FINGERPRINT" --digest-algo SHA256 --armor --detach-sign "$repo_out/rpm/$architecture/repodata/repomd.xml"
 gpg --verify "$repo_out/rpm/$architecture/repodata/repomd.xml.asc" "$repo_out/rpm/$architecture/repodata/repomd.xml"
done
# $basearch: one file for every architecture. The section was [esemnbun-cli] while the repository held the CLI
# alone; a computer that still has that file reads the same address and finds the desktop app there too.
cat > "$repo_out/esemnbun.repo" <<'REPO'
[esemnbun]
name=eSemnBun
baseurl=https://esemnbun.md/packages/rpm/$basearch
enabled=1
gpgcheck=1
repo_gpgcheck=1
gpgkey=https://esemnbun.md/packages/signing-key.asc
REPO
gpg --verify "$repo_out/apt/dists/stable/Release.gpg" "$repo_out/apt/dists/stable/Release"
printf '%s\n' "$PACKAGE_SIGNING_FINGERPRINT" > "$repo_out/signing-key-fingerprint.txt"

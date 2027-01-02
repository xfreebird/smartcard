#!/usr/bin/env python3
"""Fetch the release's digest-verified, signed package feeds for Pages.

Installers and the Chocolatey package are not copied: the downloads page links to them on GitHub.
What is staged is what package managers read under esemnbun.md/packages: the signed APT and RPM
repositories (desktop app and CLI, every architecture) with their key and, because definitions that are
already published name them there, the files under downloads/<tag>/ of the current packaged release and
of the two before it. A package revision x.y.z.r brings new repositories and keeps the definitions and
the Chocolatey package published with x.y.z (feed.py).
"""
import argparse,hashlib,io,json,re,shutil,subprocess,tarfile,tempfile,zipfile
from pathlib import Path
root=Path(__file__).resolve().parents[2]
import feed
parser=argparse.ArgumentParser(description=__doc__.splitlines()[0])
parser.add_argument('release',type=Path)
parser.add_argument('--destination',type=Path,default=root/'website/static/packages')
args=parser.parse_args()
repository='xfreebird/smartcard'
name='esemnbun-package-repositories.tar.gz';definitions='esemnbun-package-definitions.zip'
def version_of(r):
 """The version of a published stable release (x.y.z, or x.y.z.r for a package revision), or None."""
 return feed.stable_version(r)
def definitions_of(r):
 """The release whose definitions and Chocolatey package belong to r: itself, or x.y.z for a revision x.y.z.r."""
 v=version_of(r)
 if v is None:return None
 if not feed.is_revision(v):return r
 return next((o for o in releases if o.get('tag_name')=='v'+feed.base_version(v) and version_of(o) is not None),None)
def complete(r):
 source=definitions_of(r)
 return (source is not None and name in {a.get('name') for a in r.get('assets',[])}
  and {definitions,feed.chocolatey_package(version_of(r))}<={a.get('name') for a in source.get('assets',[])})
def listed(r,wanted):
 """One file of a release, once its address, size and digest are the ones this repository's release must list."""
 a=next(a for a in r['assets'] if a.get('name')==wanted)
 url=f'https://github.com/{repository}/releases/download/{r["tag_name"]}/{wanted}'
 sized=type(a.get('id')) is int and type(a.get('size')) is int and a['size']>0
 if a.get('browser_download_url')!=url or not sized or not re.fullmatch(r'sha256:[0-9a-f]{64}',str(a.get('digest'))):
  raise SystemExit(f'Invalid release asset metadata: {r["tag_name"]}/{wanted}')
 return a
def body(a,what):
 data=subprocess.check_output(['gh','api',f'repos/{repository}/releases/assets/{a["id"]}','-H','Accept: application/octet-stream'])
 if len(data)!=a['size'] or a['digest']!='sha256:'+hashlib.sha256(data).hexdigest():raise SystemExit(f'{what} digest mismatch')
 return data
release=json.loads(args.release.read_text())
# Partial platform releases must not remove the last working public package feeds.
releases=json.loads(subprocess.check_output(['gh','api',f'repos/{repository}/releases?per_page=100']))
if not complete(release):
 release=next((r for r in releases if complete(r)),None)
 if release is None:
  print('No complete package release is available yet.');raise SystemExit(0)
tag=release['tag_name'];version=tag[1:];base=feed.base_version(version);source=definitions_of(release)
# Every description is checked before the first file is asked for.
# The Chocolatey package stays on GitHub: only its address, size and digest are read, for the downloads page.
chocolatey=listed(source,feed.chocolatey_package(version))
described=[listed(release,name),listed(source,definitions)]
repositories=body(described[0],'Repository archive')
published=body(described[1],'Package definitions')
with tempfile.TemporaryDirectory() as tmp:
 staging=Path(tmp)
 with tarfile.open(fileobj=io.BytesIO(repositories),mode='r:gz') as archive:
  if not all(m.name=='packages' or m.name.startswith('packages/') for m in archive.getmembers()):raise SystemExit('Unexpected file in the repository archive')
  archive.extractall(staging,filter='data')
 keyring=staging/'trusted.gpg'
 subprocess.run(['gpg','--batch','--dearmor','--output',str(keyring),str(root/'distribution/packages/signing-key.asc')],check=True)
 repo=staging/'packages'
 # One RPM repository for each architecture, x86_64 always.
 architectures=[a for a in feed.ARCHITECTURES if (repo/'rpm'/a).is_dir()]
 if 'x86_64' not in architectures or {p.name for p in (repo/'rpm').iterdir()}-set(architectures):
  raise SystemExit('Unexpected architecture in the RPM repository')
 for signature,payload in [('apt/dists/stable/Release.gpg','apt/dists/stable/Release')]+[
   (f'rpm/{a}/repodata/repomd.xml.asc',f'rpm/{a}/repodata/repomd.xml') for a in architectures]:
  subprocess.run(['gpgv','--keyring',str(keyring),str(repo/signature),str(repo/payload)],check=True)
 # The Homebrew and Scoop updater reads version.json, then the definitions it names: both must be one release.
 # `packages` is the version APT and DNF install: the release itself, also when it is a revision of `version`.
 stated=json.loads((repo/'version.json').read_text())
 if (stated.get('version')!=base or stated.get('packages',stated.get('version'))!=version
   or stated.get('definitions_sha256')!=hashlib.sha256(published).hexdigest()):
  raise SystemExit('Package definitions do not belong to the repository archive')
 # What the repositories hold, for the install commands on the Downloads page: package names by architecture.
 offered={'version':version,
  'rpm':{a:sorted({p.name.rsplit('-',2)[0] for p in (repo/'rpm'/a).glob('*.rpm')}) for a in architectures},
  'apt':{d:names for d in feed.ARCHITECTURES.values()
   if (names:=sorted({p.name.split('_')[0] for p in (repo/'apt').rglob(f'*_{d}.deb')}))}}
 if 'esemnbun-cli' not in offered['rpm']['x86_64'] or 'esemnbun-cli' not in offered['apt'].get('amd64',[]):
  raise SystemExit('The repositories do not hold the command line for x86-64')
 destination=args.destination
 if destination.exists():shutil.rmtree(destination)
 shutil.copytree(repo,destination)
shutil.copyfile(root/'distribution/packages/index.html',destination/'index.html')
print('Verified signed package repositories staged for Pages')

(destination/'downloads'/('v'+base)).mkdir(parents=True,exist_ok=True)
(destination/'downloads'/('v'+base)/definitions).write_bytes(published)
with zipfile.ZipFile(io.BytesIO(published)) as z:
 pkgbuild=z.read('arch/PKGBUILD')
(destination/'PKGBUILD').write_bytes(pkgbuild)
# The architectures the Arch definition names, x86_64 alone until a definition says otherwise.
named=re.search(rb"^arch=\(([^)]*)\)$",pkgbuild,re.M)
offered['pkgbuild']=[a for a in feed.ARCHITECTURES if named and f"'{a}'".encode() in named.group(1)] or ['x86_64']
for contract in ('cli.md','mcp.md'):shutil.copyfile(root/'spec'/contract,destination/contract)
(root/'website/src/data/package-release.json').write_text(json.dumps({'version':base,'chocolatey':{
 'name':chocolatey['name'],'url':chocolatey['browser_download_url'],'size':chocolatey['size'],'sha256':chocolatey['digest'][7:]},
 'linux':offered},indent=2)+'\n')

# Definitions published for the two packaged versions before this one still name their files here.
previous,seen=[],{base}
for older in releases:
 if not complete(older) or feed.base_version(version_of(older)) in seen:continue
 seen.add(feed.base_version(version_of(older)));previous.append(older)
 if len(previous)==2:break
for older in previous:
 data=body(listed(older,name),'Repository archive')
 folder='v'+feed.base_version(version_of(older))
 prefix='packages/downloads/'+folder+'/'
 with tarfile.open(fileobj=io.BytesIO(data),mode='r:gz') as archive:
  for member in archive.getmembers():
   if member.isfile() and member.name.startswith(prefix) and re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._-]*',member.name[len(prefix):]):
    target=destination/'downloads'/folder/member.name[len(prefix):]
    target.parent.mkdir(parents=True,exist_ok=True)
    target.write_bytes(archive.extractfile(member).read())

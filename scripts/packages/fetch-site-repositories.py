#!/usr/bin/env python3
"""Fetch the release's digest-verified, signed package feeds for Pages.

Installers and the Chocolatey package are not copied: the downloads page links to them on GitHub.
What is staged is what package managers read under esemnbun.md/packages: the signed APT and RPM
repositories with their key and, because definitions that are already published name them there, the
files under downloads/<tag>/ of the current packaged release and of the two before it.
"""
import argparse,hashlib,io,json,re,shutil,subprocess,tarfile,tempfile,zipfile
from pathlib import Path
root=Path(__file__).resolve().parents[2]
parser=argparse.ArgumentParser(description=__doc__.splitlines()[0])
parser.add_argument('release',type=Path)
parser.add_argument('--destination',type=Path,default=root/'website/static/packages')
args=parser.parse_args()
repository='xfreebird/smartcard'
name='esemnbun-package-repositories.tar.gz';definitions='esemnbun-package-definitions.zip'
def version_of(r):
 """The version of a published stable release, or None."""
 tag=r.get('tag_name')
 stable=isinstance(tag,str) and re.fullmatch(r'v\d+\.\d+\.\d+',tag) and r.get('draft') is False and r.get('prerelease') is False
 return tag[1:] if stable else None
def complete(r):
 v=version_of(r)
 return v is not None and {name,definitions,f'esemnbun-cli.{v}.nupkg'}<={a.get('name') for a in r.get('assets',[])}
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
tag=release['tag_name'];version=tag[1:]
# Every description is checked before the first file is asked for.
# The Chocolatey package stays on GitHub: only its address, size and digest are read, for the downloads page.
chocolatey=listed(release,f'esemnbun-cli.{version}.nupkg')
described=[listed(release,name),listed(release,definitions)]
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
 for signature,payload in [('apt/dists/stable/Release.gpg','apt/dists/stable/Release'),('rpm/x86_64/repodata/repomd.xml.asc','rpm/x86_64/repodata/repomd.xml')]:
  subprocess.run(['gpgv','--keyring',str(keyring),str(repo/signature),str(repo/payload)],check=True)
 # The Homebrew and Scoop updater reads version.json, then the definitions it names: both must be one release.
 stated=json.loads((repo/'version.json').read_text())
 if stated.get('version')!=version or stated.get('definitions_sha256')!=hashlib.sha256(published).hexdigest():
  raise SystemExit('Package definitions do not belong to the repository archive')
 destination=args.destination
 if destination.exists():shutil.rmtree(destination)
 shutil.copytree(repo,destination)
shutil.copyfile(root/'distribution/packages/index.html',destination/'index.html')
print('Verified signed package repositories staged for Pages')

(destination/'downloads'/tag).mkdir(parents=True,exist_ok=True)
(destination/'downloads'/tag/definitions).write_bytes(published)
with zipfile.ZipFile(io.BytesIO(published)) as z:
 (destination/'PKGBUILD').write_bytes(z.read('arch/PKGBUILD'))
for contract in ('cli.md','mcp.md'):shutil.copyfile(root/'spec'/contract,destination/contract)
(root/'website/src/data/package-release.json').write_text(json.dumps({'version':version,'chocolatey':{
 'name':chocolatey['name'],'url':chocolatey['browser_download_url'],'size':chocolatey['size'],'sha256':chocolatey['digest'][7:]}},indent=2)+'\n')

# Definitions published for the two packaged versions before this one still name their files here.
previous=[r for r in releases if complete(r) and r['tag_name']!=tag][:2]
for older in previous:
 data=body(listed(older,name),'Repository archive')
 prefix='packages/downloads/'+older['tag_name']+'/'
 with tarfile.open(fileobj=io.BytesIO(data),mode='r:gz') as archive:
  for member in archive.getmembers():
   if member.isfile() and member.name.startswith(prefix) and re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._-]*',member.name[len(prefix):]):
    target=destination/'downloads'/older['tag_name']/member.name[len(prefix):]
    target.parent.mkdir(parents=True,exist_ok=True)
    target.write_bytes(archive.extractfile(member).read())

#!/usr/bin/env python3
"""Generate CLI package-manager definitions from immutable release asset digests."""
import argparse, hashlib, json, re
from pathlib import Path
from xml.sax.saxutils import escape
import feed

p=argparse.ArgumentParser();p.add_argument('release',type=Path);p.add_argument('--out',type=Path,required=True);a=p.parse_args()
r=json.loads(a.release.read_text());v=r['tag_name'].removeprefix('v')
if not re.fullmatch(r'\d+\.\d+\.\d+',v) or r.get('draft') or r.get('prerelease'):p.error('Expected stable published release')
assets={x['name']:x for x in r['assets']}
def asset(name):
 x=assets[name];url=x['browser_download_url'];digest=x.get('digest','')
 if url!=f'https://github.com/xfreebird/smartcard/releases/download/v{v}/{name}' or not re.fullmatch(r'sha256:[0-9a-f]{64}',digest):raise ValueError('Untrusted asset URL or missing digest: '+name)
 return f'https://esemnbun.md/packages/downloads/v{v}/{name}',digest[7:]
def write(name,s):
 f=a.out/name;f.parent.mkdir(parents=True,exist_ok=True);f.write_text(s)
mac,mh=asset(f'esemnbun-{v}-macos-universal.tar.gz')
win,wh=asset(f'esemnbun-cli-{v}-windows-x64.zip')
linux,lh=asset(f'esemnbun-{v}-linux-x86_64.tar.gz')
# ARM64 from the first release that has the archive (feed.ARM64_SINCE).
arm=asset(feed.linux_archive(v,'aarch64')) if 'aarch64' in feed.architectures(v) else None
arch_names="'x86_64' 'aarch64'" if arm else "'x86_64'"
license_source=f"'LICENSE::https://esemnbun.md/packages/downloads/v{v}/LICENSE'"
if arm:
 # makepkg takes the archive of the computer's architecture; the licence is the same for both.
 arch_sources=f"""source=({license_source})
source_x86_64=('{linux}')
source_aarch64=('{arm[0]}')
sha256sums=('LICENSE_HASH')
sha256sums_x86_64=('{lh}')
sha256sums_aarch64=('{arm[1]}')"""
else:
 arch_sources=f"""source=('{linux}' {license_source})
sha256sums=('{lh}' 'LICENSE_HASH')"""
write('esemnbun-cli.rb',f'''class EsemnbunCli < Formula
  desc "Sign and verify documents with a Moldovan electronic ID card"
  homepage "https://esemnbun.md"
  url "{mac}"
  version "{v}"
  sha256 "{mh}"
  license "MIT"

  depends_on :macos
  on_macos do
    depends_on macos: :sequoia
  end

  def install
    libexec.install "esemnbun"
    libexec.install "MoldSign_MoldSignKit.bundle" if File.directory?("MoldSign_MoldSignKit.bundle")
    bin.install_symlink libexec/"esemnbun"
  end

  def caveats
    <<~EOS
      Signing requires a compatible reader and card.
      For MCP, enable the local server in the eSemnBun Mac app.
    EOS
  end

  test do
    assert_match "esemnbun", shell_output("#{{bin}}/esemnbun --version")
  end
end
''')
write('bucket/esemnbun-cli.json',json.dumps({'version':v,'description':'eSemnBun card reader CLI','homepage':'https://esemnbun.md','license':'MIT','architecture':{'64bit':{'url':win,'hash':wh}},'bin':'esemnbun.exe','checkver':{'url':'https://esemnbun.md/packages/version.json','jsonpath':'$.version'},'autoupdate':{'architecture':{'64bit':{'url':'https://esemnbun.md/packages/downloads/v$version/esemnbun-cli-$version-windows-x64.zip'}}}},indent=2)+'\n')
write('chocolatey/esemnbun-cli.nuspec',f'''<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://schemas.microsoft.com/packaging/2015/06/nuspec.xsd"><metadata>
<id>esemnbun-cli</id><version>{v}</version><title>eSemnBun CLI</title>
<authors>Nicolae Ghimbovschi</authors><owners>xfreebird</owners>
<projectUrl>https://esemnbun.md</projectUrl><licenseUrl>https://esemnbun.md/packages/downloads/v{v}/LICENSE</licenseUrl>
<requireLicenseAcceptance>false</requireLicenseAcceptance>
<projectSourceUrl>https://github.com/xfreebird/smartcard</projectSourceUrl>
<bugTrackerUrl>https://github.com/xfreebird/smartcard/issues</bugTrackerUrl>
<tags>esemnbun cli signing smartcard</tags><summary>eSemnBun card reader CLI</summary>
<description>Sign with a Moldovan electronic ID card and a compatible card reader. Windows x64 only.</description>
<releaseNotes>https://github.com/xfreebird/smartcard/releases/tag/v{v}</releaseNotes>
</metadata><files><file src="tools\\**" target="tools" /></files></package>
''')
license_path=Path(__file__).resolve().parents[2]/'LICENSE';license_hash=hashlib.sha256(license_path.read_bytes()).hexdigest()
write('arch/PKGBUILD',f'''# Maintainer: Nicolae Ghimbovschi <xfreebird@gmail.com>
pkgname=esemnbun-cli-bin
pkgver={v}
pkgrel=1
pkgdesc='eSemnBun card reader CLI'
arch=({arch_names})
url='https://esemnbun.md'
license=('MIT')
depends=('glibc>=2.39' 'openssl' 'pcsclite' 'curl' 'zlib' 'gdk-pixbuf2')
optdepends=('ccid: USB card reader driver')
provides=('esemnbun-cli')
conflicts=('esemnbun-cli')
{arch_sources.replace('LICENSE_HASH',license_hash)}
package() {{
  install -Dm755 "esemnbun-$pkgver/esemnbun" "$pkgdir/usr/bin/esemnbun"
  if [[ -d "esemnbun-$pkgver/PDFStamp" ]]; then
    install -Dm644 -t "$pkgdir/usr/share/moldsign-cli/PDFStamp" "esemnbun-$pkgver/PDFStamp/"*
  fi
  install -Dm644 "esemnbun-$pkgver/share/moldsign/localhost.p12" "$pkgdir/usr/share/moldsign-cli/localhost.p12"
  install -Dm644 "esemnbun-$pkgver/esemnbun-server.service" "$pkgdir/usr/lib/systemd/user/esemnbun-server.service"
  install -Dm644 LICENSE "$pkgdir/usr/share/licenses/$pkgname/LICENSE"
}}
''')
print('Generated Homebrew, Scoop, Chocolatey and Arch definitions for',v)

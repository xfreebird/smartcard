import React from 'react';
import Link from '@docusaurus/Link';
import useText from '../i18n/useText';
import CodeBlock from '@theme/CodeBlock';
import useDocusaurusContext from '@docusaurus/useDocusaurusContext';
import packages from '../data/package-release.json';

const fingerprint='F807 5499 A4B3 11BA 30E5 3156 E562 2B86 C828 0D0B';
const architectureNames={x86_64:'x86-64',amd64:'x86-64',aarch64:'ARM64',arm64:'ARM64'};
// Each name once, without spreading a Set: the site's browser build turns such a spread into a list that holds
// the set, and the page printed "[object Set]" after the 0.2.28.1 release. The server-rendered page and the
// tests run the source as written and did not show it (tests/components.test.mjs keeps watch).
const unique=list=>list.filter((item,index)=>list.indexOf(item)===index);
// What a repository offers: {architecture: [package names]}, as the website build read it from the published
// repositories (package-release.json). The commands on the page name only what is really there.
export function repositoryOffer(lists){
 const offered=Object.entries(lists||{}).filter(([architecture,names])=>architectureNames[architecture]&&names.length);
 return {
  architectures:unique(offered.map(([architecture])=>architectureNames[architecture])),
  has:name=>offered.length>0&&offered.every(([,names])=>names.includes(name)),
  only:architecture=>offered.length===1&&offered[0][0]===architecture,
 };
}
export default function PackageDownloads({platform,feed=packages.linux}){
 const t=useText();
 const {i18n:{currentLocale}}=useDocusaurusContext();
 const text=(en,ro,ru)=>({en,ro,ru}[currentLocale]||en);
 // Before the repositories held the desktop app they held the CLI for x86-64 alone.
 const apt=repositoryOffer(feed?.apt||{amd64:['esemnbun-cli']});
 const rpm=repositoryOffer(feed?.rpm||{x86_64:['esemnbun-cli']});
 // The architectures the published PKGBUILD names.
 const pkgbuild=unique((feed?.pkgbuild||['x86_64']).map(architecture=>architectureNames[architecture]).filter(Boolean));
 const contents=offer=>offer.has('esemnbun')?text('Desktop app and CLI','Aplicație desktop și CLI','Настольное приложение и CLI'):'CLI';
 const names=offer=>offer.has('esemnbun')?'esemnbun esemnbun-cli':'esemnbun-cli';
 const both=offer=>offer.has('esemnbun')&&<p>{text('esemnbun is the desktop app and esemnbun-cli the command line. Install one or both; they update with the system.','esemnbun este aplicația desktop, iar esemnbun-cli este linia de comandă. Instalează una sau ambele; se actualizează odată cu sistemul.','esemnbun — настольное приложение, esemnbun-cli — командная строка. Установите одно или оба; они обновляются вместе с системой.')}</p>;
 // One line for every architecture the repository has; a computer of another one would find nothing there.
 const aptSource=apt.only('amd64')
  ?"echo 'deb [arch=amd64 signed-by=/usr/share/keyrings/esemnbun.gpg] https://esemnbun.md/packages/apt stable main' | sudo tee /etc/apt/sources.list.d/esemnbun.list"
  :'echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/esemnbun.gpg] https://esemnbun.md/packages/apt stable main" | sudo tee /etc/apt/sources.list.d/esemnbun.list';
 if (!['macos','windows','linux'].includes(platform)) return null;
 return <div className="package-download-options">
   {platform === 'macos' && <details><summary>Homebrew <small>{text('CLI tools','Instrumente CLI','Инструменты CLI')}</small></summary>
    <CodeBlock language="bash">brew install xfreebird/utils/esemnbun-cli</CodeBlock>
    <a href="https://github.com/xfreebird/homebrew-utils">{text('Homebrew repository','Depozit Homebrew','Репозиторий Homebrew')}</a>
   </details>}
   {platform === 'windows' && <details><summary>Scoop / Chocolatey <small>{text('CLI tools · x64','Instrumente CLI · x64','Инструменты CLI · x64')}</small></summary>
    <h3>Scoop</h3>
    <CodeBlock language="powershell">{'scoop bucket add esemnbun https://github.com/xfreebird/homebrew-utils\nscoop install esemnbun/esemnbun-cli'}</CodeBlock>
    <h3>Chocolatey</h3>
    <p><a href={packages.chocolatey.url} title={packages.chocolatey.name}>{text('Download Chocolatey package','Descarcă pachetul Chocolatey','Скачать пакет Chocolatey')} · {packages.version}</a></p>
    <p>{text('Save the package in an empty folder, then run this command from that folder. This package is distributed by the project and is not listed in the Chocolatey community catalog.','Salvează pachetul într-un dosar gol, apoi execută comanda din acel dosar. Pachetul este distribuit de proiect și nu este listat în catalogul comunității Chocolatey.','Сохраните пакет в пустую папку и выполните команду из этой папки. Пакет распространяется проектом и не размещён в каталоге сообщества Chocolatey.')}</p>
    <CodeBlock language="powershell">choco install esemnbun-cli --source . --yes</CodeBlock>
   </details>}
   {platform === 'linux' && <>
   <details><summary>Ubuntu / Debian · APT <small>{contents(apt)} · Ubuntu 24.04+ / Debian 13+ · {apt.architectures.join(' · ')}</small></summary>
    <CodeBlock language="bash">{'curl -fsSLo /tmp/esemnbun-signing-key.asc https://esemnbun.md/packages/signing-key.asc\ngpg --show-keys --with-fingerprint /tmp/esemnbun-signing-key.asc'}</CodeBlock>
    <p>{text('Verify the signing-key fingerprint before continuing:','Verifică amprenta cheii de semnare înainte de a continua:','Перед продолжением проверьте отпечаток ключа подписи:')} <code className="package-fingerprint">{fingerprint}</code></p>
    <CodeBlock language="bash">{`gpg --dearmor --yes --output /tmp/esemnbun.gpg /tmp/esemnbun-signing-key.asc
sudo install -m 644 /tmp/esemnbun.gpg /usr/share/keyrings/esemnbun.gpg
${aptSource}
sudo apt update
sudo apt install ${names(apt)}`}</CodeBlock>
    {both(apt)}
   </details>
   <details><summary>Fedora · DNF / RPM <small>{contents(rpm)} · Fedora {rpm.has('esemnbun')?'40+':'39+'} · {rpm.architectures.join(' · ')}</small></summary>
    <CodeBlock language="bash">{`curl -fsSLo /tmp/esemnbun.repo https://esemnbun.md/packages/esemnbun.repo
sudo install -m 644 /tmp/esemnbun.repo /etc/yum.repos.d/esemnbun.repo
sudo dnf install ${names(rpm)}`}</CodeBlock>
    {both(rpm)}
    <p>{text('Confirm this fingerprint when prompted. Package and repository signatures are checked.','Confirmă această amprentă când ți se solicită. Semnăturile pachetului și ale depozitului sunt verificate.','При запросе подтвердите этот отпечаток. Проверяются подписи пакета и репозитория.')} <code className="package-fingerprint">{fingerprint}</code></p>
    <p>{text('Compatible openSUSE systems can use this RPM repository with Zypper; required libraries must be available.','Sistemele openSUSE compatibile pot folosi acest depozit RPM prin Zypper; bibliotecile necesare trebuie să fie disponibile.','Совместимые системы openSUSE могут использовать этот RPM-репозиторий через Zypper при наличии необходимых библиотек.')}</p>
   </details>
   <details><summary>{text('Arch & other Linux systems','Arch și alte sisteme Linux','Arch и другие системы Linux')} <small>CLI · {pkgbuild.join(' · ')}</small></summary>
    <p><a href="/packages/PKGBUILD">{text('Download Arch PKGBUILD','Descarcă Arch PKGBUILD','Скачать Arch PKGBUILD')}</a> — {text('inspect it, then run makepkg -si. Not listed in AUR.','verifică-l, apoi execută makepkg -si. Nu este listat în AUR.','проверьте файл, затем выполните makepkg -si. Не размещён в AUR.')}</p>
    <p>{text('Requires compatible glibc, OpenSSL, libcurl and PC/SC libraries. Not an Alpine/musl build.','Necesită biblioteci compatibile glibc, OpenSSL, libcurl și PC/SC. Nu este o versiune pentru Alpine/musl.','Требуются совместимые библиотеки glibc, OpenSSL, libcurl и PC/SC. Не предназначено для Alpine/musl.')}</p>
   </details>
   </>}
  <h3 className="download-group-label">MCP</h3>
  <p>{t('agentOpen')} <strong>{t('agentPath_' + platform)}</strong></p>
  <Link to="/docs/integrations/mcp-agents/">{t('mcpSetup')} →</Link>
 </div>;
}

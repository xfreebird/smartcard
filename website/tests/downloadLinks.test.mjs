import './support/register.mjs';
import {afterEach, test} from 'node:test';
import assert from 'node:assert/strict';
import {mkdir, mkdtemp, readFile, rm, writeFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {jsx, render} from './support/react.mjs';
import {resetSite} from './support/site.mjs';
import {installBrowser} from './support/browser.mjs';
import {offeredFiles, releaseFile, verifyDownloads, verifyNoCopies, verifyPage} from '../scripts/verify-downloads.mjs';

const json = async name => JSON.parse(await readFile(new URL(`../src/data/${name}`, import.meta.url), 'utf8'));
const release = await json('release.json');
const packages = await json('package-release.json');
const {default: DownloadsPage} = await import('../src/pages/downloads.jsx');
const github = 'https://github.com/xfreebird/smartcard/releases/download/';
let browser;
let folder;
afterEach(async () => {
  browser?.restore();
  browser = null;
  resetSite();
  if (folder) await rm(folder, {recursive: true, force: true});
  folder = null;
});

test('every file on the Downloads page is its release file on GitHub, in all three languages', () => {
  const offered = offeredFiles(release, packages);
  assert.equal(new Set(offered).size, offered.length);
  for (const url of offered) assert.match(url, releaseFile);
  assert.ok(offered.includes(packages.chocolatey.url));
  // A release that lacks a platform keeps that platform's file from the release that has it.
  const tags = new Set(release.assets.map(asset => releaseFile.exec(asset.url)[1]));
  assert.ok(tags.has(release.version));
  for (const asset of release.assets.filter(item => item.version)) assert.equal(asset.url, `${github}v${asset.version}/${asset.name}`);
  for (const locale of ['en', 'ro', 'ru']) {
    browser = installBrowser({height: 0});
    resetSite({locale});
    const root = render(jsx(DownloadsPage, {}));
    const hrefs = root.findAll(node => node.type === 'a').map(node => String(node.props.href));
    assert.deepEqual(hrefs.filter(href => releaseFile.test(href)).sort(), [...offered].sort(), locale);
    for (const href of hrefs) {
      assert.doesNotMatch(href, /release-downloads|packages\/downloads/, locale);
      if (/\.(?:nupkg|dmg|msi|apk|deb|rpm|flatpak|zip|tar\.gz)$/.test(href)) assert.match(href, releaseFile, locale);
    }
    // Package managers still read their feeds on the website.
    assert.ok(hrefs.includes('/packages/PKGBUILD') && !hrefs.includes('/packages/mcp.md'), locale);
    assert.ok(root.text().includes('https://esemnbun.md/packages/apt stable main'), locale);
    assert.ok(root.text().includes('https://esemnbun.md/packages/esemnbun.repo'), locale);
    root.unmount();
    browser.restore();
    browser = null;
  }
});

test('download data that does not name a release file on GitHub is refused', () => {
  const changed = (index, change) => ({...release, assets: release.assets.map((asset, at) => at === index ? {...asset, ...change} : asset)});
  const first = release.assets[0];
  const refused = [
    changed(0, {url: `https://esemnbun.md/release-downloads/v${first.version}/${first.name}`}),
    changed(0, {url: `https://esemnbun.md/packages/downloads/v${first.version}/${first.name}`}),
    changed(0, {url: `https://github.com/other/smartcard/releases/download/v${first.version}/${first.name}`}),
    changed(0, {url: `${github}latest/${first.name}`}),
    changed(0, {url: `${first.url}?download=1`}),
    changed(0, {url: `${github}v${first.version}/another-${first.name}`}),
    changed(0, {url: `${github}v9.9.9/${first.name}`}),
    changed(0, {sha256: undefined}),
    changed(0, {sha256: first.sha256.toUpperCase()}),
    changed(0, {size: 0}),
  ];
  for (const data of refused) assert.throws(() => offeredFiles(data, packages), assert.AssertionError);
  const chocolatey = change => ({...packages, chocolatey: {...packages.chocolatey, ...change}});
  for (const data of [chocolatey({url: `/packages/downloads/v${packages.version}/${packages.chocolatey.name}`}),
    chocolatey({url: `${github}v9.9.9/${packages.chocolatey.name}`}), chocolatey({name: 'esemnbun-cli.nupkg'}), chocolatey({sha256: ''})]) {
    assert.throws(() => offeredFiles(release, data), assert.AssertionError);
  }
});

test('a built page must link every offered file on GitHub and nothing on the website', () => {
  const offered = offeredFiles(release, packages);
  const page = (...extra) => [...offered, ...extra].map(url => `<a class="x" href="${url}">file</a>`).join('') +
    '<a href="/packages/PKGBUILD">PKGBUILD</a><a href="/docs/integrations/mcp-agents/">agents</a><a href="#macos">macOS</a>';
  assert.deepEqual(verifyPage(page(), offered, 'page').sort(), [...offered].sort());
  assert.throws(() => verifyPage(page().replace(offered[0], '/downloads'), offered, 'page'), /missing link to/);
  for (const copy of ['/release-downloads/v0.2.20/eSemnBun-0.2.20-x64.msi', 'https://esemnbun.md/packages/downloads/v0.2.19/esemnbun-cli.0.2.19.nupkg',
    '/packages/downloads/v0.2.19/esemnbun-0.2.19-macos-universal.tar.gz']) {
    assert.throws(() => verifyPage(page(copy), offered, 'page'), /link to a copy on the website/, copy);
  }
  for (const other of ['eSemnBun-0.2.20.dmg', '/files/eSemnBun-0.2.20-x64.msi', 'https://example.invalid/eSemnBun.apk',
    'https://github.com/other/smartcard/releases/download/v0.2.20/eSemnBun-0.2.20.flatpak', '/downloads/esemnbun-agent-integrations.zip']) {
    assert.throws(() => verifyPage(page(other), offered, 'page'), /not linked on GitHub/, other);
  }
});

const feeds = ['packages/apt/dists/stable/Release', 'packages/apt/pool/main/e/esemnbun-cli/esemnbun-cli_0.2.19-1_amd64.deb',
  'packages/rpm/x86_64/esemnbun-cli-0.2.19-1.x86_64.rpm', 'packages/rpm/x86_64/repodata/repomd.xml', 'packages/signing-key.asc',
  'packages/version.json', 'packages/PKGBUILD', 'packages/downloads/v0.2.19/LICENSE',
  'packages/downloads/v0.2.19/esemnbun-0.2.19-macos-universal.tar.gz', 'packages/downloads/v0.2.19/esemnbun-0.2.19-linux-x86_64.tar.gz',
  'packages/downloads/v0.2.19/esemnbun-cli-0.2.19-windows-x64.zip', 'packages/downloads/v0.2.19/esemnbun-package-definitions.zip',
  'packages/downloads/v0.2.18/esemnbun-cli-0.2.18-windows-x64.zip'];
// Docusaurus copies static files under every translated language: the agent configuration archive appears three times.
const agentArchives = ['downloads/esemnbun-agent-integrations.zip', 'ro/downloads/esemnbun-agent-integrations.zip',
  'ru/downloads/esemnbun-agent-integrations.zip'];

async function site(files) {
  folder = await mkdtemp(path.join(tmpdir(), 'esemnbun-downloads-'));
  for (const file of files) {
    await mkdir(path.dirname(path.join(folder, file)), {recursive: true});
    await writeFile(path.join(folder, file), 'x');
  }
  return folder;
}

test('the built site keeps the signed feeds and the agent configuration archive in each language', async () => {
  const offered = offeredFiles(release, packages);
  const root = await site([...feeds, ...agentArchives, 'img/icon.png', 'updates/macos.json']);
  for (const locale of ['', 'ro', 'ru']) {
    await mkdir(path.join(root, locale, 'downloads'), {recursive: true});
    await writeFile(path.join(root, locale, 'downloads/index.html'), offered.map(url => `<a href="${url}">file</a>`).join(''));
  }
  const result = await verifyDownloads(root, release, packages);
  assert.deepEqual(result.direct.sort(), [...offered].sort());
  assert.deepEqual(result.kept.sort(), [...agentArchives, ...feeds.filter(file => /\.(?:deb|rpm|zip|tar\.gz)$/.test(file))].sort());
  await writeFile(path.join(root, 'ru/downloads/index.html'), '<a href="/downloads">nothing</a>');
  await assert.rejects(verifyDownloads(root, release, packages), /ru downloads page: missing link to/);
});

test('the signed repositories hold the desktop app and the command line for x86-64 and ARM64', async () => {
  // A package revision is a release of its own on GitHub.
  assert.match(`${github}v0.2.28.1/esemnbun-0.2.28.1-1.aarch64.rpm`, releaseFile);
  assert.doesNotMatch(`${github}v0.2.28.1.2/esemnbun-0.2.28.1-1.aarch64.rpm`, releaseFile);
  const repositories = ['packages/apt/pool/main/e/esemnbun/esemnbun_0.2.28.1-1_amd64.deb', 'packages/apt/pool/main/e/esemnbun/esemnbun_0.2.28.1-1_arm64.deb',
    'packages/apt/pool/main/e/esemnbun/esemnbun-cli_0.2.28.1-1_amd64.deb', 'packages/apt/pool/main/e/esemnbun/esemnbun-cli_0.2.28.1-1_arm64.deb',
    'packages/rpm/x86_64/esemnbun-0.2.28.1-1.x86_64.rpm', 'packages/rpm/x86_64/esemnbun-cli-0.2.28.1-1.x86_64.rpm',
    'packages/rpm/aarch64/esemnbun-0.2.28.1-1.aarch64.rpm', 'packages/rpm/aarch64/esemnbun-cli-0.2.28.1-1.aarch64.rpm',
    'packages/rpm/aarch64/repodata/repomd.xml', 'packages/downloads/v0.2.29/esemnbun-0.2.29-linux-aarch64.tar.gz'];
  assert.equal((await verifyNoCopies(await site([...repositories, ...agentArchives]))).length, 3 + 9);
  await rm(folder, {recursive: true, force: true});
  for (const other of ['packages/rpm/aarch64/esemnbun-0.2.28.1-1.x86_64.rpm', 'packages/rpm/armv7hl/esemnbun-0.2.28.1-1.armv7hl.rpm',
    'packages/rpm/esemnbun-0.2.28.1-1.aarch64.rpm', 'packages/apt/pool/main/e/esemnbun/esemnbun_0.2.28.1-1_riscv64.deb',
    'packages/apt/pool/main/e/esemnbun/eSemnBun-0.2.28.1.deb', 'packages/apt/esemnbun_0.2.28.1-1_arm64.deb',
    // The definitions of x.y.z name x.y.z files: a revision has no folder of its own.
    'packages/downloads/v0.2.28.1/esemnbun-0.2.28.1-linux-aarch64.tar.gz', 'packages/downloads/v0.2.28/esemnbun-0.2.28.1-linux-aarch64.tar.gz']) {
    await assert.rejects(verifyNoCopies(await site([...repositories, other])), /should link on GitHub/, other);
    await rm(folder, {recursive: true, force: true});
  }
});

test('a copy of an installer anywhere on the built site is refused', async () => {
  const copies = ['release-downloads/v0.2.20/SHA256SUMS.txt', 'release-downloads/v0.2.20/eSemnBun-0.2.20-x64.msi',
    'downloads/eSemnBun-0.2.20.dmg', 'ro/downloads/eSemnBun-0.2.20-x64.msi', 'ru/downloads/eSemnBun-0.2.19.apk',
    // The allowance is one named file in the supported languages, nothing beside or below it.
    'downloads/esemnbun-agent-integrations-0.2.20.zip', 'ro/downloads/other.zip', 'de/downloads/esemnbun-agent-integrations.zip',
    'ro/ru/downloads/esemnbun-agent-integrations.zip', 'downloads/old/esemnbun-agent-integrations.zip',
    'docs/downloads/esemnbun-agent-integrations.zip', 'img/esemnbun-agent-integrations.zip',
    'packages/downloads/v0.2.19/esemnbun-cli.0.2.19.nupkg', 'packages/downloads/v0.2.19/eSemnBun-0.2.19.dmg',
    'packages/downloads/v0.2.19/esemnbun-0.2.18-macos-universal.tar.gz', 'packages/downloads/latest/esemnbun-package-definitions.zip',
    'packages/esemnbun-0.2.19-1.x86_64.rpm', 'ro/packages/rpm/x86_64/esemnbun-cli-0.2.19-1.x86_64.rpm', 'img/setup.exe',
    'updates/eSemnBun-0.2.20.flatpak', 'eSemnBun.MSIX'];
  for (const copy of copies) {
    const root = await site([...feeds, ...agentArchives, copy]);
    await assert.rejects(verifyNoCopies(root), /release-downloads\/|should link on GitHub/, copy);
    await rm(root, {recursive: true, force: true});
  }
  assert.equal((await verifyNoCopies(await site([...feeds, ...agentArchives]))).length, 3 + 7);
});

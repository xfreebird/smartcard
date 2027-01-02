// Checks the built site: every file the Downloads page offers is a link to the release file on GitHub,
// in all three languages, and the site carries no copy of an installer.
import assert from 'node:assert/strict';
import {readFile, readdir} from 'node:fs/promises';
import {fileURLToPath, pathToFileURL} from 'node:url';
import path from 'node:path';
import {platformAssets} from '../src/components/downloadAssets.mjs';

const repository = 'xfreebird/smartcard';
const fileName = '[A-Za-z0-9][A-Za-z0-9._-]*';
// https://github.com/<repository>/releases/download/v<version>/<name>: GitHub redirects it to the file.
// v<version>: x.y.z, or x.y.z.r for a package revision.
export const releaseFile = new RegExp(`^https://github\\.com/${repository}/releases/download/v(\\d+\\.\\d+\\.\\d+(?:\\.\\d+)?)/(${fileName})$`);
const packaged = /\.(?:dmg|pkg|msi|msix|exe|apk|aab|flatpak|deb|rpm|nupkg|zip|tar\.gz)$/i;
const sha256 = /^[0-9a-f]{64}$/;
const locales = ['en', 'ro', 'ru'];
// Docusaurus writes every static file once more under each translated language.
const translated = locales.filter(locale => locale !== 'en').join('|');
// What stays on the site and why: docs/14-github-actions.md, "Website downloads".
const kept = [
  // Agent configurations and skills: these two named files, not release files. Nothing else is allowed beside it.
  new RegExp(`^(?:(?:${translated})/)?downloads/esemnbun-(?:agent-integrations|cli-skill)\\.zip$`),
  // The signed APT and RPM repositories: what apt and dnf install from, the desktop app and the CLI, for each
  // architecture. They are repositories, not downloads: no page links to these files.
  /^packages\/apt\/pool\/main\/e\/esemnbun(?:-cli)?\/esemnbun(?:-cli)?_[0-9.]+-\d+_(?:amd64|arm64)\.deb$/,
  /^packages\/rpm\/(x86_64|aarch64)\/esemnbun(?:-cli)?-[0-9.]+-\d+\.\1\.rpm$/, // each RPM is itself signed
  // Named by package definitions that are already published (Homebrew, Scoop, Arch) and by their updater.
  /^packages\/downloads\/v(\d+\.\d+\.\d+)\/(?:esemnbun-\1-macos-universal\.tar\.gz|esemnbun-\1-linux-(?:x86_64|aarch64)\.tar\.gz|esemnbun-cli-\1-windows-x64\.zip|esemnbun-package-definitions\.zip)$/,
];

function describedFile(entry, what) {
  const address = releaseFile.exec(entry.url);
  assert.ok(address, `${what}: not a release file on GitHub: ${entry.url}`);
  assert.equal(address[2], entry.name, `${what}: the address names another file`);
  assert.ok(Number.isInteger(entry.size) && entry.size > 0, `${what}: size`);
  assert.match(entry.sha256 ?? '', sha256, `${what}: SHA-256`);
  return address[1];
}

// The addresses the Downloads page must offer, after the data itself was checked.
export function offeredFiles(release, packages) {
  for (const asset of release.assets) {
    const version = describedFile(asset, asset.name);
    if (asset.version) assert.equal(asset.version, version, `${asset.name}: version and release tag differ`);
  }
  assert.equal(describedFile(packages.chocolatey, 'Chocolatey package'), packages.version, 'Chocolatey package: version and release tag differ');
  assert.equal(packages.chocolatey.name, `esemnbun-cli.${packages.version}.nupkg`);
  const shown = release.platforms.filter(platform => platform.id !== 'linux-cli')
    .flatMap(platform => platformAssets(release.assets, platform.id)).map(asset => asset.url);
  return [...shown, packages.chocolatey.url];
}

const links = html => [...html.matchAll(/<a\b[^>]*?\shref="([^"]*)"/g)].map(match => match[1].replaceAll('&amp;', '&'));

export function verifyPage(html, offered, label) {
  const hrefs = new Set(links(html));
  for (const url of offered) assert.ok(hrefs.has(url), `${label}: missing link to ${url}`);
  for (const href of hrefs) {
    assert.ok(!/\/release-downloads\/|\/packages\/downloads\//.test(href), `${label}: link to a copy on the website: ${href}`);
    const resolved = new URL(href, 'https://esemnbun.md/downloads/');
    if (packaged.test(resolved.pathname)) assert.match(href, releaseFile, `${label}: a file that is not linked on GitHub: ${href}`);
  }
  return [...hrefs].filter(href => releaseFile.test(href));
}

async function files(root, folder = '') {
  const found = [];
  for (const entry of await readdir(path.join(root, folder), {withFileTypes: true})) {
    const relative = folder ? `${folder}/${entry.name}` : entry.name;
    if (entry.isDirectory()) found.push(...await files(root, relative));
    else found.push(relative);
  }
  return found;
}

export async function verifyNoCopies(root) {
  const all = await files(root);
  assert.ok(!all.some(file => file.startsWith('release-downloads/')), 'The site carries copies of release files in release-downloads/');
  const archives = all.filter(file => packaged.test(file));
  const unexpected = archives.filter(file => !kept.some(rule => rule.test(file)));
  assert.deepEqual(unexpected, [], 'The site carries files that the Downloads page should link on GitHub');
  return archives;
}

export async function verifyDownloads(root, release, packages) {
  const offered = offeredFiles(release, packages);
  const direct = new Set();
  for (const locale of locales) {
    const html = await readFile(path.join(root, locale === 'en' ? '' : locale, 'downloads/index.html'), 'utf8');
    for (const href of verifyPage(html, offered, `${locale} downloads page`)) direct.add(href);
  }
  return {offered, direct: [...direct], kept: await verifyNoCopies(root)};
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const json = async name => JSON.parse(await readFile(new URL(`../src/data/${name}`, import.meta.url), 'utf8'));
  const root = process.env.SEO_OUTPUT_DIR || fileURLToPath(new URL('../pages/', import.meta.url));
  const result = await verifyDownloads(root, await json('release.json'), await json('package-release.json'));
  console.log(`Download checks passed: ${result.offered.length} files linked on GitHub in ${locales.length} languages, ` +
    `no installer copy on the site, ${result.kept.length} archives kept for the package feeds and agent configurations.`);
}

import './support/register.mjs';
import {afterEach, test} from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {jsx, render, textOf} from './support/react.mjs';
import {resetSite} from './support/site.mjs';
import {installBrowser} from './support/browser.mjs';
import {downloadPlatforms} from '../src/components/downloadAssets.mjs';

const catalog = JSON.parse(await readFile(new URL('../src/i18n/catalog.json', import.meta.url), 'utf8'));
const release = JSON.parse(await readFile(new URL('../src/data/release.json', import.meta.url), 'utf8'));
const {default: Downloads} = await import('../src/components/Downloads.jsx');
const {default: DownloadsPage} = await import('../src/pages/downloads.jsx');
const {default: DownloadStats} = await import('../src/components/DownloadStats.jsx');
let browser;
afterEach(() => {
  browser?.restore();
  browser = null;
  resetSite();
});

const placeControl = rect => (element, node) => {
  if (node.props.className === 'download-control') element.rect = rect;
};

test('primary download action follows the detected platform', () => {
  browser = installBrowser();
  const cases = {ios: ['/downloads#ios', 'downloadOptions'], android: ['/downloads#android', 'downloadOptions'],
    windows: ['/downloads#windows', 'downloadOptions'], macos: ['/downloads#macos', 'download'],
    linux: ['/downloads#linux', 'downloadLinux'], other: ['/downloads', 'download']};
  for (const [platform, [href, key]] of Object.entries(cases)) {
    const root = render(jsx(Downloads, {platform}));
    const link = root.find(node => node.type === 'a' && String(node.props.className).startsWith('download-button'));
    assert.equal(link.props.href, href, platform);
    assert.ok(textOf(link).endsWith(catalog[key].en), platform);
  }
  const direct = render(jsx(Downloads, {platform: 'macos', directOnly: true}));
  assert.equal(direct.findAll('button').length, 0);
  assert.equal(direct.find('a').props.className, 'download-button download-button-single');
  browser.media('(hover: hover) and (min-width: 761px)').matches = true;
  direct.fire(direct.find(node => node.props.className === 'download-control'), 'onMouseEnter');
  assert.equal(direct.findAll(node => node.props.id).length, 0);
});

test('the menu opens above when space below is short and closes on outside actions', () => {
  browser = installBrowser({height: 900});
  const root = render(jsx(Downloads, {platform: 'windows'}), {decorate: placeControl({top: 700, bottom: 740})});
  const toggle = root.find('button');
  assert.equal(toggle.props['aria-expanded'], false);
  root.fire(toggle, 'onClick');
  const menu = root.find(node => String(node.props.className).startsWith('download-options'));
  assert.equal(menu.props.className, 'download-options download-options-above');
  assert.equal(menu.props.style['--download-menu-space'], '604px');
  assert.equal(menu.props.id, root.find('button').props['aria-controls']);
  const entries = root.findAll(node => node.type === 'a' && String(node.props.href).startsWith('/downloads#'));
  assert.deepEqual(entries.map(node => node.props.href).slice(1),
    downloadPlatforms(release).map(item => `/downloads#${item.id}`));
  const control = root.elementFor(root.find(node => node.props.className === 'download-control'));
  browser.document.dispatch('pointerdown', {target: control.querySelector('button')});
  assert.ok(root.findAll(node => node.props.id === menu.props.id).length);
  browser.document.dispatch('pointerdown', {target: {parentElement: null}});
  assert.equal(root.findAll(node => node.props.id === menu.props.id).length, 0);
  assert.equal(browser.document.count('pointerdown'), 0);

  root.fire(root.find('button'), 'onClick');
  root.fire(root.byText(catalog.allDownloads.en, 'a'), 'onClick');
  assert.equal(root.findAll('svg').length, 2);
  root.fire(root.find('button'), 'onClick');
  root.fire(root.find(node => node.props['aria-label'] === catalog.closeDownloads.en), 'onClick');
  root.fire(root.find('button'), 'onClick');
  root.fire(root.findAll(node => node.type === 'a' && node.props.href === '/downloads#linux')[0], 'onClick');
  assert.equal(root.find('button').props['aria-expanded'], false);
});

test('hover, focus loss and Escape control the menu', () => {
  browser = installBrowser({media: {'(hover: hover) and (min-width: 761px)': true}});
  const root = render(jsx(Downloads, {optionsOnly: true}), {decorate: placeControl({top: 10, bottom: 50})});
  const control = () => root.find(node => node.props.className === 'download-control');
  assert.equal(root.find('button').props.className, 'download-options-primary');
  root.fire(control(), 'onMouseEnter');
  const menu = root.find(node => String(node.props.className).startsWith('download-options '.trim()) && node.props.id);
  assert.equal(menu.props.className, 'download-options');
  assert.equal(menu.props.style['--download-menu-space'], '886px');
  const element = root.elementFor(control());
  root.fire(control(), 'onBlur', {relatedTarget: element.querySelector('button')});
  assert.equal(root.find('button').props['aria-expanded'], true);
  root.fire(control(), 'onBlur', {relatedTarget: null});
  assert.equal(root.find('button').props['aria-expanded'], false);
  root.fire(root.find('button'), 'onClick');
  root.fire(control(), 'onMouseLeave');
  assert.equal(root.find('button').props['aria-expanded'], false);
  root.fire(root.find('button'), 'onClick');
  element.dispatch('keydown', {key: 'Enter'});
  assert.equal(root.find('button').props['aria-expanded'], true);
  element.dispatch('keydown', {key: 'Escape'});
  assert.equal(root.find('button').props['aria-expanded'], false);
  assert.deepEqual(element.querySelector('button').calls.at(-1), ['focus', undefined]);
  root.unmount();
  assert.equal(element.listeners.get('keydown').size, 0);
});

function placeSections(rects) {
  return (element, node) => {
    if (node.type === 'nav') element.rect = {top: 0, bottom: 64, height: 64};
    if (rects[node.props.id]) element.rect = rects[node.props.id];
  };
}

test('download page follows the hash, scroll position and explicit selection', () => {
  browser = installBrowser({hash: '#cli', height: 800});
  const rects = {macos: {top: -700, bottom: -100}, windows: {top: 100, bottom: 700}, ios: {top: 700, bottom: 1300},
    android: {top: 1300, bottom: 1900}, linux: {top: 1900, bottom: 2900}};
  const root = render(jsx(DownloadsPage, {}), {decorate: placeSections(rects)});
  const selected = () => root.find(node => node.props['aria-current'] === 'location').props.href;
  assert.equal(selected(), '#macos');
  assert.deepEqual(browser.window.history.entries[0], ['replace', '#macos']);
  assert.deepEqual(root.elementFor(root.byId('macos')).calls[0], ['scrollIntoView', {block: 'start', behavior: 'instant'}]);
  assert.equal(root.elementFor(root.find('main')).style.properties['--download-platform-nav-height'], '64px');
  assert.equal(browser.runFrames(), 1);
  assert.equal(selected(), '#windows');
  assert.deepEqual(browser.window.history.entries.at(-1), ['replace', '#windows']);

  browser.window.location.hash = '#android';
  browser.window.dispatch('hashchange');
  assert.equal(selected(), '#android');
  browser.window.location.hash = '#nothing';
  browser.window.dispatch('hashchange');
  assert.equal(selected(), '#android');

  rects.windows.top = 5000;
  browser.window.dispatch('scroll');
  browser.window.dispatch('resize');
  assert.equal(browser.runFrames(), 1);
  assert.equal(selected(), '#ios');

  const linuxLink = root.find(node => node.type === 'a' && node.props.href === '#linux');
  const event = {button: 0, metaKey: false, ctrlKey: false, shiftKey: false, altKey: false};
  root.fire(linuxLink, 'onClick', {...event, metaKey: true});
  assert.equal(selected(), '#ios');
  const click = root.fire(linuxLink, 'onClick', event);
  assert.equal(click, undefined);
  assert.equal(selected(), '#linux');
  assert.deepEqual(browser.window.history.entries.at(-1), ['push', '#linux']);
  assert.deepEqual(root.elementFor(root.byId('linux')).calls.slice(-2).map(call => call[0]), ['focus', 'scrollIntoView']);
  root.fire(linuxLink, 'onClick', event);
  assert.equal(browser.window.history.entries.filter(entry => entry[0] === 'push').length, 1);

  root.fire(root.byId('android'), 'onClick');
  assert.equal(selected(), '#android');
  root.fire(root.find(node => node.type === 'button' && node.props['aria-pressed'] === false), 'onClick');
  assert.equal(selected(), '#macos');
  const observer = browser.ResizeObserver.instances.at(-1);
  assert.equal(observer.observed.size, 6);
  root.unmount();
  assert.equal(observer.disconnected, 1);
  assert.equal(browser.window.count('scroll') + browser.window.count('hashchange') + browser.window.visualViewport.count('resize'), 0);
});

test('Mac downloads keep MCP in the desktop app and out of both CLI labels', () => {
  browser = installBrowser();
  for (const [locale, settings] of Object.entries({en: 'Manage MCP…', ro: 'Gestionează MCP…', ru: 'Управление MCP…'})) {
    resetSite({locale});
    const root = render(jsx(DownloadsPage, {}));
    const mac = root.byId('macos');
    const elements = root.hosts(mac.children);
    const homebrew = elements.find(node => node.type === 'summary' && textOf(node).includes('Homebrew'));
    const cli = elements.find(node => node.type === 'a' && textOf(node).includes('TAR.GZ'));
    assert.match(textOf(homebrew), /CLI/);
    assert.match(textOf(cli), /CLI/);
    assert.doesNotMatch(textOf(homebrew) + textOf(cli), /MCP/);
    assert.ok(textOf(mac).includes(settings));
    assert.ok(!elements.some(node => node.props.href === '/packages/mcp.md'));
    for (const id of ['windows', 'linux']) {
      const section = root.byId(id);
      assert.ok(textOf(section).includes('MCP'));
      const elements = root.hosts(section.children).filter(node => ['summary', 'a'].includes(node.type));
      for (const item of elements) assert.doesNotMatch(textOf(item), /MCP/i);
    }
    root.unmount();
  }
});

test('download page groups standalone apps before command-line tools', () => {
  browser = installBrowser({height: 0});
  resetSite({locale: 'ro'});
  const root = render(jsx(DownloadsPage, {}), {decorate: placeSections({})});
  const linux = root.byId('linux');
  const labels = root.hosts(linux.children).filter(node => node.type === 'h3').map(textOf);
  assert.deepEqual(labels.slice(0, 2), ['Aplicație independentă', 'Instrumente în linia de comandă']);
  const installers = root.hosts(linux.children).filter(node => node.type === 'a' && node.props.className?.startsWith('download-installer'));
  assert.equal(installers[0].props.className, 'download-installer download-installer-primary');
  assert.ok(textOf(installers[0]).startsWith('Aplicație desktop · '));
  assert.ok(installers.some(node => textOf(node).startsWith('Instrumente CLI · ')));
  const mac = textOf(root.byId('macos'));
  assert.ok(mac.includes('Aplicație desktop · DMG') && !mac.includes('Mac App Store nu are'));
  const windows = textOf(root.byId('windows'));
  assert.ok(windows.includes('Program de instalare desktop · MSI'));
  assert.ok(windows.includes(release.platforms.find(item => item.id === 'windows').installerNote.ro));
  const android = root.byId('android');
  assert.equal(root.hosts(android.children).filter(node => node.type === 'h3' && node.props.className === 'download-group-label').length, 0);
  assert.ok(textOf(android).includes(catalog.downloadFormat.ro.replace('{format}', 'APK')));
  assert.ok(textOf(root.byId('ios')).includes(release.platforms.find(item => item.id === 'ios').alternatives[0].label.ro));
  assert.equal(root.findAll(node => node.type === 'section').length, downloadPlatforms(release).length);
  root.unmount();
  resetSite({locale: 'xx'});
  const fallback = render(jsx(DownloadsPage, {}), {decorate: placeSections({})});
  assert.ok(textOf(fallback.byId('linux')).includes('Desktop app and command-line tools · x86-64'));
  assert.equal(browser.runFrames(), 1);
});

test('Linux downloads distinguish current app, CLI and Flatpak minimums in every locale', () => {
  browser = installBrowser({height: 0});
  const reviewedVersion = '0.2.21';
  const reviewedArtifacts = new Map([
    ["esemnbun-0.2.21-linux-x86_64.tar.gz", "004ec0d658e8ef02f89b0cba0049cf5824b9484cc3ee4f569ef8e92b37c9855f"],
    ["esemnbun-cli_0.2.21-1_amd64.deb", "2502691fc0ef329970258644cbfb08e6e51148c6daac6090bb20038f5016cd0a"],
    ["esemnbun_0.2.21-1_amd64.deb", "6ecc44d817e5c21dc4d0fee14c6fc94a03a41b59930ea7714bf27c6656b5e850"],
    ["esemnbun-0.2.21-1.x86_64.rpm", "a8048ee95f6cda1af1ae52747a426dcd402345b8cd050b641de6110b7b4acc98"],
    ["eSemnBun-0.2.21.flatpak", "9eb2ce2cfbc592ce45a324e10611c698f2b5bddc44a74b66a5ea25c751efd647"],
    ["esemnbun-cli-0.2.21-1.x86_64.rpm", "59e178d60e346640bc3e0f2db4bd386fb8ff23bad0c0d9ec9618809bc0655a14"],
  ]);
  // A new published Linux artifact must have its package/ABI floors checked before these labels carry forward.
  for (const asset of release.assets.filter(asset => ['linux', 'linux-cli'].includes(asset.platform))) {
    assert.equal(asset.version, reviewedVersion, `Recheck Linux minimums for ${asset.name}`);
    assert.ok(reviewedArtifacts.has(asset.name), `Audit the architecture and minimums of ${asset.name}`);
    assert.equal(asset.sha256, reviewedArtifacts.get(asset.name), `Recheck the published ELF/runtime architecture of ${asset.name}`);
    if (asset.format !== 'FLATPAK') assert.equal(asset.architecture, 'x64', `Unaudited Linux architecture: ${asset.name}`);
  }
  for (const locale of ['en', 'ro', 'ru']) {
    resetSite({locale});
    const root = render(jsx(DownloadsPage, {}));
    const linux = root.byId('linux');
    const installers = root.hosts(linux.children).filter(node => node.type === 'a' && node.props.className?.startsWith('download-installer'));
    for (const [platform, format, key] of [['linux', 'DEB', 'linuxMinimumDeb'], ['linux', 'RPM', 'linuxMinimumAppRpm'],
      ['linux', 'FLATPAK', 'linuxMinimumFlatpak'], ['linux-cli', 'DEB', 'linuxMinimumDeb'],
      ['linux-cli', 'RPM', 'linuxMinimumCliRpm'], ['linux-cli', 'TAR.GZ', 'linuxMinimumCliArchive']]) {
      const asset = release.assets.find(asset => asset.platform === platform && asset.format === format);
      const item = installers.find(node => node.props.title === asset?.name);
      assert.ok(item, `${platform}: ${format}`);
      assert.ok(textOf(item).includes(catalog[key][locale]), `${locale}: ${key}`);
    }
    assert.ok(textOf(linux).includes(catalog.linuxMinimumScope[locale]));
    assert.ok(catalog.linuxMinimumScope[locale].includes(reviewedVersion));
    assert.ok(textOf(linux).includes('Ubuntu 24.04+ / Debian 13+'));
    assert.ok(textOf(linux).includes('Fedora 40+') && textOf(linux).includes('Fedora 39+'));
    assert.ok(textOf(linux).includes('GNOME 51'));
    root.unmount();
  }
});

test('published compatibility files have a separate localized card and one Windows counter', () => {
  browser = installBrowser({height: 0});
  const assets = ['x86', 'x64'].map(architecture => ({
    name: `eSemnBun-Windows7-1.5.0-${architecture}.msi`, url: `https://example.invalid/synthetic-${architecture}.msi`,
    platform: 'windows-legacy', version: '1.5.0', format: 'MSI', architecture, size: 100,
  }));
  assets.push({name: 'eSemnBun-Windows7-1.5.0.zip', url: 'https://example.invalid/synthetic-bundle.zip',
    platform: 'windows-legacy', version: '1.5.0', format: 'ZIP', architecture: 'x86 / x64', size: 200});
  const releaseData = {...release, assets: [...release.assets, ...assets]};
  for (const locale of ['en', 'ro', 'ru']) {
    resetSite({locale});
    const root = render(jsx(DownloadsPage, {releaseData}));
    const legacy = root.byId('windows-legacy');
    const content = textOf(legacy);
    const hosts = root.hosts(legacy.children);
    const links = hosts.filter(node => node.type === 'a').map(node => node.props.href);
    for (const asset of assets) assert.ok(links.includes(asset.url));
    assert.ok(content.includes('x86') && content.includes('x64'));
    assert.ok(content.includes('KB2533623') && content.includes('KB2919355'));
    assert.ok(content.includes('4.6.1') && content.includes('Windows RT'));
    assert.ok(!content.includes('Microsoft Store') && !content.includes('Scoop'));
    const modern = root.byId('windows');
    const modernLinks = root.hosts(modern.children).filter(node => node.type === 'a').map(node => node.props.href);
    const storeUrl = releaseData.platforms.find(item => item.id === 'windows').store.url;
    assert.strictEqual(new URL(storeUrl).origin, 'https://apps.microsoft.com');
    assert.ok(modernLinks.includes(storeUrl));
    assert.ok(platformAssetsForTest('windows').every(asset => modernLinks.includes(asset.url)));
    assert.ok(!modernLinks.some(url => assets.some(asset => asset.url === url)));
    root.unmount();

    const menu = render(jsx(Downloads, {optionsOnly: true, releaseData}));
    menu.fire(menu.find('button'), 'onClick');
    const option = menu.find(node => node.type === 'a' && node.props.href === '/downloads#windows-legacy');
    assert.ok(textOf(option).includes(catalog['platform_windows-legacy'][locale]));
    assert.ok(textOf(option).includes(catalog['downloadHint_windows-legacy'][locale]));
    menu.unmount();
    const stats = render(jsx(DownloadStats, {stats: {asOf: '2026-12-25', platforms: {windows: 22}}, platforms: releaseData.platforms}));
    assert.equal(stats.findAll('li').length, 1);
    assert.ok(textOf(stats.find('li')).includes('22Windows'));
    stats.unmount();
  }
  const unpublished = render(jsx(DownloadsPage, {}));
  assert.equal(unpublished.findAll(node => node.props.id === 'windows-legacy').length, 0);
});

function platformAssetsForTest(platform) {
  return release.assets.filter(asset => asset.platform === platform);
}

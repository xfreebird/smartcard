import './support/register.mjs';
import {afterEach, test} from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {jsx, render, textOf} from './support/react.mjs';
import {resetSite} from './support/site.mjs';
import {installBrowser} from './support/browser.mjs';

const catalog = JSON.parse(await readFile(new URL('../src/i18n/catalog.json', import.meta.url), 'utf8'));
const release = JSON.parse(await readFile(new URL('../src/data/release.json', import.meta.url), 'utf8'));
const withoutLegacyRelease = {...release, assets: release.assets.filter(asset => asset.platform !== 'windows-legacy')};
const withoutLinuxARM64 = {...release, assets: release.assets.filter(asset =>
  !(['linux', 'linux-cli'].includes(asset.platform) && asset.architecture === 'ARM64'))};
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

function expectedPlatformIds(releaseData) {
  return releaseData.platforms.map(platform => platform.id).filter(id => id !== 'linux-cli' &&
    (id !== 'windows-legacy' || releaseData.assets.some(asset => asset.platform === id)));
}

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
    expectedPlatformIds(release).map(id => `/downloads#${id}`));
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

function assertObservedPlatforms(root, platformIds) {
  const nav = root.find(node => node.type === 'nav' && node.props.className === 'download-platform-nav');
  const sections = root.findAll(node => node.type === 'section' && String(node.props.className).split(' ').includes('download-platform-card'));
  assert.deepEqual(sections.map(node => node.props.id), platformIds);
  assert.deepEqual(root.hosts(nav.children).filter(node => node.type === 'a').map(node => node.props.href),
    platformIds.map(id => `#${id}`));
  const observer = browser.ResizeObserver.instances.at(-1);
  const observed = [nav, ...sections];
  assert.equal(observer.observed.size, observed.length);
  for (const node of observed) assert.ok(observer.observed.has(root.elementFor(node)),
    `ResizeObserver watches ${node.props.id || 'platform navigation'}`);
  return observer;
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
  const observer = assertObservedPlatforms(root, expectedPlatformIds(release));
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
  assert.equal(root.findAll(node => node.type === 'section').length, expectedPlatformIds(release).length);
  root.unmount();
  resetSite({locale: 'xx'});
  // A release without ARM64 Linux files (every one up to 0.2.28) names x86-64 alone.
  const fallback = render(jsx(DownloadsPage, {releaseData: withoutLinuxARM64}), {decorate: placeSections({})});
  assert.ok(textOf(fallback.byId('linux')).includes('Desktop app and command-line tools · x86-64'));
  assert.ok(!textOf(fallback.byId('linux')).includes('Desktop app and command-line tools · x86-64 · ARM64'));
  assert.ok(!fallback.hosts(fallback.byId('linux').children).some(node => node.type === 'a' && /aarch64|arm64/.test(node.props.title || '')));
  assert.equal(browser.runFrames(), 1);
});

test('Linux files stand in one row for each processor, named above the row', () => {
  browser = installBrowser({height: 0});
  resetSite({locale: 'xx'});
  const root = render(jsx(DownloadsPage, {}), {decorate: placeSections({})});
  const walk = card => root.hosts(card.children).filter(node => ['h3', 'h4'].includes(node.type) && /download-(group|architecture)-label/.test(node.props.className)
    || node.type === 'a' && node.props.className?.startsWith('download-installer') && node.props.title);
  // What the page shows, as [group, processor, file] in reading order.
  const shown = [];
  let group = null, processor = null;
  for (const node of walk(root.byId('linux'))) {
    if (node.type === 'h3') { group = textOf(node); processor = null; }
    else if (node.type === 'h4') processor = textOf(node);
    else shown.push([group, processor, node]);
  }
  const linuxAssets = release.assets.filter(asset => ['linux', 'linux-cli'].includes(asset.platform));
  assert.equal(shown.length, linuxAssets.length);
  for (const [, heading, node] of shown) {
    const asset = linuxAssets.find(asset => asset.name === node.props.title);
    // The Flatpak bundle names no processor: it is an x86-64 build.
    const name = asset.architecture === 'ARM64' ? 'ARM64' : 'x86-64';
    assert.ok(heading?.startsWith(`${name} `), `${asset.name} stands under ${heading}`);
    assert.ok(textOf(node).includes(`${asset.version} · ${name} · `), `${asset.name} says ${name}`);
    assert.ok(!textOf(node).includes('x64'));
  }
  // Each group reads x86-64 first, then ARM64, and a row keeps one order of formats.
  for (const label of ['Standalone app', 'Command-line tools']) {
    const rows = shown.filter(([name]) => name === label);
    assert.deepEqual([...rows.reduce((names, [, heading]) => names.add(heading.split(' ')[0]), new Set())].join(), 'x86-64,ARM64');
    const formats = processor => rows.filter(([, heading]) => heading.startsWith(processor))
      .map(([, , node]) => linuxAssets.find(asset => asset.name === node.props.title).format);
    assert.deepEqual(formats('ARM64'), formats('x86-64').filter(format => format !== 'FLATPAK'));
    assert.deepEqual(formats('ARM64').slice(0, 2), ['DEB', 'RPM']);
  }
  assert.ok(shown.some(([, heading]) => heading === 'x86-64 Intel and AMD processors: most computers'));
  assert.ok(shown.some(([, heading]) => heading === 'ARM64 ARM processors (aarch64)'));
  // The other cards have one file of a kind and no rows.
  for (const id of ['macos', 'windows', 'windows-legacy', 'android'])
    assert.ok(!walk(root.byId(id)).some(node => node.type === 'h4'), id);
  root.unmount();

  // A release with files for one processor has nothing to tell apart.
  const single = render(jsx(DownloadsPage, {releaseData: withoutLinuxARM64}), {decorate: placeSections({})});
  const nodes = walk(single.byId('linux'));
  assert.ok(!nodes.some(node => node.type === 'h4'));
  assert.ok(nodes.filter(node => node.type === 'a').length >= 5);
  assert.ok(nodes.filter(node => node.type === 'a').every(node => textOf(node).includes(' · x86-64 · ')));
  single.unmount();
});

test('a card that would stand alone in its row takes the whole row', () => {
  browser = installBrowser({height: 0});
  resetSite({locale: 'xx'});
  const wide = root => root.findAll(node => node.type === 'section' && String(node.props.className).split(' ').includes('download-platform-card-wide'))
    .map(node => node.props.id);
  // macOS + Windows, Windows 7-8.1 + iPhone, then Android alone before Linux.
  const root = render(jsx(DownloadsPage, {}), {decorate: placeSections({})});
  assert.deepEqual(wide(root), ['android', 'linux']);
  root.unmount();
  // Without the Windows 7-8.1 card the four cards before Linux fill two rows.
  const paired = render(jsx(DownloadsPage, {releaseData: withoutLegacyRelease}), {decorate: placeSections({})});
  assert.deepEqual(wide(paired), ['linux']);
  paired.unmount();
});

test('ARM64 Linux files are offered beside the x86-64 files from the release that has them', () => {
  browser = installBrowser({height: 0});
  resetSite({locale: 'xx'});
  const x64 = release.assets.filter(asset => ['linux', 'linux-cli'].includes(asset.platform) && asset.architecture === 'x64');
  const arm = x64.map(asset => ({...asset, architecture: 'ARM64',
    name: asset.name.replace('x86_64', 'aarch64').replace('amd64', 'arm64'), url: asset.url.replace('x86_64', 'aarch64').replace('amd64', 'arm64')}));
  const root = render(jsx(DownloadsPage, {releaseData: {...withoutLinuxARM64, assets: [...withoutLinuxARM64.assets, ...arm]}}), {decorate: placeSections({})});
  const linux = root.byId('linux');
  assert.ok(textOf(linux).includes('Desktop app and command-line tools · x86-64 · ARM64'));
  const titles = root.hosts(linux.children).filter(node => node.type === 'a' && node.props.className?.startsWith('download-installer')).map(node => node.props.title);
  assert.ok(x64.length >= 5);
  for (const asset of [...x64, ...arm]) assert.ok(titles.includes(asset.name), asset.name);
  root.unmount();
});

test('Linux downloads distinguish current app, CLI and Flatpak minimums in every locale', () => {
  browser = installBrowser({height: 0});
  // 0.2.28.1 is a package revision: new DEB, RPM and CLI archives of the 0.2.28 apps for x86-64 and ARM64. Checked on
  // 2 January 2027 against the 0.2.28 files: the x86-64 RPMs require exactly the same, the ARM64 ones differ only where
  // glibc starts at 2.17 there; the DEBs depend on the same packages; highest glibc 2.38, GLIBCXX 3.4.30, OpenSSL 3.
  // The Flatpak is the one of 0.2.28: a package revision does not rebuild it.
  const reviewedVersion = '0.2.28.1';
  const carriedOver = new Map([["eSemnBun-0.2.28.flatpak", '0.2.28']]);
  const reviewedArtifacts = new Map([
    ["eSemnBun-0.2.28.flatpak", "40d7d34e0e332cc60b7486477910ddb2924dc602c440508b9dfff1e534a16a35"],
    ["esemnbun-0.2.28.1-1.aarch64.rpm", "962088efef8210268f3d618bffd6998a7e6827a1a9276ea4f79de6f43606e04c"],
    ["esemnbun-0.2.28.1-1.x86_64.rpm", "7a849e0223998ce397a7d796282030e7fc8674700981ab6567a2d0bebc3b62f5"],
    ["esemnbun-0.2.28.1-linux-aarch64.tar.gz", "1927260b5476f34c63b1610b9ce5d08e804c643a6c6a0ad5295a813376b52cca"],
    ["esemnbun-0.2.28.1-linux-x86_64.tar.gz", "e888f2e703d7e0309c103538a168ca0bef68843c27223540dac13e852d930eb2"],
    ["esemnbun-cli-0.2.28.1-1.aarch64.rpm", "dfedc1676e891e8840b1bb913e83075b724c7229a954cf93dea557001f011480"],
    ["esemnbun-cli-0.2.28.1-1.x86_64.rpm", "856de92a6560dfed247d8f44a69a0d7a9cefa76447fb64e8db0f7d92646e156b"],
    ["esemnbun-cli_0.2.28.1-1_amd64.deb", "c4039e62b494ff233a72c696bf63d70b50c4c13fedb587a0900197371042f5b4"],
    ["esemnbun-cli_0.2.28.1-1_arm64.deb", "8c2b0a2fa4254bf587602d68bc8ef8946ff99e1bcea28f641604fa01c7d8fb16"],
    ["esemnbun_0.2.28.1-1_amd64.deb", "92e54369d4f4fc99864f939cbfea763a543d2848cc3152f87eb53292caab309d"],
    ["esemnbun_0.2.28.1-1_arm64.deb", "a6fbfffd8617d2e4132d0dce622941b31eb9410fe27dd6a5b42bd625e49c2abf"],
  ]);
  // A new published Linux artifact must have its package/ABI floors checked before these labels carry forward.
  for (const asset of release.assets.filter(asset => ['linux', 'linux-cli'].includes(asset.platform))) {
    assert.equal(asset.version, carriedOver.get(asset.name) || reviewedVersion, `Recheck Linux minimums for ${asset.name}`);
    assert.ok(reviewedArtifacts.has(asset.name), `Audit the architecture and minimums of ${asset.name}`);
    assert.equal(asset.sha256, reviewedArtifacts.get(asset.name), `Recheck the published ELF/runtime architecture of ${asset.name}`);
    // Both architectures are built in one image, so they share the package and library minimums.
    if (asset.format !== 'FLATPAK') assert.ok(['x64', 'ARM64'].includes(asset.architecture), `Unaudited Linux architecture: ${asset.name}`);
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
    assert.ok(textOf(linux).includes('x86-64 · ARM64'));
    // The page is headed by the version of the apps; each Linux package shows its own.
    assert.equal(textOf(root.find(node => node.props?.className === 'downloads-eyebrow')), 'eSemnBun / 0.2.28');
    assert.ok(installers.some(node => textOf(node).includes('0.2.28.1 · ARM64')));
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
  const releaseData = {...withoutLegacyRelease, assets: [...withoutLegacyRelease.assets, ...assets]};
  for (const locale of ['en', 'ro', 'ru']) {
    resetSite({locale});
    const root = render(jsx(DownloadsPage, {releaseData}));
    assert.equal(root.findAll(node => node.props.id === 'windows-legacy').length, 1);
    const legacy = root.byId('windows-legacy');
    const content = textOf(legacy);
    const hosts = root.hosts(legacy.children);
    const links = hosts.filter(node => node.type === 'a').map(node => node.props.href);
    const installerLinks = hosts.filter(node => node.type === 'a' && node.props.className?.startsWith('download-installer'))
      .map(node => node.props.href);
    assert.deepEqual(installerLinks.sort(), assets.map(asset => asset.url).sort());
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
    const modernAssets = platformAssetsForTest('windows');
    assert.ok(modernAssets.length);
    assert.ok(modernAssets.every(asset => modernLinks.includes(asset.url)));
    assert.ok(!modernLinks.some(url => assets.some(asset => asset.url === url)));
    assertObservedPlatforms(root, releaseData.platforms.map(platform => platform.id).filter(id => id !== 'linux-cli'));
    root.unmount();

    const menu = render(jsx(Downloads, {optionsOnly: true, releaseData}));
    menu.fire(menu.find('button'), 'onClick');
    assert.equal(menu.findAll(node => node.type === 'a' && node.props.href === '/downloads#windows-legacy').length, 1);
    const option = menu.find(node => node.type === 'a' && node.props.href === '/downloads#windows-legacy');
    assert.ok(textOf(option).includes(catalog['platform_windows-legacy'][locale]));
    assert.ok(textOf(option).includes(catalog['downloadHint_windows-legacy'][locale]));
    menu.unmount();
    const stats = render(jsx(DownloadStats, {stats: {asOf: '2026-12-25', platforms: {windows: 22}}, platforms: releaseData.platforms}));
    assert.equal(stats.findAll('li').length, 1);
    assert.ok(textOf(stats.find('li')).includes('22Windows'));
    assert.equal(textOf(stats.find('li').children.at(-1)), 'Windows');
    stats.unmount();
  }
  const unpublished = render(jsx(DownloadsPage, {releaseData: withoutLegacyRelease}));
  assert.equal(unpublished.findAll(node => node.props.id === 'windows-legacy').length, 0);
  assert.equal(unpublished.findAll(node => node.type === 'a' && node.props.href === '#windows-legacy').length, 0);
  assertObservedPlatforms(unpublished, withoutLegacyRelease.platforms.map(platform => platform.id)
    .filter(id => id !== 'linux-cli' && id !== 'windows-legacy'));
  unpublished.unmount();
  const unpublishedMenu = render(jsx(Downloads, {optionsOnly: true, releaseData: withoutLegacyRelease}));
  unpublishedMenu.fire(unpublishedMenu.find('button'), 'onClick');
  assert.equal(unpublishedMenu.findAll(node => node.type === 'a' && node.props.href === '/downloads#windows-legacy').length, 0);
  unpublishedMenu.unmount();
});

function platformAssetsForTest(platform) {
  return release.assets.filter(asset => asset.platform === platform);
}

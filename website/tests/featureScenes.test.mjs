import './support/register.mjs';
import {afterEach, test} from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {jsx, render, textOf} from './support/react.mjs';
import {resetSite} from './support/site.mjs';
import {installBrowser} from './support/browser.mjs';

const json = async path => JSON.parse(await readFile(new URL(`../src/${path}`, import.meta.url), 'utf8'));
const catalog = await json('i18n/catalog.json');
const {revision} = await json('data/screenshotRevision.json');
const scenes = await import('../src/components/FeatureScenes.jsx');
const {default: useScenePlayback} = await import('../src/components/useScenePlayback.js');
const {default: DownloadStats, DownloadTotal} = await import('../src/components/DownloadStats.jsx');
const reduced = '(prefers-reduced-motion: reduce)';
let browser;
afterEach(() => {
  browser?.restore();
  browser = null;
  resetSite();
});

const classes = node => String(node.props.className || '').split(/\s+/);
const all = (root, name) => root.findAll(node => classes(node).includes(name));
const one = (root, name) => all(root, name)[0];
const sources = root => root.findAll(node => node.type === 'img').map(node => node.props.src);
const links = root => root.findAll(node => node.type === 'a').map(node => node.props.href);

function playback() {
  let picture;
  const Probe = () => {
    const [ref, state] = useScenePlayback();
    return jsx('div', {ref, 'data-state': state});
  };
  const root = render(jsx(Probe, {}), {decorate: element => {
    picture = element;
  }});
  return {root, picture, state: () => root.find(node => node.type === 'div').props['data-state']};
}

test('a scene keeps its finished picture without a browser observer or with reduced motion', () => {
  browser = installBrowser();
  delete browser.window.IntersectionObserver;
  assert.equal(playback().state(), 'static');
  browser.restore();
  browser = installBrowser({media: {[reduced]: true}});
  assert.equal(playback().state(), 'static');
  assert.equal(browser.IntersectionObserver.instances.length, 0);
});

test('a scene plays while it is on screen and holds when it leaves', () => {
  browser = installBrowser();
  const {root, picture, state} = playback();
  const [observer] = browser.IntersectionObserver.instances;
  assert.equal(state(), 'ready');
  assert.equal(observer.options.threshold, .35);
  assert.deepEqual([...observer.observed], [picture]);
  observer.trigger([{target: picture, isIntersecting: true}]);
  root.flush();
  assert.equal(state(), 'playing');
  observer.trigger([{target: picture, isIntersecting: false}]);
  root.flush();
  assert.equal(state(), 'paused');

  const motion = browser.media(reduced);
  motion.matches = true;
  motion.dispatch('change');
  assert.equal(state(), 'static');
  assert.equal(observer.disconnected, 1);
  motion.matches = false;
  motion.dispatch('change');
  assert.equal(state(), 'ready');
  const [, second] = browser.IntersectionObserver.instances;
  root.unmount();
  assert.equal(second.disconnected, 1);
  assert.equal(motion.count('change'), 0);
});

test('feature scenes show the app captures of the page language beside their guides', () => {
  browser = installBrowser({media: {[reduced]: true}});
  resetSite({locale: 'ro', baseUrl: '/preview/'});
  const guide = (device, name) => `/preview/img/guide/${device}/ro/${name}.png?v=${revision}`;
  const nfc = render(jsx(scenes.NfcScene, {}));
  assert.deepEqual(sources(nfc), ['/preview/img/card.png', guide('iphone', 'batch-current'), guide('iphone', 'success')]);
  const sheet = one(nfc, 'nfc-sheet');
  assert.equal(textOf(sheet), catalog.sceneNfcSheetTitle.ro + catalog.sceneNfcSheetHold.ro + catalog.sceneNfcSheetDone.ro + catalog.sceneNfcSheetCancel.ro);
  assert.deepEqual(nfc.findAll(node => node.type === 'svg' && node.props.viewBox === '0 0 64 64').map(icon => icon.children[0].type), ['rect', 'circle']);
  assert.equal(all(nfc, 'scene-disc').length, 1);
  assert.deepEqual(links(nfc), ['/docs/platforms/ios/', '/docs/platforms/android/']);
  assert.equal(textOf(nfc.find(node => node.type === 'h3')), `${catalog.sceneNfcTitle.ro} ${catalog.sceneNfcAccent.ro}`);
  assert.equal(nfc.find(node => node.type === 'section').props['aria-labelledby'], 'scene-nfc');
  assert.equal(all(nfc, 'scene-wave').length, 3);
  assert.equal(textOf(one(nfc, 'scene-badge')), catalog.sceneSigned.ro);
  const picture = one(nfc, 'scene-visual');
  assert.equal(picture.props['aria-hidden'], 'true');
  assert.equal(picture.props['data-state'], 'static');

  const reader = render(jsx(scenes.PhoneReaderScene, {}));
  assert.ok(classes(reader.find(node => node.type === 'section')).includes('scene-flip'));
  assert.deepEqual(sources(reader), [guide('macos', 'sign'), guide('macos', 'success'), '/preview/img/card.png', guide('iphone', 'pin')]);
  assert.deepEqual(links(reader), ['/docs/signing']);
  assert.equal(all(reader, 'scene-link')[0].children.length, 3);

  const agent = render(jsx(scenes.AgentScene, {}));
  assert.deepEqual(sources(agent), [guide('macos', 'mcp-review')]);
  assert.deepEqual(links(agent), ['/docs/integrations/mcp-agents/', '/docs/mcp-moldsign/']);
  assert.equal(textOf(one(agent, 'agent-prompt')), `› ${catalog.sceneAgentPrompt.ro}`);
  assert.equal(textOf(one(agent, 'agent-wait')), catalog.sceneAgentWaiting.ro);
  assert.equal(textOf(one(agent, 'agent-tool')), 'eSemnBun · prepare_signing');
  for (const root of [nfc, reader, agent]) {
    assert.ok(sources(root).length && root.findAll(node => node.type === 'img').every(node => node.props.alt === '' && node.props.loading === 'lazy'));
  }
});

test('scene pictures start to move once the page is in a browser', () => {
  browser = installBrowser();
  const root = render(jsx(scenes.NfcScene, {}));
  assert.equal(one(root, 'scene-visual').props['data-state'], 'ready');
  assert.equal(browser.IntersectionObserver.instances.length, 1);
});

test('feature, platform and trust pictures carry their texts and links', () => {
  browser = installBrowser();
  resetSite({locale: 'ru'});
  const cards = render(jsx(scenes.FeatureCards, {}));
  const articles = cards.findAll(node => node.type === 'article');
  assert.deepEqual(cards.findAll(node => node.type === 'h3').map(textOf), [1, 2, 3, 4, 5, 6].map(n => catalog[`feature${n}`].ru));
  assert.deepEqual(articles.map(article => textOf(article.children.at(-1))), [1, 2, 3, 4, 5, 6].map(n => catalog[`feature${n}Body`].ru));
  assert.equal(new Set(articles.map(article => article.props.style['--tone'])).size, 6);
  assert.deepEqual(sources(cards), ['saved-cards', 'identity', 'stamp', 'verify', 'browser'].map(name => `/img/guide/iphone/ru/${name}.png?v=${revision}`));
  const shots = all(cards, 'feature-shot');
  assert.ok(shots.length === 6 && shots.every(shot => shot.props['aria-hidden'] === 'true'));
  assert.ok(classes(shots[2]).includes('feature-shot-stamp'));
  assert.deepEqual(one(cards, 'feature-terminal').children.slice(1).map(textOf),
    ['$ esemnbun readers', '$ esemnbun sign contract.pdf', '$ esemnbun verify contract-semnat.pdf']);

  resetSite({baseUrl: '/preview/'});
  const platform = render(jsx(scenes.PlatformCard, {id: 'linux'}));
  assert.deepEqual(sources(platform), ['/preview/img/landing/linux/ready-light.png', '/preview/img/landing/linux/ready-dark.png']);
  assert.deepEqual(links(platform), ['/docs/platforms/linux/', '/docs/platforms/linux/']);
  const [shot] = all(platform, 'platform-shot');
  assert.equal(shot.props.tabIndex, -1);
  assert.equal(shot.props['aria-hidden'], 'true');
  assert.equal(textOf(platform.find(node => node.type === 'h3')), catalog.linuxSearchTitle.en);

  const trust = render(jsx(scenes.TrustVisual, {}));
  assert.deepEqual(sources(trust), ['/preview/img/card.png']);
  assert.equal(all(trust, 'trust-ring').length, 2);
  assert.equal(one(trust, 'trust-visual').props['aria-hidden'], 'true');
  for (const name of ['check', 'document', 'bluetooth', 'lock']) {
    const icon = render(jsx(scenes.SceneIcon, {name})).find(node => node.type === 'svg');
    assert.ok(icon.children.length, name);
    assert.doesNotMatch(JSON.stringify(icon.children.map(child => child.props.d || '')), /\.\d00/);
  }
});

// The stylesheet places the pictures. A rule that starts a line, as an object of its declarations.
const css = await readFile(new URL('../src/css/custom.css', import.meta.url), 'utf8');
function rule(selector) {
  const at = css.indexOf(`\n${selector}{`);
  assert.ok(at >= 0, selector);
  return Object.fromEntries(css.slice(at + selector.length + 2, css.indexOf('}', at)).split(';').filter(Boolean).map(part => {
    const colon = part.indexOf(':');
    return [part.slice(0, colon).trim(), part.slice(colon + 1).trim()];
  }));
}
const number = value => Number.parseFloat(value);

// Places are in hundredths of the picture's width. The chip of card.png sits at 90.7% of the card's width and
// half its height, where the trust rings mark it; the card turns about its middle.
function cardScene(scene) {
  const visual = rule(`.scene-${scene} .scene-visual`), card = rule(`.scene-${scene} .scene-card`);
  const phone = rule(`.scene-${scene} .scene-phone`), wave = rule(`.scene-${scene} .scene-wave`);
  const [across, down] = visual['aspect-ratio'].split('/').map(Number);
  const height = 100 * down / across;
  const cardWidth = number(card.width), cardHeight = cardWidth * 667 / 1080;
  const chip = transform => {
    const [, x, y, turn] = /^translate\((-?[\d.]+)%?,(-?[\d.]+)%?\) rotate\((-?[\d.]+)deg\)$/.exec(transform);
    const reach = (.907 - .5) * cardWidth, angle = turn * Math.PI / 180;
    return {x: number(card.left) + x * cardWidth / 100 + cardWidth / 2 + reach * Math.cos(angle),
      y: number(card.top) * height / 100 + y * cardHeight / 100 + cardHeight / 2 + reach * Math.sin(angle)};
  };
  const loop = new RegExp(`@keyframes ${scene}-card\\{([^\\n]*)\\}\\}`).exec(css)[1];
  return {
    loop, held: card.transform, chip, chipWidth: cardWidth / 10,
    phone: {left: number(phone.left), top: number(phone.top) * height / 100, width: number(phone.width), height: number(phone.width) * 2622 / 1206},
    wave: {x: number(wave.left), y: number(wave.top) * height / 100},
  };
}

test('the chip end of the card goes behind the top of the phone, where the phone reads it', () => {
  for (const scene of ['nfc', 'reader']) {
    const {loop, held, chip, chipWidth, phone, wave} = cardScene(scene);
    // The finished picture is the frame the loop holds while the card is read.
    assert.ok(loop.includes(`{transform:${held}}`), scene);
    const read = chip(held);
    const across = (read.x - phone.left) / phone.width, down = (read.y - phone.top) / phone.height;
    assert.ok(across > .2 && across < .8, `${scene}: chip ${across.toFixed(2)} across the phone`);
    assert.ok(down > .04 && down < .2, `${scene}: chip ${down.toFixed(2)} down the phone`);
    // The waves start at the chip.
    assert.ok(Math.hypot(wave.x - read.x, wave.y - read.y) < 2, `${scene}: waves ${JSON.stringify(wave)}, chip ${JSON.stringify(read)}`);
    // Before the card moves, and when it has come up beside the phone, the chip is in view left of the phone:
    // the reader sees which end goes in.
    const [rest, raised] = [...loop.matchAll(/transform:(translate\([^)]*\) rotate\([^)]*\))/g)].map(match => chip(match[1]));
    for (const place of [rest, raised]) assert.ok(place.x + chipWidth / 2 < phone.left, `${scene}: chip at ${place.x.toFixed(1)}, phone from ${phone.left}`);
    assert.ok(Math.abs(raised.y - read.y) < 5 && raised.y < rest.y - 20, `${scene}: the card comes up first, then slides in`);
  }
});

test('the rings around the chip stay inside their section on a narrow screen', () => {
  // They grow to 2.4 times their size beside the right edge of a phone. Unclipped, the page became wider than the
  // screen for a moment on every loop and a phone browser fitted it again: the whole page jumped.
  assert.match(css, /@keyframes trust-ring\{[^\n]*scale\(2\.4\)/);
  assert.equal(rule('.trust-section').overflow, 'hidden');
  // The scenes clip their own waves the same way.
  assert.match(css, /\n\.scene\{[^}]*overflow:hidden/);
});

const platforms = [
  {id: 'ios', icon: 'ios', name: {en: 'iPhone and iPad', ro: 'iPhone și iPad'}},
  {id: 'linux', icon: 'linux', name: {en: 'Linux'}},
  {id: 'windows', icon: 'windows', name: {en: 'Windows'}},
];

test('download counts list the platforms that have one, with a dated note', () => {
  resetSite({locale: 'ro'});
  const stats = {asOf: '2026-12-24', platforms: {ios: 1470, linux: 442, windows: 0}};
  const root = render(jsx(DownloadStats, {stats, platforms}));
  const group = one(root, 'download-stats');
  assert.equal(group.type, 'div');
  assert.equal(group.props.role, 'group');
  assert.equal(group.props['aria-label'], catalog.downloadStatsTitle.ro);
  assert.equal(textOf(one(root, 'download-stats-total')), `1.912${catalog.downloadStatsTitle.ro}`);
  const items = root.findAll(node => node.type === 'li');
  assert.deepEqual(items.map(item => textOf(item)), ['1.470iPhone și iPad', '442Linux']);
  assert.equal(root.find(node => node.type === 'ul').props.style['--download-stats-count'], 2);
  assert.equal(textOf(root.find(node => node.type === 'small')),
    catalog.downloadStatsNote.ro.replace('{date}', '24 decembrie 2026'));
  assert.equal(render(jsx(DownloadStats, {stats: {asOf: '', platforms: stats.platforms}, platforms})).findAll(node => node.type === 'div').length, 0);
  assert.equal(render(jsx(DownloadStats, {stats: {asOf: stats.asOf, platforms: {}}, platforms})).findAll(node => node.type === 'div').length, 0);
});

test('landing total is rounded down to hundreds and hidden until there is one', () => {
  const total = (platformCounts, asOf = '2026-12-24') => render(jsx(DownloadTotal, {stats: {asOf, platforms: platformCounts}}));
  const shown = total({ios: 470, android: 296, macos: 215, windows: 161, linux: 442});
  const link = shown.find(node => node.type === 'a');
  assert.equal(link.props.href, '/downloads');
  assert.equal(link.props.className, 'hero-downloads');
  assert.equal(textOf(link), `1,500+${catalog.downloadTotalClaim.en}`);
  resetSite({locale: 'ru'});
  assert.match(textOf(total({linux: 12345}).find(node => node.type === 'a')), /^12\s300\+/);
  assert.equal(total({linux: 99}).findAll(node => node.type === 'a').length, 0);
  assert.equal(total({linux: 5000}, '').findAll(node => node.type === 'a').length, 0);
});

import './support/register.mjs';
import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {jsx, render, textOf} from './support/react.mjs';

const json = async file => JSON.parse(await readFile(new URL(`../src/data/${file}`, import.meta.url), 'utf8'));
const references = await json('device-product-sources.json');
const copies = Object.fromEntries(await Promise.all(['en', 'ro', 'ru'].map(async locale => [locale, await json(`device-copy-${locale}.json`)])));
const {default: DevicesGuide} = await import('../src/components/DevicesGuide.jsx');

// Structure of a copy file without its wording: keys, list lengths and where text sits.
const shape = value => Array.isArray(value) ? value.map(shape)
 : value && typeof value === 'object' ? Object.fromEntries(Object.entries(value).map(([key, child]) => [key, shape(child)]))
 : typeof value;
// Identifiers that survive translation and carry the compatibility facts.
const facts = ['CosmoX', 'miniLector POCKET EVO', 'miniLector EVO', 'ACR39U', 'CardFS', 'IDPrime MD 930, 930 Plus', 'Fusion', 'Java',
 'SafeNet Authentication Client', 'PKCS#11', 'Mac App Store', 'MDQSign', 'mdtrustca', 'OTG', 'Flatpak', 'x86', 'x64', 'Windows RT', 'ARM',
 '7601', '9200', '9600', 'KB2533623', 'KB2919355', '4.6.1', '4.6.2', '4.8', 'Windows 7 SP1 x64', 'Windows 10+', 'macOS 15+'];

test('product references stay on official sites and identify downloads separately from clients', () => {
 const official = ['bit4id.com', 'acs.com.hk', 'semnatura.md', 'ftsafe.com', 'thalesgroup.com', 'apple.com', 'microsoft.com'];
 for (const [id, source] of Object.entries(references.sources)) {
  const url = new URL(source.url);
  assert.equal(url.protocol, 'https:', id);
  assert.ok(official.some(domain => url.hostname === domain || url.hostname.endsWith(`.${domain}`)), id);
 }
 assert.equal(references.sources['acr39u-drivers'].kind, 'driver');
 assert.equal(references.sources.sac.kind, 'middleware');
 assert.equal(references.sources['acs-client'].kind, 'middleware');
});

test('all languages preserve the evidence levels and supported profile boundaries', () => {
 const {sourceLabels: _, ...english} = copies.en;
 for (const [locale, copy] of Object.entries(copies)) {
  const {sourceLabels, ...content} = copy;
  assert.deepEqual(shape(content), shape(english), locale);
  for (const id of Object.keys(sourceLabels)) assert.ok(references.sources[id], `${locale}: ${id}`);
  assert.deepEqual(copy.readerSummaries.map(summary => summary.status), ['tested', 'candidate'], locale);
  assert.deepEqual(copy.readerRows.map(row => row.status), ['tested', 'candidate', 'candidate'], locale);
  assert.deepEqual(copy.tokenRows.map(row => [row.status, row.path]),
   [['experimental', 'native'], ['experimental', 'native'], ['installed', 'client'], ['installed', 'client']], locale);
  assert.deepEqual(copy.tokenRows.map(row => Boolean(row.flag)), [false, false, false, true], locale);
  for (const rows of ['readerRows', 'tokenRows']) {
   assert.deepEqual(copy[rows].map(row => row.links), copies.en[rows].map(row => row.links), `${locale}: ${rows}`);
  }
  for (const row of [...copy.readerRows, ...copy.tokenRows]) {
   assert.ok(copy[row.status], row.name);
   for (const id of row.links) {
    assert.ok(references.sources[id], `${locale}: ${id}`);
    assert.ok(copy.kinds[references.sources[id].kind], `${locale}: ${id}`);
   }
  }
  assert.equal(copy.readerHeadings.length, 4, locale);
  assert.equal(copy.tokenHeadings.length, 5, locale);
  assert.equal(copy.legacyRows.length, 3, locale);
  assert.deepEqual(copy.legacyRows.map(row => row.name), ['Windows 7 SP1', 'Windows 8', 'Windows 8.1'], locale);
  for (const [index, marker] of [['7601', 'KB2533623'], ['9200', '4.6.2'], ['9600', 'KB2919355']].entries()) {
   const row = JSON.stringify(copy.legacyRows[index]);
   assert.ok(row.includes(marker[0]) && row.includes(marker[1]) && row.includes('4.6.1'), `${locale}: ${marker}`);
  }
  const tokenNames = copy.tokenRows.map(row => row.name).join(' ');
  assert.match(tokenNames, /930 Plus \/ 940/);
  assert.match(tokenNames, /ACOS5-64 v2/);
  assert.equal(copy.tokenPolicy.length, 5, locale);
  assert.match(copy.tokenPolicy.join(' '), /MDQSign/);
  assert.match(copy.tokenPolicy.join(' '), /mdtrustca/);
  const text = JSON.stringify(content);
  for (const fact of facts) assert.ok(text.includes(fact), `${locale}: ${fact}`);
 }
});

test('localized guide links and matrix semantics remain usable without client state', () => {
 const sources = new Set(Object.values(references.sources).map(source => source.url));
 for (const [locale, copy] of Object.entries(copies)) {
  const root = render(jsx(DevicesGuide, {locale}));
  assert.equal(root.findAll('h1').length, 1);
  assert.equal(textOf(root.find('h1')), copy.title);
  const navigation = root.find('nav');
  assert.equal(navigation.props['aria-label'], copy.navigation);
  const sections = ['readers', 'tokens', 'adapters', 'drivers'];
  const jumps = root.hosts(navigation.children).filter(node => node.type === 'a');
  assert.deepEqual(jumps.map(link => link.props.href), sections.map(id => `#${id}`));
  for (const [index, id] of sections.entries()) {
   assert.ok(textOf(jumps[index]).includes(copy[id]) && textOf(jumps[index]).includes(copy.chooser[id]), `${locale}: ${id}`);
   assert.equal(root.byId(id).type, 'h2');
  }
  for (const id of ['usb-c', 'lightning', 'buy', 'legacy-windows']) assert.ok(root.byId(id), `${locale}: ${id}`);

  // One reader matrix and one token matrix per signing path, each named by a visible heading.
  const tables = root.findAll('table');
  assert.equal(tables.length, 3);
  assert.deepEqual(tables.map(table => table.props['aria-labelledby']), ['readers', 'tokens-native', 'tokens-client']);
  for (const table of tables) assert.ok(root.byId(table.props['aria-labelledby']));
  assert.equal(textOf(root.byId('tokens-native')), copy.tokenPaths.native.title);
  assert.equal(textOf(root.byId('tokens-client')), copy.tokenPaths.client.title);
  assert.deepEqual(tables.map(table => root.hosts(table.children).filter(node => node.props.role === 'rowheader').length), [3, 2, 2]);
  assert.deepEqual(tables.map(table => root.hosts(table.children).filter(node => node.props.scope === 'col').length), [4, 5, 5]);
  for (const row of root.findAll(node => node.props.role === 'row').filter(node => root.hosts(node.children).some(cell => cell.props.role === 'cell'))) {
   const cells = root.hosts(row.children).filter(node => node.props.role === 'cell');
   assert.ok(cells.every(cell => textOf(cell).trim().length > 0));
  }
  const readerTable = textOf(tables[0]);
  const clientTable = textOf(tables[2]);
  assert.ok(readerTable.includes(copy.tested) && readerTable.includes(copy.candidate));
  assert.ok(textOf(tables[1]).includes(copy.experimental) && !textOf(tables[1]).includes(copy.installed));
  assert.ok(clientTable.includes(copy.installed) && clientTable.includes(copy.tokenRows[3].flag));

  // Every status label is explained once in the legend, and the preview states stay visible.
  const page = root.text();
  for (const status of ['tested', 'candidate', 'experimental', 'installed']) assert.ok(page.includes(copy.legend[status]), `${locale}: ${status}`);
  for (const key of ['tokenStatusTitle', 'tokenStatus', 'tokenBuyNote', 'readerBuyNote', 'legacyBadge', 'legacyIntro', 'vendorLimits', 'adapterNotTested', 'direction']) {
   assert.ok(page.includes(copy[key]), `${locale}: ${key}`);
  }
  for (const line of [...copy.tokenPolicy, ...copy.legacyFacts, ...copy.legacyLimits, ...copy.usbPoints, ...copy.lightningPoints]) {
   assert.ok(page.includes(line), `${locale}: ${line}`);
  }
  const disclosure = root.find('details');
  assert.equal(textOf(root.hosts(disclosure.children).find(node => node.type === 'summary')), copy.legacyDetails);
  const legacy = root.byId('legacy-windows');
  assert.equal(root.hosts(legacy.children).filter(node => node.type === 'a' && !sources.has(node.props.href)).length, 0);

  // External links come only from the researched source list; internal links stay in the language.
  const links = root.findAll('a');
  const local = path => locale === 'en' ? path : `/${locale}${path}`;
  for (const link of links) {
   const href = link.props.href;
   assert.ok(sources.has(href) || href.startsWith('#') || [local('/downloads/'), local('/docs/start/')].includes(href), `${locale}: ${href}`);
   assert.ok(textOf(link).trim().length > 0, `${locale}: ${href}`);
   if (href.startsWith('#')) assert.ok(root.byId(href.slice(1)), `${locale}: ${href}`);
  }
  const hrefs = links.map(link => link.props.href);
  assert.ok(hrefs.includes(local('/downloads/')));
  assert.ok(hrefs.includes(local('/docs/start/')));
  for (const id of ['pocket', 'bit4id-support', 'evo', 'acr39u', 'acr39u-drivers', 'acr39u-shop', 'stisc', 'stisc-offices', 'epass', 'safenet', 'sac',
   'cryptomate', 'acs-client', 'apple-usbc', 'apple-lightning', 'apple-power', 'apple-direction', 'windows-runtime', 'windows-loader', 'windows-update']) {
   assert.ok(hrefs.includes(references.sources[id].url), `${locale}: ${id}`);
  }
  assert.ok(root.hosts(root.byId('lightning').children).some(node => node.props.href === references.sources['apple-power'].url));

  const photos = root.findAll('img').map(image => image.props.src);
  assert.ok(photos.includes('/img/devices/usb-c-apple.jpg'));
  assert.ok(photos.includes('/img/devices/lightning-camera.jpg'));
  assert.ok(photos.includes('/img/devices/lightning-usbc.jpg'));
  assert.ok(!photos.some(path => path.includes('anker')));
  assert.ok(root.hosts(root.byId('usb-c').children).some(node => node.type === 'img' && node.props.src === '/img/devices/usb-c-apple.jpg'));
  assert.ok(root.hosts(root.byId('lightning').children).some(node => node.type === 'img' && node.props.src === '/img/devices/lightning-camera.jpg'));
  root.unmount();
 }
});

import './support/register.mjs';
import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFile, stat} from 'node:fs/promises';
import {jsx, render, textOf} from './support/react.mjs';

const website = new URL('../', import.meta.url);
const json = async file => JSON.parse(await readFile(new URL(`src/data/${file}`, website), 'utf8'));
const references = await json('device-product-sources.json');
const locales = ['en', 'ro', 'ru'];
const copies = Object.fromEntries(await Promise.all(locales.map(async locale => [locale, await json(`device-copy-${locale}.json`)])));
const {default: DevicesGuide} = await import('../src/components/DevicesGuide.jsx');
const {sources, assets, products} = references;
const support = await json('device-matrix.json');

// Structure of a copy file without its wording: keys, list lengths and where text sits.
const shape = value => Array.isArray(value) ? value.map(shape)
 : value && typeof value === 'object' ? Object.fromEntries(Object.entries(value).map(([key, child]) => [key, shape(child)]))
 : typeof value;
const words = text => text.split(/\s+/).filter(word => /[\p{L}\p{N}]/u.test(word));
// What a visitor reads before opening anything: a collapsed section contributes only its summary.
const visible = (node, skip = () => false) => typeof node === 'string' ? node
 : skip(node) ? ''
 : (node.type === 'details' ? node.children.filter(child => child.type === 'summary') : node.children).map(child => visible(child, skip)).join(' ');
const inside = ([px, py], polygon) => polygon.reduce((hit, [x1, y1], index) => {
 const [x2, y2] = polygon[(index + 1) % polygon.length];
 return (y1 > py) !== (y2 > py) && px < (x2 - x1) * (py - y1) / (y2 - y1) + x1 ? !hit : hit;
}, false);

const lineup = [
 ['minilector-pocket-evo', 'bit4id miniLector POCKET EVO', 'reader', 'USB-A', 'tested'],
 ['epass2003', 'FEITIAN ePass2003', 'token', 'USB-A', 'tested'],
 ['fusion-type-a', 'SafeNet eToken Fusion Type A', 'token', 'USB-A', 'tested'],
 ['fusion-type-c', 'SafeNet eToken Fusion Type C', 'token', 'USB-C', 'tested'],
 ['etoken-5110', 'SafeNet eToken 5110', 'token', 'USB-A', 'profile'],
 ['cryptomate64', 'ACS CryptoMate64', 'token', 'USB-A', 'experimental'],
];
const ids = lineup.map(([id]) => id);
// Identifiers that survive translation and carry the compatibility limits. They live in the collapsed sections.
const facts = ['miniLector POCKET EVO', 'miniLector EVO', 'ACR39U', 'MoldSign', 'CardFS', 'IDPrime MD 930, 930 Plus', '940', '10.8-R6', '10.8-R9', 'BLED112', 'Fusion', 'Java',
 'SafeNet Authentication Client', 'FIDO', 'NFC', 'ACOS5-64 v2', 'PKCS#11', 'Nano, T2', 'Mac App Store', 'Flatpak', 'MDQSign', 'mdtrustca', 'OTG', 'CCID',
 'PC/SC', 'USB 3', 'x86', 'x64', 'Windows RT', 'ARM', '7601', '9200', '9600', 'KB2533623', 'KB2919355', '4.6.1', '4.6.2', '4.8', 'Windows 7 SP1 x64',
 'Windows 7+', 'Windows 8+', 'Windows 10+'];
const collapsedOnly = ['CardFS', 'ACOS5-64', 'MDQSign', 'Flatpak', 'KB2533623', 'KB2919355'];

test('references stay on official sites and record where every product photo comes from', async () => {
 const official = ['bit4id.com', 'acs.com.hk', 'semnatura.md', 'asp.gov.md', 'ftsafe.com', 'thalesgroup.com', 'apple.com', 'microsoft.com', 'globalsign.com'];
 const trusted = address => {
  const url = new URL(address);
  return url.protocol === 'https:' && official.some(domain => url.hostname === domain || url.hostname.endsWith(`.${domain}`));
 };
 for (const [id, source] of Object.entries(sources)) assert.ok(trusted(source.url) && source.label, id);
 assert.equal(sources['acr39u-drivers'].kind, 'driver');
 assert.equal(sources['safenet-driver'].kind, 'driver');
 assert.equal(sources.sac.kind, 'middleware');
 assert.equal(sources['acs-client'].kind, 'middleware');
 assert.equal(new URL(sources.sac.url).hostname, 'cpl.thalesgroup.com');
 for (const id of ['asp-reader-program', 'asp-reader-faq']) assert.equal(new URL(sources[id].url).hostname, 'www.asp.gov.md', id);
 assert.equal(new URL(sources.fusion.url).pathname, '/access-management/authenticators/etoken-fusion');
 assert.equal(sources.stisc.url, 'https://semnatura.md/productsdownloads');
 assert.equal(sources['stisc-offices'].url, 'https://semnatura.md/offices');

 // Exactly one reader and five separate tokens, each with its own official photograph.
 assert.deepEqual(products.map(product => [product.id, product.name, product.kind, product.connector, product.status]), lineup);
 for (const product of products) {
  const asset = assets[product.asset];
  assert.ok(asset, product.id);
  assert.ok(trusted(asset.origin) && asset.credit && asset.note, product.id);
  assert.match(asset.file, /^\/img\/devices\/[\w-]+\.(jpg|png|webp)$/, product.id);
  assert.ok(asset.width > 0 && asset.height > 0, product.id);
  assert.ok((await stat(new URL(`static${asset.file}`, website))).size > 0, product.id);
  assert.equal(Boolean(product.figure), Boolean(asset.figures), product.id);
  for (const {role, source} of product.links) assert.ok(sources[source] && role, `${product.id}: ${source}`);
  if (product.client) assert.equal(sources[product.client].kind, 'middleware', product.id);
 }
 const shared = products.filter(product => product.asset === 'fusion-series').map(product => product.id);
 assert.deepEqual(shared, ['fusion-type-a', 'fusion-type-c']);
 assert.equal(new Set(products.map(product => `${product.asset}#${product.figure || ''}`)).size, 6);
 assert.equal(assets['etoken-5110'].file, '/img/devices/etoken-5110.png');
 assert.match(assets['etoken-5110'].origin, /SafeNet-eToken-5110\.png$/);
 assert.equal(new URL(assets['minilector-pocket-evo'].origin).hostname, 'semnatura.md');
 assert.deepEqual(products.filter(product => product.client).map(product => [product.id, product.client]), [['etoken-5110', 'sac'], ['cryptomate64', 'acs-client']]);
});

test('the two Fusion cards frame different tokens of the manufacturer photograph', () => {
 const image = assets['fusion-series'];
 assert.equal(image.page, sources.fusion.url);
 assert.deepEqual([image.width, image.height], [900, 630]);
 const {'type-a': a, 'type-c': c} = image.figures;
 const centre = crop => [(crop.x + crop.width / 2) / image.width * 100, (crop.y + crop.height / 2) / image.height * 100];
 for (const crop of [a, c]) {
  assert.ok(crop.x >= 0 && crop.y >= 0 && crop.x + crop.width <= image.width && crop.y + crop.height <= image.height);
  assert.ok(crop.clip.length >= 3 && crop.clip.every(([x, y]) => x >= 0 && x <= 100 && y >= 0 && y <= 100));
  // The mask keeps the framed token and never reaches the NFC token in the middle of the photograph.
  assert.ok(inside(centre(crop), crop.clip));
  assert.ok(!inside([50, 50], crop.clip));
 }
 // Type A sits bottom left, Type C top right; neither mask keeps the other token.
 assert.ok(centre(a)[0] < 50 && centre(a)[1] > 50);
 assert.ok(centre(c)[0] > 50 && centre(c)[1] < 50);
 assert.ok(a.clip.every(([x, y]) => x <= 50 && y >= 50));
 assert.ok(c.clip.every(([x]) => x >= 45));
 assert.ok(!inside(centre(c), a.clip) && !inside(centre(a), c.clip));
});

test('all languages share one short schema and keep the limits in the collapsed sections', async () => {
 const {sourceLabels: _, ...english} = copies.en;
 for (const [locale, copy] of Object.entries(copies)) {
  const {sourceLabels, ...content} = copy;
  assert.deepEqual(shape(content), shape(english), locale);
  for (const id of Object.keys(sourceLabels)) assert.ok(sources[id], `${locale}: ${id}`);
  assert.deepEqual(Object.keys(copy.products), ids, locale);
  assert.deepEqual(Object.keys(copy.matrix.rows), support.rows.map(row => row.id), locale);
  for (const product of products) {
   const {alt, note} = copy.products[product.id];
   assert.ok(copy.kinds[product.kind] && copy.status[product.status], `${locale}: ${product.id}`);
   for (const flag of product.flags) assert.ok(copy.flags[flag], `${locale}: ${flag}`);
   for (const {role} of product.links) assert.ok(copy.roles[role], `${locale}: ${role}`);
   // Cards carry a photo description and at most one short sentence.
   assert.ok(alt.includes(product.name.split(' ').at(-1)), `${locale}: ${product.id}`);
   assert.ok(words(note).length <= 12 && (note.match(/[.!?]/g) || []).length <= 1, `${locale}: ${product.id}`);
  }
  assert.match(copy.products['fusion-type-a'].alt, /Type A.*USB-A/);
  assert.match(copy.products['fusion-type-c'].alt, /Type C.*USB-C/);
  assert.equal(copy.matrix.headings.length, support.systems.length + 1, locale);
  assert.equal(copy.functions.headings.length, support.functions.length + 1, locale);
  assert.equal(copy.systemsTable.headings.length, 3, locale);
  assert.equal(copy.systemsTable.rows.length, 5, locale);
  const systems = JSON.stringify(copy.systemsTable.rows);
  for (const requirement of ['Windows 10+', 'macOS 15+', 'iOS / iPadOS 17+', 'OTG', 'PC/SC']) assert.ok(systems.includes(requirement), `${locale}: ${requirement}`);
  const linuxApp = copy.systemsTable.rows.at(-1);
  assert.match(linuxApp.needs, /DEB\/RPM/, locale); // These package floors do not establish a Flatpak host minimum.
  for (const floor of ['Ubuntu 24.04+', 'Debian 13+', 'Fedora 40+']) assert.ok(linuxApp.needs.includes(floor), `${locale}: ${floor}`);
  for (const requirement of ['CLI RPM', 'Fedora 39+', 'Flatpak', 'GNOME 51', 'PC/SC']) assert.ok(copy.details.software.points[5].includes(requirement), `${locale}: ${requirement}`);
  assert.deepEqual(Object.keys(copy.details), ['evidence', 'reader', 'tokens', 'certificates', 'software', 'legacy', 'adapters'], locale);
  for (const [index, markers] of [['Windows 7 SP1', '7601', 'KB2533623'], ['Windows 8 ', '9200', '4.6.2'], ['Windows 8.1', '9600', 'KB2919355']].entries()) {
   const group = JSON.stringify(copy.details.legacy.groups[index]);
   for (const marker of [...markers, '4.6.1']) assert.ok(group.includes(marker), `${locale}: ${marker}`);
  }
  assert.equal(copy.details.tokens.groups.length, 4, locale);
  // Native USB is enabled by default; installed signing clients remain separate opt-ins.
  const defaults = {
   en: [/enabled by default/, /Settings/, /separate opt-ins/],
   ro: [/activate implicit/, /Setări/, /activare separată/],
   ru: [/включены по умолчанию/, /[Нн]астройк/, /отдельного включения/],
  }[locale];
  assert.match(copy.tokenNote, defaults[0], locale);
  assert.match(copy.tokenNote, defaults[1], locale);
  assert.match(copy.details.tokens.points[0], defaults[2], locale);
  assert.doesNotMatch(copy.tokenNote + copy.details.tokens.points.join(' '), /off by default|dezactivate implicit|по умолчанию выключены/i, locale);
  assert.equal(copy.details.certificates.points.length, 7, locale);
  assert.ok(copy.tokenNote.includes('0.2.28'), locale);
  const tokenDetails = JSON.stringify(copy.details.tokens);
  for (const marker of ['40 08 18', '40 30 18', 'MPass', 'SHA-1', 'SHA-256', 'asimionese']) assert.ok(tokenDetails.includes(marker), `${locale}: ${marker}`);
  for (const marker of ['Secret Service', 'PIN']) assert.ok(JSON.stringify(copy.details.certificates).includes(marker), `${locale}: ${marker}`);
  const mpass = copy.details.tokens.groups[1].points.join(' ');
  for (const marker of ['Fusion', 'IDPrime MD 940', 'SafeNet Authentication Client', 'MPass', 'Windows 7']) assert.ok(mpass.includes(marker), `${locale}: MPass ${marker}`);
  // Release 0.2.28 signs in with SafeNet and changes token PINs by itself. Older limits must not come back.
  const outdated = {en: /candidate|awaits|not available in eSemnBun|refuses the SHA-1/i, ro: /candidat|așteaptă|nu este disponibilă în eSemnBun|refuză cererea/i, ru: /кандидат|ожидает|недоступно|отклоняет запрос/i}[locale];
  assert.doesNotMatch(JSON.stringify(copy), outdated, locale);
  assert.match(copy.clientNote, {en: /installed separately/, ro: /instalează separat/, ru: /устанавливается отдельно/}[locale]);
  const clientPIN = copy.details.certificates.points[4];
  const protectedPolicy = {en: [/protected storage/, /successful signature/, /separately/], ro: [/stocarea protejată/, /semnătură reușită/, /separat/], ru: [/защищённом хранилище/, /успешной подписи/, /отдельно/]}[locale];
  for (const expression of protectedPolicy) assert.match(clientPIN, expression, locale);
  assert.doesNotMatch(clientPIN, /not saved|nu se salvează|не сохраняются/i, locale);
  const details = JSON.stringify(copy.details);
  for (const fact of facts) assert.ok(details.includes(fact), `${locale}: ${fact}`);
 }
 const pages = {en: 'src/pages/devices.md', ro: 'i18n/ro/docusaurus-plugin-content-pages/devices.md', ru: 'i18n/ru/docusaurus-plugin-content-pages/devices.md'};
 for (const [locale, file] of Object.entries(pages)) {
  const page = await readFile(new URL(file, website), 'utf8');
  assert.match(page, /^---\nhide_table_of_contents: true\ntitle: \S.*\ndescription: \S.*\n---\n/, locale);
  assert.ok(page.includes(`<DevicesGuide locale="${locale}"/>`), locale);
 }
});

test('the page leads with six product photos, then compatibility, then adapters', () => {
 const known = new Set(Object.values(sources).map(source => source.url));
 for (const [locale, copy] of Object.entries(copies)) {
  const root = render(jsx(DevicesGuide, {locale}));
  const order = root.hosts();
  const position = node => order.indexOf(node);
  const within = node => root.hosts(node.children);
  const local = path => locale === 'en' ? path : `/${locale}${path}`;
  const note = message => `${locale}: ${message}`;

  // A short heading and one sentence, with nothing between them and the product cards.
  assert.equal(root.findAll('h1').length, 1);
  assert.equal(textOf(root.find('h1')), copy.title);
  const header = root.find('header');
  assert.deepEqual(within(header).map(node => node.type), ['p', 'h1', 'p']);
  assert.ok(textOf(header).includes(copy.intro));
  const cards = root.findAll('article').filter(card => within(card).some(node => node.type === 'h2'));
  assert.equal(cards.length, 6);
  assert.equal(position(cards[0]), position(header) + within(header).length + 2, note('cards follow the heading'));
  assert.deepEqual(cards.map(card => textOf(within(card).find(node => node.type === 'h2'))), products.map(product => product.name));

  const photos = cards.map(card => within(card).filter(node => node.type === 'img'));
  for (const [index, product] of products.entries()) {
   const card = cards[index];
   const text = textOf(card);
   const asset = assets[product.asset];
   assert.equal(photos[index].length, 1, note(product.id));
   const [photo] = photos[index];
   assert.equal(photo.props.src, asset.file, note(product.id));
   assert.equal(photo.props.alt, copy.products[product.id].alt, note(product.id));
   assert.deepEqual([photo.props.width, photo.props.height], [asset.width, asset.height], note(product.id));
   for (const label of [copy.kinds[product.kind], product.connector, copy.status[product.status], copy.products[product.id].note, ...product.flags.map(flag => copy.flags[flag])]) {
    assert.ok(text.includes(label), note(`${product.id}: ${label}`));
   }
   assert.deepEqual(within(card).filter(node => node.type === 'a').map(link => link.props.href), product.links.map(link => sources[link.source].url), note(product.id));
   assert.equal(within(card).filter(node => node.type === 'p' && words(textOf(node)).length > 12).length, 0, note(product.id));
  }
  assert.equal(new Set(photos.map(([photo]) => photo.props.alt)).size, 6);
  assert.equal(new Set(photos.map(([photo]) => photo.props.src)).size, 5);

  // Each Fusion card shows its own token: same official file, different viewport and mask from the asset record.
  const framing = ['fusion-type-a', 'fusion-type-c'].map(id => {
   const product = products.find(item => item.id === id);
   const [photo] = photos[ids.indexOf(id)];
   const crop = assets[product.asset].figures[product.figure];
   const viewport = root.parents.get(photo.path);
   assert.equal(photo.props.src, '/img/devices/fusion-series.webp');
   assert.equal(viewport.props.style.aspectRatio, `${crop.width} / ${crop.height}`, note(id));
   const {width, left, top, clipPath} = photo.props.style;
   for (const [value, expected] of [[width, 900 / crop.width * 100], [left, -crop.x / crop.width * 100], [top, -crop.y / crop.height * 100]]) {
    assert.match(value, /%$/, note(id));
    assert.ok(Math.abs(parseFloat(value) - expected) < 0.01, note(`${id}: ${value}`));
   }
   assert.equal(clipPath, `polygon(${crop.clip.map(([x, y]) => `${x}% ${y}%`).join(',')})`, note(id));
   return JSON.stringify(photo.props.style);
  });
  assert.notEqual(framing[0], framing[1]);
  for (const [index, product] of products.entries()) {
   if (!product.figure) assert.equal(photos[index][0].props.style, undefined, note(product.id));
  }
  assert.equal(photos[ids.indexOf('etoken-5110')][0].props.src, '/img/devices/etoken-5110.png');

  // Anchors other pages link to.
  assert.equal(root.byId('readers'), cards[0]);
  assert.equal(root.byId('tokens'), cards[1]);
  for (const id of ['drivers', 'adapters']) assert.equal(root.byId(id).type, 'h2', note(id));
  for (const id of ['usb-c', 'lightning']) assert.equal(root.byId(id).type, 'article', note(id));
  for (const id of ['token-profiles', 'legacy-windows']) assert.equal(root.byId(id).type, 'details', note(id));
  assert.ok(position(cards[5]) < position(root.byId('drivers')) && position(root.byId('drivers')) < position(root.byId('adapters')));

  // The notice identifies supported native profiles; experimental status belongs to optional client paths.
  const notice = root.find(node => node.props.role === 'note');
  assert.ok(position(notice) > position(cards[5]) && position(notice) < position(root.byId('drivers')));
  assert.ok(textOf(notice).includes(copy.status.supported) && textOf(notice).includes(copy.tokenNote));
  assert.deepEqual(within(notice).filter(node => node.type === 'a').map(link => link.props.href), ['#token-profiles']);

  // Three tables, each named by a visible heading, with short cells.
  const tables = root.findAll('table');
  assert.deepEqual(tables.map(table => textOf(root.byId(table.props['aria-labelledby']))), [copy.matrix.title, copy.functions.title, copy.systemsTable.title]);
  const sizes = [[support.rows.length, support.systems.length], [support.rows.length, support.functions.length], [6, 2]];
  for (const [index, table] of tables.entries()) {
   const [rowCount, cellCount] = sizes[index];
   assert.equal(root.byId(table.props['aria-labelledby']).type, 'h3');
   assert.equal(within(table).filter(node => node.props.role === 'columnheader' && node.props.scope === 'col').length, cellCount + 1);
   const rows = within(table).filter(node => node.props.role === 'row' && within(node).some(cell => cell.props.role === 'cell'));
   assert.equal(rows.length, rowCount);
   for (const row of rows) {
    assert.equal(within(row).filter(node => node.props.role === 'rowheader' && node.props.scope === 'row').length, 1);
    const cells = within(row).filter(node => node.props.role === 'cell');
    assert.equal(cells.length, cellCount);
    for (const cell of cells) {
     const [label, body] = cell.children;
     assert.equal(label.props['aria-hidden'], 'true');
     assert.ok(textOf(label).trim().length > 0);
     const length = words(textOf(body)).length;
     assert.ok(length > 0 && length <= 12, note(textOf(body)));
    }
   }
  }
  const rowsOf = table => within(table).filter(node => node.props.role === 'row').slice(1);
  for (const [index, column] of ['needs', 'does'].entries()) {
   for (const [position_, row] of rowsOf(tables[index]).entries()) {
    const expected = support.rows[position_];
    assert.ok(textOf(row).includes(copy.matrix.rows[expected.id]), note(expected.id));
    for (const [at, cell] of within(row).filter(node => node.props.role === 'cell').entries()) {
     const value = expected[column][at];
     assert.ok(textOf(cell).includes(copy.states[value.replace('~', '')]), note(`${expected.id}: ${value}`));
     // The dot has a spoken name; it is not only a colour.
     const dots = within(cell).filter(node => node.props['aria-label'] === copy.states.untried);
     assert.equal(dots.length, value.endsWith('~') ? 1 : 0, note(`${expected.id}: ${value}`));
    }
   }
  }
  const systemRows = rowsOf(tables[2]);
  for (const [index, system] of copy.systemsTable.rows.entries()) {
   assert.ok([system.name, system.needs, system.driver].every(value => textOf(systemRows[index]).includes(value)), note(system.name));
  }
  const legacyRow = systemRows[5];
  const legacy = copy.systemsTable.legacy;
  assert.ok([legacy.name, legacy.badge, legacy.needs, legacy.driver].every(value => textOf(legacyRow).includes(value)));
  assert.deepEqual(within(legacyRow).filter(node => node.type === 'a').map(link => link.props.href), ['#legacy-windows']);

  // Detail stays collapsed in native disclosures: only the summaries are visible.
  const disclosures = root.findAll('details');
  assert.deepEqual(disclosures.map(node => node.props.id), ['evidence', 'reader-details', 'token-profiles', 'certificates', 'software', 'legacy-windows', 'adapter-details']);
  assert.deepEqual(disclosures.map(node => textOf(node.children[0])), Object.values(copy.details).map(detail => detail.title));
  assert.ok(disclosures.every(node => node.children[0].type === 'summary' && node.props.open === undefined));
  const collapsed = disclosures.map(node => textOf(node)).join(' ');
  for (const fact of facts) assert.ok(collapsed.includes(fact), note(fact));
  for (const detail of Object.values(copy.details)) {
   for (const line of [...(detail.points || []), ...(detail.groups || []).flatMap(group => [group.name, ...group.points]), ...(detail.limits || [])]) {
    assert.ok(collapsed.includes(line), note(line));
   }
  }
  const shown = root.tree.map(node => visible(node)).join(' ');
  for (const fact of collapsedOnly) assert.ok(!shown.includes(fact), note(`${fact} is collapsed`));
  for (const line of [copy.intro, copy.tokenNote, copy.clientNote, copy.compatibility.intro, legacy.badge, copy.adapters.intro, copy.adapters.usb.body, copy.adapters.lightning.body,
   copy.adapters.wrong.flag, copy.adapters.wrong.body, copy.adapters.untested, copy.notes]) {
   assert.ok(shown.includes(line), note(line));
  }
  // Minimal copy: no visible paragraph runs long, and the English page stays within its word budget
  // (product names, links and table values aside).
  const hidden = new Set(disclosures.flatMap(node => within(node)));
  for (const paragraph of root.findAll('p').filter(node => !hidden.has(node))) {
   assert.ok(words(textOf(paragraph)).length <= 30, note(textOf(paragraph)));
  }
  if (locale === 'en') {
   const prose = products.reduce((text, product) => text.replaceAll(product.name, ' '),
    root.tree.map(node => visible(node, child => child.type === 'a' || child.type === 'td')).join(' '));
   assert.ok(words(prose).length <= 590, `${words(prose).length} visible words`);
  }

  // The Windows 7, 8 and 8.1 app is a preview without any download link.
  const legacyDetails = root.byId('legacy-windows');
  for (const area of [legacyRow, legacyDetails]) {
   assert.ok(within(area).filter(node => node.type === 'a').every(link => link.props.href.startsWith('#') || known.has(link.props.href)));
  }
  assert.ok(textOf(legacyDetails).includes(copy.details.legacy.points[0]));

  // Adapters: Apple's photos, the connector direction, and the adapter that points the wrong way.
  for (const [id, image, product, text] of [['usb-c', '/img/devices/usb-c-apple.jpg', 'apple-usbc', copy.adapters.usb],
   ['lightning', '/img/devices/lightning-camera.jpg', 'apple-lightning', copy.adapters.lightning]]) {
   const card = root.byId(id);
   const pictures = within(card).filter(node => node.type === 'img');
   assert.deepEqual(pictures.map(picture => picture.props.src), [image], note(id));
   assert.ok(pictures[0].props.alt.trim().length > 0, note(id));
   assert.equal(textOf(root.byId(card.props['aria-labelledby'])), text.title, note(id));
   assert.deepEqual(within(card).filter(node => node.type === 'li' && root.parents.get(node.path).type === 'ol').map(textOf).map(step => step.replace('→', '')), text.flow, note(id));
   assert.ok(within(card).some(node => node.props.href === sources[product].url), note(id));
  }
  assert.ok(within(root.byId('lightning')).some(node => node.props.href === sources['apple-power'].url));
  const wrong = root.findAll('article').find(card => within(card).some(node => node.props.src === '/img/devices/lightning-usbc.jpg'));
  assert.ok(textOf(wrong).includes(copy.adapters.wrong.flag) && textOf(wrong).includes(copy.adapters.wrong.body));
  assert.ok(within(wrong).some(node => node.props.href === sources['apple-direction'].url));
  const pictures = root.findAll('img').map(picture => picture.props.src);
  assert.equal(pictures.length, 9);
  assert.ok(!pictures.some(path => path.includes('anker')));
  assert.ok(root.findAll('img').every(picture => picture.props.alt.trim().length > 0));

  // External links come only from the researched source list; internal links stay in the language.
  const links = root.findAll('a');
  for (const link of links) {
   const href = link.props.href;
   assert.ok(known.has(href) || href.startsWith('#') || [local('/downloads/'), local('/docs/start/')].includes(href), note(href));
   assert.ok(textOf(link).trim().length > 0, note(href));
   if (href.startsWith('#')) assert.ok(root.byId(href.slice(1)), note(href));
  }
  const hrefs = links.map(link => link.props.href);
  assert.equal(hrefs.filter(href => href === local('/downloads/')).length, 1);
  assert.equal(hrefs.filter(href => href === local('/docs/start/')).length, 1);
  assert.equal(textOf(links.find(link => link.props.href === local('/downloads/'))), copy.next.download);
  assert.equal(textOf(links.find(link => link.props.href === local('/docs/start/'))), copy.next.start);
  for (const id of ['asp-reader-program', 'asp-reader-faq', 'pocket', 'bit4id-support', 'evo', 'acr39u', 'acr39u-drivers', 'stisc', 'stisc-offices', 'epass', 'fusion',
   'safenet', 'sac', 'cryptomate', 'acs-client', 'apple-usbc', 'apple-lightning', 'apple-power', 'apple-direction', 'apple-ccid', 'windows-usb', 'windows-runtime',
   'windows-loader', 'windows-update', 'windows-ble', 'safenet-driver']) {
   assert.ok(hrefs.includes(sources[id].url), note(id));
  }
  root.unmount();
 }
});

test('the matrix keeps the facts of release 0.2.28', () => {
 const row = id => support.rows.find(item => item.id === id);
 const at = (id, system) => row(id).needs[support.systems.indexOf(system)];
 for (const item of support.rows) {
  for (const value of item.needs) assert.match(value, /^(none|driver|safenet|acs|adapter|phone|phoneAdapter|iphone|impossible)~?$/, item.id);
  for (const value of item.does) assert.match(value, /^(yes|no)~?$/, item.id);
 }
 // SafeNet needs a driver on Windows 7 to 8.1 only; installed clients exist on computers only.
 assert.deepEqual(row('idprime-940').needs, ['none', 'driver', 'none', 'none', 'none', 'none']);
 for (const [id, program] of [['java', 'safenet~'], ['cryptomate', 'acs~']]) assert.deepEqual(row(id).needs, [program, program, program, program, 'impossible', 'impossible']);
 assert.equal(at('phone', 'windows7'), 'adapter');
 // A computer reaches a card held to the phone through the phone connection.
 assert.deepEqual(row('eid-nfc').needs, ['phone', 'phoneAdapter', 'phone', 'phone', 'iphone', 'none']);
 const can = id => Object.fromEntries(support.functions.map((name, index) => [name, row(id).does[index]]));
 assert.deepEqual(support.rows.filter(item => can(item.id).changePin === 'yes').map(item => item.id), ['eid-reader', 'epass-new', 'idprime-940']);
 assert.deepEqual(support.rows.filter(item => can(item.id).mpass === 'no').map(item => item.id), ['idprime-930', 'java', 'cryptomate']);
});

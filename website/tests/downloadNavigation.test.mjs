import {test} from 'node:test';
import assert from 'node:assert/strict';
import {downloadPlatformFromHash, focusedDownloadPlatform} from '../src/components/downloadNavigation.mjs';
import {architectureRows, downloadPlatforms, linuxArchitecture, platformAssets, wideCards} from '../src/components/downloadAssets.mjs';

const section = (id, top, bottom) => ({id, top, bottom});
const choose = (sections, currentId = 'macos', top = 150, bottom = 750) =>
 focusedDownloadPlatform(sections, {currentId, top, bottom});

test('downloads select the latest installer for each architecture and keep CLI packages separate', () => {
 const assets = [
  {name: 'esemnbun_0.2.9_amd64.deb', version: '0.2.9', platform: 'linux', format: 'DEB', architecture: 'x64'},
  {name: 'esemnbun-cli_0.2.12_amd64.deb', version: '0.2.12', platform: 'linux-cli', format: 'DEB', architecture: 'x64'},
  {name: 'esemnbun_0.2.12_amd64.deb', version: '0.2.12', platform: 'linux', format: 'DEB', architecture: 'x64'},
  {name: 'esemnbun_0.2.11_arm64.deb', version: '0.2.11', platform: 'linux', format: 'DEB', architecture: 'ARM64'},
 ];
 assert.deepEqual(platformAssets(assets, 'linux'), [assets[2], assets[3], assets[1]]);
});

test('modern and compatibility Windows downloads never replace one another', () => {
 const assets = [
  {name: 'eSemnBun-1.4.0-x64.msi', platform: 'windows', version: '1.4.0', format: 'MSI', architecture: 'x64'},
  {name: 'esemnbun-cli-1.4.0-windows-x64.zip', platform: 'windows', version: '1.4.0', format: 'ZIP', architecture: 'x64'},
  ...['x86', 'x64'].map(architecture => ({name: `eSemnBun-Windows7-1.5.0-${architecture}.msi`, platform: 'windows-legacy', version: '1.5.0', format: 'MSI', architecture})),
  {name: 'eSemnBun-Windows7-1.5.0.zip', platform: 'windows-legacy', version: '1.5.0', format: 'ZIP', architecture: 'x86 / x64'},
 ];
 assert.deepEqual(platformAssets(assets, 'windows'), assets.slice(0, 2));
 assert.deepEqual(platformAssets(assets, 'windows-legacy'), assets.slice(2));
 assert.deepEqual(platformAssets([assets[4], assets[2], assets[3]], 'windows-legacy'), assets.slice(2));
 const platforms = [{id: 'windows'}, {id: 'windows-legacy'}, {id: 'linux-cli'}];
 assert.deepEqual(downloadPlatforms({platforms, assets: assets.slice(0, 2)}), platforms.slice(0, 1));
 assert.deepEqual(downloadPlatforms({platforms, assets}), platforms.slice(0, 2));
});

test('scrolling in either direction follows the card at the reading position', () => {
 assert.equal(choose([section('macos', -800, 200), section('windows', 220, 1200)]), 'windows');
 assert.equal(choose([section('macos', 180, 700), section('windows', 720, 1700)], 'windows'), 'macos');
});

test('a long card stays selected even when only a small percentage is visible', () => {
 assert.equal(choose([section('android', -600, 100), section('linux', 120, 6000)], 'android'), 'linux');
});

test('sticky controls are excluded from the reading area', () => {
 assert.equal(choose([section('ios', -100, 280), section('android', 300, 1000)], 'ios', 250), 'android');
});

test('gaps choose the closest section without selecting one outside the viewport', () => {
 assert.equal(choose([section('ios', 100, 330), section('android', 400, 900)], 'android'), 'ios');
 assert.equal(choose([section('ios', -500, 149), section('android', 600, 1000)], 'ios'), 'android');
});

test('short final sections are selected near the bottom of the document', () => {
 assert.equal(choose([section('android', -500, 120), section('linux', 160, 260)], 'android'), 'linux');
});

test('desktop columns preserve explicit selection when both contain the focus position', () => {
 const row = [section('macos', 180, 950), section('windows', 180, 1200)];
 assert.equal(choose(row, 'windows'), 'windows');
 assert.equal(choose(row, 'linux'), 'macos');
 assert.equal(choose([section('ios', -500, 300), section('android', -500, 650)], 'ios'), 'android');
});

test('header, footer and a fully obscured viewport retain the last selected platform', () => {
 assert.equal(choose([section('macos', 800, 1800)]), 'macos');
 assert.equal(choose([section('linux', -900, 100)], 'linux'), 'linux');
 assert.equal(choose([], 'windows'), 'windows');
 assert.equal(choose([section('ios', 0, 600)], 'ios', 750, 400), 'ios');
});

test('direct and legacy links resolve without interpreting unrelated page anchors', () => {
 const ids = ['macos', 'windows', 'ios', 'android', 'linux'];
 for (const id of ids) assert.equal(downloadPlatformFromHash(`#${id}`, ids), id);
 assert.equal(downloadPlatformFromHash('#linux-cli', ids), 'linux');
 assert.equal(downloadPlatformFromHash('#cli', ids), 'macos');
 for (const hash of ['', '#', '#unknown', '#__docusaurus_skipToContent_fallback']) {
  assert.equal(downloadPlatformFromHash(hash, ids), null);
 }
});

test('Linux files are put in one row for each processor, x86-64 first', () => {
 const file = (format, architecture, platform = 'linux') => ({name: `${platform}-${format}-${architecture}`, platform, format, architecture});
 const app = [file('RPM', 'ARM64'), file('RPM', 'x64'), file('DEB', 'x64'), file('DEB', 'ARM64'), {...file('FLATPAK'), architecture: undefined}];
 assert.deepEqual(architectureRows('linux', app), [
  {name: 'x86-64', assets: [app[2], app[1], app[4]]},
  {name: 'ARM64', assets: [app[3], app[0]]},
 ]);
 assert.equal(linuxArchitecture(app[4]), 'x86-64');
 assert.equal(linuxArchitecture(app[0]), 'ARM64');
 // One processor: one row without a name, in the order the files came.
 const one = [app[1], app[2], app[4]];
 assert.deepEqual(architectureRows('linux', one), [{name: null, assets: one}]);
 // A processor the page has no row for is not dropped: the files stay in one row.
 const unknown = [...app, file('DEB', 'riscv64')];
 assert.deepEqual(architectureRows('linux', unknown), [{name: null, assets: unknown}]);
 assert.equal(linuxArchitecture(unknown.at(-1)), undefined);
 // Other platforms keep their one list.
 const windows = [file('MSI', 'x64', 'windows'), file('MSI', 'ARM64', 'windows')];
 assert.deepEqual(architectureRows('windows', windows), [{name: null, assets: windows}]);
});

test('Linux takes a row of its own and so does a card left alone in a row of two', () => {
 const wide = (...ids) => [...wideCards(ids.map(id => ({id}))).values()];
 assert.deepEqual(wide('macos', 'windows', 'windows-legacy', 'ios', 'android', 'linux'), ['android', 'linux']);
 assert.deepEqual(wide('macos', 'windows', 'ios', 'android', 'linux'), ['linux']);
 assert.deepEqual(wide('macos', 'windows', 'ios'), ['ios']);
 assert.deepEqual(wide('macos', 'linux', 'windows', 'ios', 'android'), ['macos', 'linux', 'android']);
 assert.deepEqual(wide('macos', 'windows'), []);
 assert.deepEqual(wide(), []);
});

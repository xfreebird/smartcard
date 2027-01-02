// Keep one download per package/architecture, with desktop apps before CLI.
export function isCLI(asset) {
 return asset.platform === 'linux-cli' || asset.name.startsWith('esemnbun-cli-') ||
  (asset.platform === 'macos' && asset.format === 'TAR.GZ');
}
const versionOrder = new Intl.Collator('en', {numeric: true});

export function platformAssets(assets, platform) {
 const seen = new Set();
 return assets.filter(asset => (asset.platform === 'linux-cli' ? 'linux' : asset.platform) === platform)
  .sort((a, b) => Number(isCLI(a)) - Number(isCLI(b)) || versionOrder.compare(b.version || '0', a.version || '0') ||
   (platform === 'windows-legacy' ? Number(a.format === 'ZIP') - Number(b.format === 'ZIP') : 0))
  .filter(asset => {
   const key = [isCLI(asset) ? 'cli' : 'app', asset.format, asset.architecture || ''].join(':');
   if (seen.has(key)) return false;
   seen.add(key); return true;
  });
}

// The version of the apps. A package revision x.y.z.r is the x.y.z apps in new Linux packages: the page and the
// search data name x.y.z, and each Linux file shows its own version.
export function appVersion(version) {
 return String(version).split('.').slice(0, 3).join('.');
}

// Linux files by processor, x86-64 first, each row in one order of formats. A release that has files for one
// processor only gets one row without a name. The Flatpak bundle is built for x86-64 and does not say so in
// its name.
const linuxArchitectures = [['x64', 'x86-64'], ['ARM64', 'ARM64']];
const formatOrder = ['DEB', 'RPM', 'FLATPAK', 'TAR.GZ'];
export function linuxArchitecture(asset) {
 return (linuxArchitectures.find(([id]) => id === (asset.architecture || 'x64')) || [])[1];
}
export function architectureRows(platform, assets) {
 const rows = platform === 'linux' ? linuxArchitectures
  .map(([, name]) => ({name, assets: assets.filter(asset => linuxArchitecture(asset) === name)
   .sort((a, b) => formatOrder.indexOf(a.format) - formatOrder.indexOf(b.format))}))
  .filter(row => row.assets.length) : [];
 return rows.length > 1 && rows.reduce((count, row) => count + row.assets.length, 0) === assets.length
  ? rows : [{name: null, assets}];
}

// The page has two columns. Linux always takes a row of its own, and so does a card that would otherwise
// stand alone in its row with an empty place beside it.
export function wideCards(platforms) {
 const wide = new Set();
 let run = [];
 const close = () => { if (run.length % 2) wide.add(run[run.length - 1]); run = []; };
 for (const {id} of platforms) {
  if (id === 'linux') { close(); wide.add(id); } else run.push(id);
 }
 close();
 return wide;
}

// Offer compatibility downloads only after actual release files have been published.
export function downloadPlatforms(release) {
 return release.platforms.filter(platform => platform.id !== 'linux-cli' &&
  (platform.id !== 'windows-legacy' || platformAssets(release.assets, platform.id).length > 0));
}

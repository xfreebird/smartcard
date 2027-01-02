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

// Offer compatibility downloads only after actual release files have been published.
export function downloadPlatforms(release) {
 return release.platforms.filter(platform => platform.id !== 'linux-cli' &&
  (platform.id !== 'windows-legacy' || platformAssets(release.assets, platform.id).length > 0));
}

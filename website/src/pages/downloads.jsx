import React, {useMemo} from 'react';
import Layout from '@theme/Layout';
import Link from '@docusaurus/Link';
import useDocusaurusContext from '@docusaurus/useDocusaurusContext';
import PlatformIcon from '../components/PlatformIcon';
import useText from '../i18n/useText';
import release from '../data/release.json';
import downloadStats from '../data/download-stats.json';
import DownloadStats from '../components/DownloadStats';
import PackageDownloads from '../components/PackageDownloads';
import {StoreBadge} from '../components/MobileStores';
import {appVersion, architectureRows, downloadPlatforms, isCLI, linuxArchitecture, platformAssets, wideCards} from '../components/downloadAssets.mjs';
import useDownloadNavigation from '../components/useDownloadNavigation';

export default function DownloadsPage({releaseData = release}) {
 const platforms = useMemo(() => downloadPlatforms(releaseData), [releaseData]);
 const wide = useMemo(() => wideCards(platforms), [platforms]);
 const t = useText();
 const {i18n: {currentLocale}} = useDocusaurusContext();
 const {navRef, selectedPlatform, selectCard, navigate} = useDownloadNavigation(platforms);
 const text = value => value[currentLocale] || value.en;
 // ARM64 is named once the release has ARM64 files.
 const linuxArchitectures = platformAssets(releaseData.assets, 'linux').some(asset => asset.architecture === 'ARM64') ? 'x86-64 · ARM64' : 'x86-64';
 // Said beside the name of each Linux row, for people who do not know the name of their processor family.
 const architectureHint = {
  'x86-64': text({en: 'Intel and AMD processors: most computers', ro: 'procesoare Intel și AMD: majoritatea calculatoarelor', ru: 'процессоры Intel и AMD: большинство компьютеров'}),
  ARM64: text({en: 'ARM processors (aarch64)', ro: 'procesoare ARM (aarch64)', ru: 'процессоры ARM (aarch64)'}),
 };
 const installerInfo = asset => {
  if (isCLI(asset)) return {
   label: text({en: `CLI tools · ${asset.format}`, ro: `Instrumente CLI · ${asset.format}`, ru: `Инструменты CLI · ${asset.format}`}),
   description: asset.platform === 'linux-cli' ? t(asset.format === 'DEB' ? 'linuxMinimumDeb' : asset.format === 'RPM' ? 'linuxMinimumCliRpm' : 'linuxMinimumCliArchive')
    : text({en: 'Sign in the terminal with a card reader.', ro: 'Semnează în terminal cu un cititor de carduri.', ru: 'Подписывайте в терминале с помощью считывателя карт.'}),
  };
  if (asset.platform === 'macos' && asset.format === 'DMG') return {
   label: text({en: 'Desktop app · DMG', ro: 'Aplicație desktop · DMG', ru: 'Настольное приложение · DMG'}),
   description: text({en: 'Open the disk image and drag eSemnBun to Applications.', ro: 'Deschide imaginea de disc și trage eSemnBun în dosarul Aplicații.', ru: 'Откройте образ диска и перетащите eSemnBun в папку «Программы».'}),
  };
  if (asset.platform === 'windows' && asset.format === 'MSI') return {
   label: text({en: 'Desktop app installer · MSI', ro: 'Program de instalare desktop · MSI', ru: 'Установщик настольного приложения · MSI'}),
   description: text({en: 'Run the installer to install the Windows desktop app.', ro: 'Rulează programul de instalare pentru a instala aplicația desktop Windows.', ru: 'Запустите установщик для установки настольного приложения Windows.'}),
  };
  if (asset.platform === 'windows-legacy') return asset.format === 'ZIP' ? {
   label: text({en: 'Both MSI installers · ZIP', ro: 'Ambele instalatoare MSI · ZIP', ru: 'Оба MSI-установщика · ZIP'}),
   description: text({en: 'Extract the archive, then install one MSI for your Windows and middleware architecture.', ro: 'Extrage arhiva, apoi instalează un singur MSI pentru arhitectura Windows și a middleware-ului.', ru: 'Распакуйте архив и установите один MSI для архитектуры Windows и промежуточного ПО.'}),
  } : {
   label: text({en: 'Windows 7 / 8 / 8.1 installer · MSI', ro: 'Instalator Windows 7 / 8 / 8.1 · MSI', ru: 'Установщик для Windows 7 / 8 / 8.1 · MSI'}),
   description: text({en: 'For Windows 7 SP1, Windows 8 and Windows 8.1 Update only.', ro: 'Doar pentru Windows 7 SP1, Windows 8 și Windows 8.1 Update.', ru: 'Только для Windows 7 SP1, Windows 8 и Windows 8.1 Update.'}),
  };
  if (asset.platform === 'linux') {
   const minimum = {FLATPAK: 'linuxMinimumFlatpak', DEB: 'linuxMinimumDeb', RPM: 'linuxMinimumAppRpm'}[asset.format];
   return {
    label: text({en: `Desktop app · ${asset.format}`, ro: `Aplicație desktop · ${asset.format}`, ru: `Настольное приложение · ${asset.format}`}),
    description: minimum ? t(minimum) : undefined,
   };
  }
  return {label: t('downloadFormat').replace('{format}', asset.format)};
 };
 return <Layout title={t('downloadsTitle')} description={t('downloadsDescription')}>
  <main className="downloads-page">
   <header className="downloads-header">
    <span className="downloads-eyebrow">eSemnBun <span aria-hidden="true">/</span> {appVersion(releaseData.version)}</span>
    <h1>{t('downloadsTitle')}</h1><p>{t('downloadsDescription')}</p>
   </header>
   <DownloadStats stats={downloadStats} platforms={platforms}/>
   <nav ref={navRef} className="download-platform-nav" aria-label={t('choosePlatform')}
    style={{'--download-platform-count': platforms.length}}>
    {platforms.map(platform => <a key={platform.id} href={`#${platform.id}`}
     aria-current={selectedPlatform === platform.id ? 'location' : undefined}
     onClick={event => navigate(event, platform.id)}>
     <PlatformIcon name={platform.icon}/><span>{text(platform.name)}</span>
    </a>)}
   </nav>
   <div className="download-platform-grid">
    {platforms.map(platform => <section className={`download-platform-card${wide.has(platform.id) ? ' download-platform-card-wide' : ''}${selectedPlatform === platform.id ? ' download-platform-card-selected' : ''}`} id={platform.id} key={platform.id} aria-labelledby={`${platform.id}-title`}
     onClick={() => selectCard(platform.id)}>
     <div className="download-platform-heading">
      <span className="download-platform-symbol"><PlatformIcon name={platform.icon}/></span>
      <div className="download-platform-title"><h2 id={`${platform.id}-title`}><button type="button" className="download-platform-select" aria-pressed={selectedPlatform === platform.id} onClick={() => selectCard(platform.id)}>{text(platform.name)}</button></h2><p>{platform.id === 'linux' ? `${text({en: 'Desktop app and command-line tools', ro: 'Aplicație desktop și instrumente în linia de comandă', ru: 'Настольное приложение и инструменты командной строки'})} · ${linuxArchitectures}` : text(platform.requirements)}</p></div>
      {platform.store && <div className={['ios','android'].includes(platform.id) ? 'download-stores mobile-store-badges' : 'download-stores'}>
       {[platform.store, ...(platform.additionalStores || [])].map(store => <StoreBadge key={store.url} store={store} locale={currentLocale}/>)}
      </div>}
     </div>
     <div className="download-installers">
      {[false, true].map(cli => platformAssets(releaseData.assets, platform.id).filter(asset => isCLI(asset) === cli))
       .filter(assets => assets.length).map(assets => <React.Fragment key={isCLI(assets[0]) ? 'cli' : 'app'}>
       {platform.id !== 'android' && <h3 className="download-group-label">{isCLI(assets[0])
        ? text({en: 'Command-line tools', ro: 'Instrumente în linia de comandă', ru: 'Инструменты командной строки'})
        : text({en: 'Standalone app', ro: 'Aplicație independentă', ru: 'Отдельное приложение'})}</h3>}
       {architectureRows(platform.id, assets).map(row => <React.Fragment key={row.name || 'all'}>
        {row.name && <h4 className="download-architecture-label">{row.name} <small>{architectureHint[row.name]}</small></h4>}
        {row.assets.map(asset => {const info=installerInfo(asset);return <a className={isCLI(asset) ? 'download-installer' : 'download-installer download-installer-primary'} href={asset.url} key={asset.name} title={asset.name}>
         <PlatformIcon name="download"/><span><b>{info.label}</b>
         {info.description && <small>{info.description}</small>}
         <small>{[asset.version, platform.id === 'linux' ? linuxArchitecture(asset) : asset.architecture, `${(asset.size / 1_000_000).toFixed(1)} MB`].filter(Boolean).join(' · ')}</small></span>
         <PlatformIcon name="external"/>
        </a>;})}
       </React.Fragment>)}
      </React.Fragment>)}
      {platform.alternatives?.map(option => <a className="download-installer" href={option.url} key={option.url}>
       <PlatformIcon name="github"/><span><b>{text(option.label)}</b><small>{text(option.hint)}</small></span>
      </a>)}
     </div>
     <PackageDownloads platform={platform.id}/>
     <div className="download-card-footer">
      {platform.id === 'linux' && <p>{t('linuxMinimumScope')}</p>}
      {platform.installerNote && <p>{text(platform.installerNote)}</p>}
      {platform.noteKey && <p>{t(platform.noteKey)}</p>}
      <Link className="download-setup-link" to={platform.guide}>{t('setupGuide')} <span aria-hidden="true">↗</span></Link>
     </div>
    </section>)}
   </div>
   <aside className="downloads-requirements">
    <p>{t('downloadRequirementsBrief')}</p>
    <Link to="/docs/start">{t('guide')}</Link> · <Link to="/devices">{t('recommendedDevices')}</Link>
    <small>{t('storeAvailability')}</small>
   </aside>
  </main>
 </Layout>;
}

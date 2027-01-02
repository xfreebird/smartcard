import React from 'react';
import Layout from '@theme/Layout';
import Link from '@docusaurus/Link';
import Downloads from '../components/Downloads';
import SigningStory from '../components/SigningStory';
import useScrollReveal from '../components/useScrollReveal';
import useText from '../i18n/useText';
import MobileStores from '../components/MobileStores';
import useBrowserPlatform from '../components/useBrowserPlatform';
import Head from '@docusaurus/Head';
import useDocusaurusContext from '@docusaurus/useDocusaurusContext';
import release from '../data/release.json';
import {appVersion} from '../components/downloadAssets.mjs';
import downloadStats from '../data/download-stats.json';
import {DownloadTotal} from '../components/DownloadStats';
import {AgentScene, FeatureCards, NfcScene, PhoneReaderScene, PlatformCard, TrustVisual} from '../components/FeatureScenes';
export default function Home(){
 const t=useText();
 const landing=useScrollReveal();
 const platform=useBrowserPlatform();
 const {siteConfig,i18n}=useDocusaurusContext();
 const {currentLocale,defaultLocale,localeConfigs}=i18n;
 const siteRoot=new URL(siteConfig.baseUrl,siteConfig.url).href;
 const defaultRoot=new URL(localeConfigs[defaultLocale].baseUrl,localeConfigs[defaultLocale].url).href;
 // Docusaurus already includes the current locale in siteConfig.baseUrl.
 const pageURL=siteRoot;
 const structuredData={
  '@context':'https://schema.org', '@type':'SoftwareApplication', '@id':`${defaultRoot}#software`, name:'eSemnBun',
  url:pageURL, description:t('seoDescription'), applicationCategory:'UtilitiesApplication',
  operatingSystem:'macOS, Windows, Linux, iOS, iPadOS, Android', inLanguage:currentLocale,
  isAccessibleForFree:true, offers:{'@type':'Offer',price:'0',priceCurrency:'EUR'},
  author:{'@type':'Person','@id':`${defaultRoot}#author`,name:'Nicolae Ghimbovschi'},
  softwareVersion:appVersion(release.version), downloadUrl:new URL('downloads/',siteRoot).href,
  license:'https://opensource.org/license/mit',
  image:new URL('img/icon.png',defaultRoot).href,
  mainEntityOfPage:pageURL
 };
 const websiteData={'@context':'https://schema.org','@type':'WebSite','@id':`${defaultRoot}#website`,name:'eSemnBun',url:defaultRoot,inLanguage:['en','ro','ru'],publisher:structuredData.author};
 // Where a desktop store has the app, its badge comes first and the installers sit behind one options button.
 const storeFirst=['macos','windows'].includes(platform);
 const actionClass=storeFirst ? 'hero-actions stacked-download-actions' : 'hero-actions';
 return <Layout title={t('title')} description={t('seoDescription')}>
 <Head><script type="application/ld+json">{JSON.stringify(structuredData).replace(/</g,'\\u003c')}</script><script type="application/ld+json">{JSON.stringify(websiteData).replace(/</g,'\\u003c')}</script></Head>
 <main className="landing" ref={landing}>
  <section className="hero-intro"><h1>{t('hero1')}<br/><span>{t('hero2')}<br className="mobile-break"/>{' '}{t('hero3')}</span></h1><p>{t('intro1')}<br/>{t('intro2')}<br/>{t('intro3')}</p><DownloadTotal stats={downloadStats}/><div className={actionClass}><MobileStores platform={platform}/>{storeFirst ? <Downloads optionsOnly/> : <Downloads platform={platform}/>}<a className="source-link" href="https://github.com/xfreebird/smartcard">{t('source')}</a></div><small>macOS · Windows · Linux · iPhone & iPad · Android</small><a href="#story" className="scroll-cue">{t('how')}</a></section>
  <div id="story"><SigningStory/></div>
  <div className="scenes">
   <header className="scenes-intro"><div className="section-label">{t('why')}</div><h2>{t('whyTitle')}</h2><p>{t('whyBody')}</p></header>
   <NfcScene/><PhoneReaderScene/><AgentScene/>
  </div>
  <section className="features feature-cards"><h2>{t('featuresTitle')}</h2><FeatureCards/>
   <nav className="device-links" aria-label={t('featureGuide')}>
    {['ios','ipad','android','android-tablet'].map(id => <Link key={id} to={'/docs/platforms/' + id + '/'}>{t('device_' + id)}</Link>)}
   </nav>
  </section>
  <section className="features feature-cards platform-discovery"><h2>{t('platformSearchTitle')}</h2><p className="feature-intro">{t('platformSearchBody')}</p><div className="feature-grid">{['windows','macos','linux'].map(id=><PlatformCard key={id} id={id}/>)}</div></section>
  <section className="trust-section"><TrustVisual/><span className="section-label">{t('trustLabel')}</span><h2>{t('trustTitle')}</h2><p>{t('trustBody')}</p><Link to="/privacy">{t('privacyLink')}</Link></section>
  <section className="features feature-cards signing-questions"><h2>{t('searchTitle')}</h2><p className="feature-intro">{t('searchBody')}</p><div className="feature-grid"><article><h3>{t('moldsignQuestion')}</h3><p>{t('moldsignAnswer')}</p></article><article><h3>{t('phoneQuestion')}</h3><p>{t('phoneAnswer')}</p></article><article><h3>{t('simQuestion')}</h3><p>{t('simAnswer')}</p></article></div><p className="question-links"><Link to="/docs/moldsign/">{t('searchGuide')}</Link><Link to="/docs/signing">{t('verifyGuide')}</Link></p></section>
  <section id="downloads" className="final-cta"><h2>{t('cta')}</h2><p>{t('requirements')}<br/>{t('adapters')}</p><div className={actionClass}><MobileStores platform={platform}/>{storeFirst ? <Downloads optionsOnly/> : <Downloads platform={platform}/>}</div><Link className="guide-link" to="/docs/start">{t('guide')}</Link></section>
 </main></Layout>}

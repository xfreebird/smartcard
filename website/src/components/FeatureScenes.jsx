import React from 'react';
import Link from '@docusaurus/Link';
import useBaseUrl from '@docusaurus/useBaseUrl';
import useDocusaurusContext from '@docusaurus/useDocusaurusContext';
import useText from '../i18n/useText';
import screenshots from '../data/screenshotRevision.json';
import useScenePlayback from './useScenePlayback';

const icons = {
 check: <path d="m5 12.5 4.5 4.5L19 7.5"/>,
 document: <path d="M7 3h7l4 4v14H7zM14 3v4h4M9.5 12h5M9.5 15.5h5"/>,
 bluetooth: <path d="m7 7.5 10 9-5 4.5V3l5 4.5-10 9"/>,
 lock: <><rect x="5" y="10.5" width="14" height="10" rx="2.5"/><path d="M8 10.5V8a4 4 0 0 1 8 0v2.5"/></>,
};

export function SceneIcon({name}) {
 return <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">{icons[name]}</svg>;
}

/** Address of a localized app capture from the user guides, e.g. capture('iphone', 'pin'). */
function useCapture() {
 const {i18n: {currentLocale}} = useDocusaurusContext();
 const guides = useBaseUrl('/img/guide/');
 return (device, name) => `${guides}${device}/${currentLocale}/${name}.png?v=${screenshots.revision}`;
}

function Picture({src, className}) {
 return <img className={className} src={src} alt="" loading="lazy" decoding="async"/>;
}

function Signed() {
 const t = useText();
 return <span className="scene-badge scene-motion"><SceneIcon name="check"/>{t('sceneSigned')}</span>;
}

// The picture is decoration: the heading, text and links beside it say everything it shows.
function Scene({id, flip = false, label, title, accent, body, children, links}) {
 const [picture, state] = useScenePlayback();
 return <section className={`scene scene-${id}${flip ? ' scene-flip' : ''}`} aria-labelledby={`scene-${id}`}>
  <div className="scene-inner">
   <div className="scene-copy">
    <span className="scene-label">{label}</span>
    <h3 id={`scene-${id}`}>{title} <span>{accent}</span></h3>
    <p>{body}</p>
    <div className="scene-links">{links}</div>
   </div>
   <div className="scene-visual" ref={picture} data-state={state} aria-hidden="true">{children}</div>
  </div>
 </section>;
}

// The picture in the iPhone's card reading sheet: a phone with waves, then a tick when the card has answered.
function SheetIcon({done = false}) {
 return <svg viewBox="0 0 64 64" aria-hidden="true">{done
  ? <><circle cx="32" cy="32" r="23"/><path d="m21.5 33 7.5 7.5 14-16"/></>
  : <><rect x="21" y="22" width="22" height="38" rx="5"/><path d="M28.5 28.5h7M24 14.5a11.5 11.5 0 0 1 16 0M18.5 8.5a19.5 19.5 0 0 1 27 0"/></>}</svg>;
}

/** The card is held to the phone while the iPhone's reading sheet is open, and the document is signed. */
export function NfcScene() {
 const t = useText();
 const capture = useCapture();
 const card = useBaseUrl('/img/card.png');
 return <Scene id="nfc" label={t('sceneNfcLabel')} title={t('sceneNfcTitle')} accent={t('sceneNfcAccent')} body={t('sceneNfcBody')}
  links={<><Link to="/docs/platforms/ios/">{t('sceneNfcIphone')}</Link><Link to="/docs/platforms/android/">{t('sceneNfcAndroid')}</Link></>}>
  <span className="scene-disc"/>
  {[0, 1, 2].map(wave => <span key={wave} className="scene-wave scene-motion" style={{'--i': wave}}/>)}
  <Picture className="scene-card scene-motion" src={card}/>
  <div className="scene-phone">
   <div className="scene-screen">
    <Picture src={capture('iphone', 'batch-current')}/>
    <span className="nfc-dim scene-motion"/>
    <div className="nfc-sheet scene-motion">
     <b>{t('sceneNfcSheetTitle')}</b>
     <div className="nfc-sheet-state">
      <div className="nfc-sheet-scan scene-motion"><SheetIcon/><p>{t('sceneNfcSheetHold')}</p></div>
      <div className="nfc-sheet-done scene-motion"><SheetIcon done/><p>{t('sceneNfcSheetDone')}</p></div>
     </div>
     <i>{t('sceneNfcSheetCancel')}</i>
    </div>
    <Picture className="scene-after scene-motion" src={capture('iphone', 'success')}/>
   </div>
  </div>
  <Signed/>
 </Scene>;
}

/** The computer sends the document to the paired phone, the card signs there, the signature comes back. */
export function PhoneReaderScene() {
 const t = useText();
 const capture = useCapture();
 const card = useBaseUrl('/img/card.png');
 return <Scene id="reader" flip label={t('scenePhoneLabel')} title={t('scenePhoneTitle')} accent={t('scenePhoneAccent')} body={t('scenePhoneBody')}
  links={<Link to="/docs/signing">{t('how')}</Link>}>
  <span className="scene-disc"/>
  <div className="scene-window">
   <Picture src={capture('macos', 'sign')}/>
   <Picture className="scene-after scene-motion" src={capture('macos', 'success')}/>
  </div>
  <div className="scene-link">
   <span className="scene-link-out scene-motion"><SceneIcon name="document"/></span>
   <span className="scene-link-back scene-motion"><SceneIcon name="check"/></span>
   <span className="scene-link-hub"><SceneIcon name="bluetooth"/></span>
  </div>
  {[0, 1].map(wave => <span key={wave} className="scene-wave scene-motion" style={{'--i': wave}}/>)}
  <Picture className="scene-card scene-motion" src={card}/>
  <div className="scene-phone"><div className="scene-screen"><Picture src={capture('iphone', 'pin')}/></div></div>
  <Signed/>
 </Scene>;
}

/** A local agent asks for a signature; the person approves it in the app's review window. */
export function AgentScene() {
 const t = useText();
 const capture = useCapture();
 return <Scene id="agent" label={t('mcpSearchTitle')} title={t('sceneAgentTitle')} accent={t('sceneAgentAccent')} body={t('mcpSearchBody')}
  links={<><Link to="/docs/integrations/mcp-agents/">{t('mcpSetup')}</Link><Link to="/docs/mcp-moldsign/">{t('mcpSearchLink')}</Link></>}>
  <span className="scene-disc"/>
  <div className="agent-terminal">
   <div className="agent-bar"><i/><i/><i/><span>{t('sceneAgentName')}</span></div>
   <p className="agent-prompt"><b>›</b> <span className="scene-motion">{t('sceneAgentPrompt')}</span></p>
   <p className="agent-tool scene-motion">eSemnBun · prepare_signing</p>
   <div className="agent-status">
    <p className="agent-wait scene-motion">{t('sceneAgentWaiting')}</p>
    <p className="agent-done scene-motion">✓ contract-semnat.pdf</p>
   </div>
  </div>
  <div className="scene-window scene-motion">
   <Picture src={capture('macos', 'mcp-review')}/>
   <span className="agent-click scene-motion"/>
  </div>
  <svg className="agent-cursor scene-motion" viewBox="0 0 24 24" aria-hidden="true"><path d="M4 2.5 19 12l-6.4 1.3 3.2 6.9-2.8 1.3-3.2-6.9L4 19z" fill="#fff" stroke="#0b1220" strokeWidth="1.4" strokeLinejoin="round"/></svg>
  <Signed/>
 </Scene>;
}

// Each card shows the part of the iPhone app it talks about; the last one shows the command.
const cards = [
 ['feature1', 'saved-cards', '#4f6df5'], ['feature2', 'identity', '#8b5cf6'], ['feature3', 'stamp', '#e0891a'],
 ['feature4', 'verify', '#16a34a'], ['feature5', 'browser', '#0e9fbf'], ['feature6', null, '#55657a'],
];
const commands = ['esemnbun readers', 'esemnbun sign contract.pdf', 'esemnbun verify contract-semnat.pdf'];

/** What else the apps do, one card each, with the app screen that does it. */
export function FeatureCards() {
 const t = useText();
 const capture = useCapture();
 return <div className="feature-grid">
  {cards.map(([key, shot, tone]) => <article key={key} className="feature-card" style={{'--tone': tone}}>
   <div className={`feature-shot feature-shot-${shot || 'terminal'}`} aria-hidden="true">
    {shot ? <div className="feature-phone"><Picture src={capture('iphone', shot)}/></div>
     : <div className="feature-terminal">
      <div className="agent-bar"><i/><i/><i/><span>esemnbun</span></div>
      {commands.map(command => <p key={command}><b>$</b> {command}</p>)}
     </div>}
   </div>
   <h3>{t(key)}</h3><p>{t(`${key}Body`)}</p>
  </article>)}
 </div>;
}

/** A desktop platform: its app capture in the page's light or dark theme, its guide and one line. */
export function PlatformCard({id}) {
 const t = useText();
 const light = useBaseUrl(`/img/landing/${id}/ready-light.png`);
 const dark = useBaseUrl(`/img/landing/${id}/ready-dark.png`);
 const guide = `/docs/platforms/${id}/`;
 return <article className="platform-card">
  <Link className="platform-shot" to={guide} tabIndex={-1} aria-hidden="true">
   <Picture className="platform-shot-light" src={light}/><Picture className="platform-shot-dark" src={dark}/>
  </Link>
  <h3><Link to={guide}>{t(`${id}SearchTitle`)}</Link></h3><p>{t(`${id}SearchBody`)}</p>
 </article>;
}

/** The sample card with its chip marked: the signing key never leaves it. */
export function TrustVisual() {
 const card = useBaseUrl('/img/card.png');
 return <div className="trust-visual" aria-hidden="true">
  <div className="trust-tilt">
   <Picture className="trust-card" src={card}/>
   <span className="trust-ring"/><span className="trust-ring"/>
   <span className="trust-lock"><SceneIcon name="lock"/></span>
  </div>
 </div>;
}

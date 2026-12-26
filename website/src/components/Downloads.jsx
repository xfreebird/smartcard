import React, {useState, useId, useRef, useEffect} from 'react';
import Link from '@docusaurus/Link';
import useText from '../i18n/useText';
import PlatformIcon from './PlatformIcon';
import release from '../data/release.json';
import {downloadPlatforms} from './downloadAssets.mjs';

function primaryAction(platform, t) {
 if (platform==='ios') return {href:'/downloads#ios', label:t('downloadOptions')};
 if (platform==='android') return {href:'/downloads#android', label:t('downloadOptions')};
 if (platform==='windows') return {href:'/downloads#windows', label:t('downloadOptions')};
 if (platform==='macos') return {href:'/downloads#macos', label:t('download')};
 if (platform==='linux') return {href:'/downloads#linux', label:t('downloadLinux')};
 return {href:'/downloads', label:t('download')};
}

export default function Downloads({platform = 'other', directOnly = false, optionsOnly = false, releaseData = release}) {
 const t = useText();
 const [open, setOpen] = useState(false);
 const [placement, setPlacement] = useState({above: false, space: 460});
 const control = useRef(null);
 const menuId = useId();
 useEffect(() => {
  if (!open) return;
  const rect = control.current.getBoundingClientRect();
  const below = window.innerHeight - rect.bottom - 24;
  const above = rect.top - 96;
  const useAbove = below < 460 && above > below;
  setPlacement({above: useAbove, space: Math.max(160, useAbove ? above : below)});
  const dismiss = event => {if (!control.current.contains(event.target)) setOpen(false);};
  document.addEventListener('pointerdown', dismiss);
  return () => document.removeEventListener('pointerdown', dismiss);
 }, [open]);
 useEffect(() => {
  const element = control.current;
  const escape = event => {if (event.key === 'Escape') {setOpen(false); element.querySelector('button').focus();}};
  element.addEventListener('keydown', escape);
  return () => element.removeEventListener('keydown', escape);
 }, []);
 const primary = primaryAction(platform, t);
 return <div ref={control} className="download-control" onMouseEnter={() => {if (!directOnly && window.matchMedia('(hover: hover) and (min-width: 761px)').matches) setOpen(true);}} onMouseLeave={() => setOpen(false)} onBlur={e => {if (!e.currentTarget.contains(e.relatedTarget)) setOpen(false);}}>
  {optionsOnly ? <button className="download-options-primary" type="button" aria-expanded={open} aria-controls={menuId} onClick={() => setOpen(true)}><PlatformIcon name="download"/>{t('otherDownloadOptions')}</button> : <div className="download-button-group">
   <Link className={`download-button${directOnly ? ' download-button-single' : ''}`} to={primary.href}><PlatformIcon name={directOnly || platform==='other' ? 'download' : platform} className={directOnly ? 'download-action-icon' : ''}/>{primary.label}</Link>
   {!directOnly && <button className="download-toggle" type="button" aria-label={t('downloadOptions')} aria-expanded={open} aria-controls={menuId} onClick={() => setOpen(true)}><PlatformIcon name="chevron"/></button>}
  </div>}
  {open && <div className={`download-options${placement.above ? ' download-options-above' : ''}`} style={{'--download-menu-space': `${placement.space}px`}} id={menuId}>
   <div className="download-menu-surface">
    <div className="download-menu-heading"><span>{t('choosePlatform')}</span><button type="button" aria-label={t('closeDownloads')} onClick={() => setOpen(false)}><svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" aria-hidden="true"><path d="m6 6 12 12M6 18 18 6"/></svg></button></div>
    {downloadPlatforms(releaseData).map(({id: platform, icon}) => <Link key={platform} to={`/downloads#${platform}`} onClick={() => setOpen(false)}><PlatformIcon name={icon}/><span><b>{t(`platform_${platform}`)}</b><small>{t(`downloadHint_${platform}`)}</small></span><PlatformIcon name="external" className="download-menu-trailing"/></Link>)}
    <Link className="download-menu-all" to="/downloads" onClick={() => setOpen(false)}>{t('allDownloads')}</Link>
   </div>
  </div>}
 </div>;
}

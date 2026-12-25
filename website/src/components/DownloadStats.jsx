import React from 'react';
import Link from '@docusaurus/Link';
import useDocusaurusContext from '@docusaurus/useDocusaurusContext';
import useText from '../i18n/useText';
import PlatformIcon from './PlatformIcon';

const totalOf = stats => Object.values(stats.platforms).reduce((sum, count) => sum + count, 0);

/** The landing page's rounded-down total, leading to the counts per platform. */
export function DownloadTotal({stats}) {
 const t = useText();
 const {i18n: {currentLocale}} = useDocusaurusContext();
 const total = totalOf(stats);
 const rounded = Math.floor(total / 100) * 100;
 if (!stats.asOf || !rounded) return null;
 const number = new Intl.NumberFormat(currentLocale, {useGrouping: 'always'}).format(rounded);
 return <Link className="hero-downloads" to="/downloads"><b>{number}+</b><span>{t('downloadTotalClaim')}</span></Link>;
}

/** Downloads per platform across GitHub and the stores. A platform without a count is left out. */
export default function DownloadStats({stats, platforms}) {
 const t = useText();
 const {i18n: {currentLocale}} = useDocusaurusContext();
 const counted = platforms.filter(platform => stats.platforms[platform.id] > 0);
 if (!stats.asOf || !counted.length) return null;
 const number = value => new Intl.NumberFormat(currentLocale).format(value);
 const total = totalOf(stats);
 const date = new Intl.DateTimeFormat(currentLocale, {dateStyle: 'long', timeZone: 'UTC'}).format(new Date(stats.asOf));
 return <div className="download-stats" role="group" aria-label={t('downloadStatsTitle')}>
  <p className="download-stats-total"><b>{number(total)}</b><span>{t('downloadStatsTitle')}</span></p>
  <ul style={{'--download-stats-count': counted.length}}>
   {counted.map(platform => <li key={platform.id}>
    <PlatformIcon name={platform.icon}/><b>{number(stats.platforms[platform.id])}</b>
    <span>{platform.name[currentLocale] || platform.name.en}</span>
   </li>)}
  </ul>
  <small>{t('downloadStatsNote').replace('{date}', date)}</small>
 </div>;
}

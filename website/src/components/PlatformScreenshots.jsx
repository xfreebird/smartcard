import React from 'react';
import useBaseUrl from '@docusaurus/useBaseUrl';
import {useColorMode} from '@docusaurus/theme-common';
import screenshots from '../data/screenshotRevision.json';

/** Show the native capture matching the documentation's current appearance. */
export default function PlatformScreenshots({platform, scenario = 'ready', alt, caption}) {
  const {colorMode} = useColorMode();
  const device = platform === 'ios' ? 'iphone' : platform;
  const state = scenario === 'sign' ? 'ready' : scenario;
  const root = useBaseUrl(`/img/landing/${device}/`);
  return <div className="platform-screenshots">
    <figure><img src={`${root}${state}-${colorMode === 'dark' ? 'dark' : 'light'}.png?v=${screenshots.revision}`} alt={alt} loading="lazy" />{caption && <figcaption>{caption}</figcaption>}</figure>
  </div>;
}

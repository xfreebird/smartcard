import React, {useEffect, useState} from 'react';
import useBaseUrl from '@docusaurus/useBaseUrl';
import useDocusaurusContext from '@docusaurus/useDocusaurusContext';
import screenshots from '../data/screenshotRevision.json';

const words = {en: ['Play', 'Pause'], ro: ['Pornește', 'Oprește'], ru: ['Показать', 'Остановить']};

/** A short GIF of the whole task. It stands still for people who asked their system for less motion. */
export default function GuideAnimation({src, alt}) {
  const {i18n} = useDocusaurusContext();
  const [playing, setPlaying] = useState(false);
  const moving = `${useBaseUrl(src)}?v=${screenshots.revision}`;
  const still = moving.replace('.gif?', '-still.png?');
  useEffect(() => setPlaying(!window.matchMedia('(prefers-reduced-motion: reduce)').matches), []);
  const label = (words[i18n.currentLocale] || words.en)[playing ? 1 : 0];
  return <figure className="guide-animation">
    <img src={playing ? moving : still} alt={alt} loading="lazy" />
    <button type="button" onClick={() => setPlaying(value => !value)}>{playing ? '❚❚' : '▶'} {label}</button>
  </figure>;
}

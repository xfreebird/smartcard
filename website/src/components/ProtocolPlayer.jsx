import React, {useEffect, useId, useState} from 'react';
import useDocusaurusContext from '@docusaurus/useDocusaurusContext';
import protocols from '../data/protocols.json';
import styles from './ProtocolPlayer.module.css';

const words = {
 en: {play: 'Play', pause: 'Pause', back: 'Back', next: 'Next', step: 'Step', of: 'of', all: 'All steps as text', check: 'Check', bytes: 'What is sent'},
 ro: {play: 'Pornește', pause: 'Oprește', back: 'Înapoi', next: 'Înainte', step: 'Pasul', of: 'din', all: 'Toți pașii ca text', check: 'Verificare', bytes: 'Ce se trimite'},
 ru: {play: 'Показать', pause: 'Остановить', back: 'Назад', next: 'Далее', step: 'Шаг', of: 'из', all: 'Все шаги текстом', check: 'Проверка', bytes: 'Что передаётся'},
};
const percent = value => `${Number(value.toFixed(2))}%`;

/** The steps of a protocol with the phase each belongs to and every text in one language. */
export function readProtocol(name, locale) {
 const {title, lanes, steps} = protocols[name];
 const say = value => typeof value === 'object' && value !== null ? value[locale] ?? value.en : value;
 const list = [];
 let phase = '';
 for (const step of steps) {
  if (step.phase) phase = say(step.phase);
  else list.push({...step, phase, label: say(step.label), text: say(step.text)});
 }
 return {title: say(title), lanes: lanes.map(lane => lane.map(say)), steps: list};
}

// Longer explanations stay on screen longer.
const readingTime = step => Math.max(3200, 1800 + 48 * (step.label.length + step.text.length));

/** Steps through a protocol: one message at a time, moving between the parties, with its bytes and its reason. */
export default function ProtocolPlayer({name}) {
 const {i18n: {currentLocale}} = useDocusaurusContext();
 const t = words[currentLocale] || words.en;
 const id = useId();
 const {title, lanes, steps} = readProtocol(name, currentLocale);
 const [index, setIndex] = useState(0);
 const [playing, setPlaying] = useState(false);
 const step = steps[index];
 const last = index === steps.length - 1;
 useEffect(() => {
  if (!playing) return undefined;
  const timer = setTimeout(() => {
   if (last) setPlaying(false);
   else setIndex(index + 1);
  }, readingTime(step));
  return () => clearTimeout(timer);
 }, [playing, index]);
 const go = to => {
  setPlaying(false);
  setIndex(to);
 };
 const toggle = () => {
  if (!playing && last) setIndex(0);
  setPlaying(!playing);
 };
 const centre = lane => (lane + .5) / lanes.length * 100;
 const [from, to] = [centre(step.from), centre(step.to)];
 const own = step.from === step.to;
 return <section className={styles.player} aria-labelledby={`${id}title`}>
  <h3 id={`${id}title`}>{title}</h3>
  <div className={styles.stage} aria-hidden="true">
   <div className={styles.lanes}>{lanes.map(([lane, detail], position) => <div key={lane}
    className={[styles.lane, position === step.from || position === step.to ? styles.active : ''].join(' ').trim()}>
    <b>{lane}</b><small>{detail}</small></div>)}</div>
   <div className={styles.track}>
    {lanes.map(([lane], position) => <i key={lane} className={styles.line} style={{left: percent(centre(position))}}/>)}
    {own ? <span key={index} className={[styles.own, step.kind === 'stop' ? styles.stop : ''].join(' ').trim()} style={{left: percent(from)}}>{step.kind === 'stop' ? '✓?' : '⚙'}</span>
     : <span key={index} className={[styles.wire, to < from ? styles.left : styles.right, step.kind === 'reply' ? styles.reply : '', step.kind === 'stop' ? styles.stop : ''].join(' ').trim()}
      style={{left: percent(Math.min(from, to)), width: percent(Math.abs(to - from))}}><i className={styles.packet}/></span>}
   </div>
  </div>
  <div className={styles.text} aria-live={playing ? 'off' : 'polite'}>
   <p className={styles.count}>{t.step} {index + 1} {t.of} {steps.length} · {step.phase}</p>
   <p className={styles.label}>{step.kind === 'stop' && own ? `${t.check}: ` : ''}{step.label}{!own && <span className={styles.route}> {lanes[step.from][0]} → {lanes[step.to][0]}</span>}</p>
   {step.code && <code className={styles.code} aria-label={t.bytes}>{step.code}</code>}
   <p className={styles.why}>{step.text}</p>
  </div>
  <div className={styles.controls}>
   <button type="button" onClick={() => go(index - 1)} disabled={index === 0}>← {t.back}</button>
   <button type="button" className={styles.main} onClick={toggle}>{playing ? `❚❚ ${t.pause}` : `▶ ${t.play}`}</button>
   <button type="button" onClick={() => go(index + 1)} disabled={last}>{t.next} →</button>
   <div className={styles.progress} aria-hidden="true"><i style={{width: percent((index + 1) / steps.length * 100)}}/></div>
  </div>
  <details className={styles.all}>
   <summary>{t.all}</summary>
   <ol>{steps.map((item, position) => <li key={position}>
    <b>{lanes[item.from][0]}{item.from !== item.to && ` → ${lanes[item.to][0]}`}: {item.label}.</b>{' '}{item.code && <><code>{item.code}</code>{' '}</>}{item.text}
   </li>)}</ol>
  </details>
 </section>;
}

import React from 'react';
import Link from '@docusaurus/Link';
import useBaseUrl from '@docusaurus/useBaseUrl';
import DeviceVisual from './DeviceVisual';
import en from '../data/device-copy-en.json';
import ro from '../data/device-copy-ro.json';
import ru from '../data/device-copy-ru.json';
import support from '../data/device-matrix.json';
import references from '../data/device-product-sources.json';
import styles from './DevicesGuide.module.css';

const copies = {en, ro, ru};
const {sources, assets, products} = references;
// Official references offered inside each collapsed section.
const detailLinks = {
 evidence: [],
 reader: ['asp-reader-program', 'asp-reader-faq', 'pocket', 'bit4id-support', 'evo', 'acr39u', 'acr39u-drivers'],
 tokens: ['stisc-offices', 'epass', 'fusion', 'safenet', 'cryptomate', 'stisc'],
 certificates: [],
 software: ['stisc', 'bit4id-support', 'safenet-driver', 'sac', 'acs-client', 'apple-ccid', 'windows-usb'],
 legacy: ['windows-runtime', 'windows-loader', 'windows-update', 'windows-ble', 'safenet-driver'],
 adapters: [],
};

const cx = (...names) => names.filter(Boolean).join(' ');
const percent = value => `${Number(value.toFixed(3))}%`;
const sourceLabel = (id, copy) => copy.sourceLabels[id] || sources[id].label;
// The first reader and the first token carry the page anchors other pages link to.
const anchor = product => products.find(item => item.kind === product.kind) === product ? `${product.kind}s` : undefined;

// Every external link on the page resolves through the researched source list.
function SourceLink({id, copy, children, ...rest}) {
 return <a href={sources[id].url} {...rest}>{children || sourceLabel(id, copy)}</a>;
}

function Badge({status, copy}) {
 return <span className={cx(styles.badge, styles[status])}>{copy.status[status]}</span>;
}

// Official product photos, shown unmodified. A figure frames one token of a composite photograph:
// the whole image is scaled and shifted behind a viewport, and a clip path hides its neighbours.
function Photo({asset, figure, alt}) {
 const image = assets[asset];
 const attributes = {src: useBaseUrl(image.file), alt, width: image.width, height: image.height, decoding: 'async'};
 const crop = figure && image.figures[figure];
 if (!crop) return <img {...attributes}/>;
 const position = {
  width: percent(image.width / crop.width * 100),
  left: percent(-crop.x / crop.width * 100),
  top: percent(-crop.y / crop.height * 100),
  clipPath: `polygon(${crop.clip.map(([x, y]) => `${x}% ${y}%`).join(',')})`,
 };
 return <span className={styles.crop} style={{aspectRatio: `${crop.width} / ${crop.height}`}}><img {...attributes} style={position}/></span>;
}

function Product({product, copy}) {
 const text = copy.products[product.id];
 return <article className={cx(styles.card, product.flags.includes('featured') && styles.featured)} id={anchor(product)}>
  <div className={styles.photo}><Photo asset={product.asset} figure={product.figure} alt={text.alt}/></div>
  <p className={styles.kicker}>{copy.kinds[product.kind]} · {product.connector}</p>
  <h2>{product.name}</h2>
  <p className={styles.badges}>
   <Badge status={product.status} copy={copy}/>
   {product.flags.map(flag => <span key={flag} className={cx(styles.badge, styles.flag)}>{copy.flags[flag]}</span>)}
  </p>
  <p className={styles.blurb}>{text.note}</p>
  <ul className={styles.links}>{product.links.map(({role, source}) => <li key={role}>
   <span className={styles.role}>{copy.roles[role]}</span>{' '}
   <SourceLink id={source} copy={copy}/>
  </li>)}</ul>
 </article>;
}

// A table on wide screens; each row becomes a labelled card on phones.
// Explicit roles keep the table semantics when the layout switches away from table display.
function Matrix({id, title, headings, rows, legend, wide}) {
 return <div className={cx(styles.tableBlock, wide && styles.wide)}>
  <h3 id={id}>{title}</h3>
  <table role="table" aria-labelledby={id} className={styles.matrix}>
   <thead role="rowgroup"><tr role="row">{headings.map(heading => <th key={heading} role="columnheader" scope="col">{heading}</th>)}</tr></thead>
   <tbody role="rowgroup">{rows.map(row => <tr role="row" key={row.key}>
    <th role="rowheader" scope="row">{row.head}</th>
    {row.cells.map((cell, index) => <td role="cell" key={headings[index + 1]}>
     <span aria-hidden="true" className={styles.cellLabel}>{headings[index + 1]}</span>
     <span className={styles.cellBody}>{cell}</span>
    </td>)}
   </tr>)}</tbody>
  </table>
  {legend && <p className={styles.footnote}>{legend}</p>}
 </div>;
}

// "none~" means: nothing extra is needed, but nobody has tried it on a real device yet.
const tones = {none: 'good', iphone: 'good', phone: 'good', yes: 'good', no: 'absent', impossible: 'absent'};
function Support({value, copy}) {
 const state = value.replace('~', '');
 const tone = tones[state] || 'extra';
 return <span className={cx(styles.support, styles[tone])}>
  <span aria-hidden="true" className={styles.mark}>{{good: '✓', extra: '+', absent: '–'}[tone]}</span>
  <span>{copy.states[state]}{value.endsWith('~') && <>{' '}<span className={styles.untried} role="img" aria-label={copy.states.untried} title={copy.states.untried}>●</span></>}</span>
 </span>;
}

function Points({items}) {
 return <ul className={styles.points}>{items.map(item => <li key={item}>{item}</li>)}</ul>;
}

// Factual depth stays one tap away in a native disclosure instead of visible prose.
function Details({id, name, copy}) {
 const detail = copy.details[name];
 const links = detailLinks[name];
 return <details className={styles.disclosure} id={id}>
  <summary>{detail.title}</summary>
  <div className={styles.disclosureBody}>
   {detail.points && <Points items={detail.points}/>}
   {detail.groups && <div className={styles.groups}>{detail.groups.map(group => <section key={group.name}>
    <h4>{group.name}</h4>
    <Points items={group.points}/>
   </section>)}</div>}
   {detail.limits && <Points items={detail.limits}/>}
   {links.length > 0 && <p className={styles.sourceLinks}>{links.map(link => <SourceLink key={link} id={link} copy={copy}/>)}</p>}
  </div>
 </details>;
}

function Adapter({id, image, product, text, copy, children}) {
 const name = sourceLabel(product, copy);
 return <article className={styles.card} id={id} aria-labelledby={`${id}-title`}>
  <div className={styles.photo}><DeviceVisual image={image} alt={name} className={styles.square}/></div>
  <h3 id={`${id}-title`}>{text.title}</h3>
  <ol className={styles.flow}>{text.flow.map((step, index) => <li key={step}>
   {index > 0 && <span className={styles.flowArrow} aria-hidden="true">→</span>}
   <span className={cx(styles.flowStep, index === 1 && styles.flowAdapter)}>{step}</span>
  </li>)}</ol>
  <p className={styles.blurb}>{text.body}</p>
  <ul className={styles.links}>
   <li><SourceLink id={product} copy={copy}/></li>
   {children}
  </ul>
 </article>;
}

export default function DevicesGuide({locale = 'en'}) {
 const language = copies[locale] ? locale : 'en';
 const t = copies[language];
 const local = path => language === 'en' ? path : `/${language}${path}`;
 const legacy = t.systemsTable.legacy;
 const supportRows = column => support.rows.map(row => ({
  key: row.id,
  head: <span className={styles.rowName}>{t.matrix.rows[row.id]}</span>,
  cells: row[column].map((value, index) => <Support key={index} value={value} copy={t}/>),
 }));
 const systemRows = [
  ...t.systemsTable.rows.map(row => ({key: row.name, head: <span className={styles.rowName}>{row.name}</span>, cells: [row.needs, row.driver]})),
  {
   key: legacy.name,
   head: <><span className={styles.rowName}>{legacy.name}</span>{' '}<span className={cx(styles.badge, styles.preview)}>{legacy.badge}</span></>,
   cells: [<>{legacy.needs}{' '}<a href="#legacy-windows">{legacy.link}</a></>, legacy.driver],
  },
 ];
 return <div className={cx('devices-guide', styles.guide)}>
  <header className={styles.intro}>
   <p className="devices-eyebrow">{t.eyebrow}</p>
   <h1>{t.title}</h1>
   <p>{t.intro}</p>
  </header>

  <div className={styles.grid}>{products.map(product => <Product key={product.id} product={product} copy={t}/>)}</div>
  <p className={styles.notice} role="note">
   <Badge status="supported" copy={t}/>{' '}
   <span className={styles.noticeText}>{t.tokenNote}</span>{' '}
   <a href="#token-profiles">{t.tokenLink}</a>
  </p>

  <p className={styles.footnote}>{t.clientNote}</p>

  <section className={styles.section} aria-labelledby="drivers">
   <h2 id="drivers">{t.compatibility.title}</h2>
   <p className={styles.lede}>{t.compatibility.intro}</p>
   <div className={styles.tables}>
    <Matrix wide id="device-needs" title={t.matrix.title} headings={t.matrix.headings} rows={supportRows('needs')}
     legend={<>{t.matrix.legend}{' '}<span className={styles.untried} aria-hidden="true">●</span>{' '}{t.states.untried}</>}/>
    <Matrix wide id="device-functions" title={t.functions.title} headings={t.functions.headings} rows={supportRows('does')} legend={t.functions.legend}/>
    <Matrix id="system-needs" title={t.systemsTable.title} headings={t.systemsTable.headings} rows={systemRows}/>
   </div>
   <div className={styles.disclosures}>
    <Details id="evidence" name="evidence" copy={t}/>
    <Details id="reader-details" name="reader" copy={t}/>
    <Details id="token-profiles" name="tokens" copy={t}/>
    <Details id="certificates" name="certificates" copy={t}/>
    <Details id="software" name="software" copy={t}/>
    <Details id="legacy-windows" name="legacy" copy={t}/>
   </div>
  </section>

  <section className={styles.section} aria-labelledby="adapters">
   <h2 id="adapters">{t.adapters.title}</h2>
   <p className={styles.lede}>{t.adapters.intro}</p>
   <div className={cx(styles.grid, styles.adapterGrid)}>
    <Adapter id="usb-c" image="/img/devices/usb-c-apple.jpg" product="apple-usbc" text={t.adapters.usb} copy={t}/>
    <Adapter id="lightning" image="/img/devices/lightning-camera.jpg" product="apple-lightning" text={t.adapters.lightning} copy={t}>
     <li><SourceLink id="apple-power" copy={t}>{t.adapters.power}</SourceLink></li>
    </Adapter>
    <article className={cx(styles.card, styles.wrong)} aria-labelledby="adapter-direction">
     <div className={styles.photo}><DeviceVisual image="/img/devices/lightning-usbc.jpg" alt={sourceLabel('apple-direction', t)} className={styles.square}/></div>
     <div className={styles.wrongBody}>
      <p className={styles.badges}><span className={cx(styles.badge, styles.flag)}>{t.adapters.wrong.flag}</span></p>
      <h3 id="adapter-direction">{sourceLabel('apple-direction', t)}</h3>
      <p className={styles.blurb}>{t.adapters.wrong.body}</p>
      <ul className={styles.links}>
       <li><SourceLink id="apple-direction" copy={t}>{t.adapters.wrong.link}</SourceLink></li>
      </ul>
     </div>
    </article>
   </div>
   <p className={styles.footnote}>{t.adapters.untested}</p>
   <div className={styles.disclosures}>
    <Details id="adapter-details" name="adapters" copy={t}/>
   </div>
  </section>

  <nav className={styles.next} aria-label={t.next.label}>
   <Link to={local('/downloads/')}>{t.next.download}</Link>
   <Link to={local('/docs/start/')}>{t.next.start}</Link>
  </nav>

  <footer className={cx('devices-notes', styles.notes)}>
   <p>{t.notes}</p>
  </footer>
 </div>;
}

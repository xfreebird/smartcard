import React from 'react';
import Link from '@docusaurus/Link';
import DeviceVisual from './DeviceVisual';
import en from '../data/device-copy-en.json';
import ro from '../data/device-copy-ro.json';
import ru from '../data/device-copy-ru.json';
import references from '../data/device-product-sources.json';
import styles from './DevicesGuide.module.css';

const copies = {en, ro, ru};
const sections = ['readers', 'tokens', 'adapters', 'drivers'];
const statuses = ['tested', 'candidate', 'experimental', 'installed'];
const tokenPaths = ['native', 'client'];
const downloadKinds = ['driver', 'issuer', 'middleware'];
const downloadSources = ['bit4id-support', 'acr39u-drivers', 'stisc', 'sac', 'acs-client'];
const legacySources = ['windows-runtime', 'windows-loader', 'windows-update', 'windows-ble'];
const platformSources = ['apple-ccid', 'windows-usb'];

const cx = (...names) => names.filter(Boolean).join(' ');
const sourceLabel = (id, copy) => copy.sourceLabels[id] || references.sources[id].label;

// Every external link on the page resolves through the researched source list.
function SourceLink({id, copy, children, ...rest}) {
 return <a href={references.sources[id].url} {...rest}>{children || sourceLabel(id, copy)}</a>;
}

function Badge({status, copy}) {
 return <span className={cx(styles.badge, styles[status])}>{copy[status]}</span>;
}

function Points({items, className}) {
 return <ul className={cx(styles.points, className)}>{items.map(item => <li key={item}>{item}</li>)}</ul>;
}

// Links labelled by what they are: manufacturer page, reader driver, issuer, signing client or shop.
function KindLinks({ids, copy}) {
 return <ul className={styles.kindLinks}>{ids.map(id => <li key={id}>
  <span className={styles.kind}>{copy.kinds[references.sources[id].kind]}</span>{' '}
  <SourceLink id={id} copy={copy}/>
 </li>)}</ul>;
}

// A comparison table on wide screens; each row becomes a labelled card on narrow ones.
// Explicit roles keep the table semantics when the layout switches away from table display.
function Matrix({headings, rows, fields, copy, labelledBy}) {
 const links = headings.length - 1;
 return <table role="table" aria-labelledby={labelledBy} className={cx(styles.matrix, fields.length > 2 && styles.wide)}>
  <thead role="rowgroup"><tr role="row">{headings.map(heading => <th key={heading} role="columnheader" scope="col">{heading}</th>)}</tr></thead>
  <tbody role="rowgroup">{rows.map(row => <tr role="row" key={row.name} className={row.status === 'tested' ? styles.reference : undefined}>
   <th role="rowheader" scope="row">
    <span className={styles.deviceName}>{row.name}</span>{' '}
    <span className={styles.badges}>
     <Badge status={row.status} copy={copy}/>
     {row.flag && <span className={cx(styles.badge, styles.flag)}>{row.flag}</span>}
    </span>
   </th>
   {fields.map((field, index) => <td role="cell" key={field}>
    <span aria-hidden="true" className={styles.cellLabel}>{headings[index + 1]}</span>
    <div className={styles.cellBody}>{row[field].map((line, position) => <p key={line} className={position ? undefined : styles.lead}>{line}</p>)}</div>
   </td>)}
   <td role="cell">
    <span aria-hidden="true" className={styles.cellLabel}>{headings[links]}</span>
    <div className={styles.cellBody}><KindLinks ids={row.links} copy={copy}/></div>
   </td>
  </tr>)}</tbody>
 </table>;
}

// Connection order as an ordered list; the adapter step, when there is one, is highlighted.
function Flow({steps, adapter}) {
 return <ol className={styles.flow}>{steps.map((step, index) => <li key={step}>
  {index > 0 && <span className={styles.flowArrow} aria-hidden="true">→</span>}
  <span className={cx(styles.flowStep, index === adapter && styles.flowAdapter)}>{step}</span>
 </li>)}</ol>;
}

function Adapter({id, title, flow, points, image, product, copy, children}) {
 const name = references.sources[product].label;
 return <section className={cx('devices-choice', styles.adapter)} id={id} aria-labelledby={`${id}-title`}>
  <h3 id={`${id}-title`}>{title}</h3>
  <Flow steps={flow} adapter={1}/>
  <Points items={points}/>
  <article className={cx('devices-product', styles.adapterProduct)}>
   <div className="devices-product-photo"><DeviceVisual image={image} alt={name}/></div>
   <h4>{name}</h4>
   <div className="devices-product-links">
    <SourceLink id={product} copy={copy} aria-label={`${copy.viewProduct}: ${name}`}>{copy.viewProduct}</SourceLink>
    {children}
   </div>
  </article>
 </section>;
}

export default function DevicesGuide({locale = 'en'}) {
 const language = copies[locale] ? locale : 'en';
 const t = copies[language];
 const local = path => language === 'en' ? path : `/${language}${path}`;
 const direction = references.sources['apple-direction'].label;
 return <div className={cx('devices-guide', styles.guide)}>
  <header className={cx('devices-hero', styles.hero)}>
   <div className="devices-hero-copy">
    <p className="devices-eyebrow">{t.eyebrow}</p>
    <h1>{t.title}</h1>
    <p>{t.intro}</p>
    <nav className={styles.jump} aria-label={t.navigation}>
     <ol>{sections.map((id, index) => <li key={id}>
      <a href={`#${id}`}>
       <span className={styles.jumpTitle}><span className={styles.jumpNumber} aria-hidden="true">{String(index + 1).padStart(2, '0')}</span>{t[id]}</span>{' '}
       <span className={styles.jumpHint}>{t.chooser[id]}</span>
      </a>
     </li>)}</ol>
    </nav>
   </div>
   <div className="devices-hero-art" aria-hidden="true">
    <DeviceVisual image="/img/devices/usb-c-apple.jpg" alt=""/>
    <span className="devices-hero-label">USB-C → USB-A</span>
   </div>
  </header>

  <section className={styles.legend} aria-labelledby="devices-basics">
   <div>
    <h2 id="devices-basics">{t.basicsTitle}</h2>
    <p>{t.basics}</p>
   </div>
   <dl>{statuses.map(status => <div key={status}>
    <dt><Badge status={status} copy={t}/></dt>
    <dd>{t.legend[status]}</dd>
   </div>)}</dl>
  </section>

  <section className={styles.section} aria-labelledby="readers">
   <p className="devices-eyebrow">01</p>
   <h2 id="readers">{t.readers}</h2>
   <p className={styles.sectionIntro}>{t.readerIntro}</p>
   <div className={styles.summaries}>{t.readerSummaries.map(summary => <article key={summary.status} className={cx(styles.summary, summary.status === 'tested' && styles.summaryTested)}>
    <Badge status={summary.status} copy={t}/>
    <h3>{summary.title}</h3>
    <ul>{summary.items.map(item => <li key={item}>{item}</li>)}</ul>
    <p>{summary.body}</p>
   </article>)}</div>
   <Matrix headings={t.readerHeadings} rows={t.readerRows} fields={['detail', 'software']} copy={t} labelledBy="readers"/>
   <p className={styles.footnote}>{t.readerBuyNote} <a href="#buy">{t.buyLink}</a></p>
  </section>

  <section className={styles.section} aria-labelledby="tokens">
   <p className="devices-eyebrow">02</p>
   <h2 id="tokens">{t.tokens}</h2>
   <p className={styles.sectionIntro}>{t.tokenIntro}</p>
   <aside className={styles.status}>
    <h3>{t.tokenStatusTitle}</h3>
    <p>{t.tokenStatus}</p>
   </aside>
   {tokenPaths.map(path => <section key={path} className={styles.path} aria-labelledby={`tokens-${path}`}>
    <h3 id={`tokens-${path}`}>{t.tokenPaths[path].title}</h3>
    <p>{t.tokenPaths[path].body}</p>
    <Matrix headings={t.tokenHeadings} rows={t.tokenRows.filter(row => row.path === path)} fields={['detail', 'software', 'platforms']} copy={t} labelledBy={`tokens-${path}`}/>
   </section>)}
   <div className={styles.split}>
    <aside className={styles.note}>
     <h3>{t.tokenPolicyTitle}</h3>
     <Points items={t.tokenPolicy}/>
    </aside>
    <aside className={styles.note}>
     <h3>{t.tokenSourceTitle}</h3>
     <p>{t.tokenBuyNote}</p>
     <p className={styles.noteLinks}><SourceLink id="stisc-offices" copy={t}>{t.offices}</SourceLink> <a href="#buy">{t.buyLink}</a></p>
    </aside>
   </div>
  </section>

  <section className={styles.section} aria-labelledby="adapters">
   <p className="devices-eyebrow">03</p>
   <h2 id="adapters">{t.adapters}</h2>
   <p className={styles.sectionIntro}>{t.adaptersIntro}</p>
   <div className={styles.direct}>
    <div>
     <h3>{t.directTitle}</h3>
     <p>{t.directBody}</p>
    </div>
    <Flow steps={t.directFlow}/>
   </div>
   <div className="devices-choice-grid">
    <Adapter id="usb-c" title={t.usbTitle} flow={t.usbFlow} points={t.usbPoints} image="/img/devices/usb-c-apple.jpg" product="apple-usbc" copy={t}/>
    <Adapter id="lightning" title={t.lightningTitle} flow={t.lightningFlow} points={t.lightningPoints} image="/img/devices/lightning-camera.jpg" product="apple-lightning" copy={t}>
     <SourceLink id="apple-power" copy={t}>{t.powerGuidance}</SourceLink>
    </Adapter>
   </div>
   <p className={styles.footnote}>{t.adapterNotTested}</p>
   <section className={cx('devices-direction', styles.direction)} aria-labelledby="adapter-direction">
    <div className="devices-direction-photo"><DeviceVisual image="/img/devices/lightning-usbc.jpg" alt={direction}/></div>
    <div>
     <h3 id="adapter-direction">{t.directionTitle}</h3>
     <p>{t.direction}</p>
     <SourceLink id="apple-direction" copy={t}>{t.directionLink}</SourceLink>
    </div>
   </section>
  </section>

  <section className={styles.section} aria-labelledby="drivers">
   <p className="devices-eyebrow">04</p>
   <h2 id="drivers">{t.drivers}</h2>
   <p className={styles.sectionIntro}>{t.driversIntro}</p>
   <dl className={styles.concepts}>{t.conceptRows.map(([name, description]) => <div key={name}>
    <dt>{name}</dt>
    <dd>{description}</dd>
   </div>)}</dl>

   <h3 className={styles.subhead}>{t.systemsTitle}</h3>
   <dl className={styles.systems}>{t.softwareRows.map(([name, description]) => <div key={name}>
    <dt>{name}</dt>
    <dd>{description}</dd>
   </div>)}</dl>

   <div className={styles.downloads}>
    <h3>{t.officialDownloads}</h3>
    <p>{t.downloadNote}</p>
    <dl className={styles.downloadGroups}>{downloadKinds.map(kind => <div key={kind}>
     <dt>{t.kinds[kind]}</dt>
     <dd>{downloadSources.filter(id => references.sources[id].kind === kind).map(id => <SourceLink key={id} id={id} copy={t}/>)}</dd>
    </div>)}</dl>
    <div className={styles.vendor}>
     <h4>{t.vendorLimitsTitle}</h4>
     <p>{t.vendorLimits}</p>
    </div>
   </div>

   <section className={styles.legacy} id="legacy-windows" aria-labelledby="legacy-windows-title">
    <p><span className={cx(styles.badge, styles.installed)}>{t.legacyBadge}</span></p>
    <h3 id="legacy-windows-title">{t.legacyTitle}</h3>
    <p>{t.legacyIntro}</p>
    <ul className={styles.facts}>{t.legacyFacts.map(fact => <li key={fact}>{fact}</li>)}</ul>
    <h4>{t.legacyRequirementsTitle}</h4>
    <div className={styles.versions}>{t.legacyRows.map(row => <article key={row.name}>
     <h5>{row.name}</h5>
     <p className={styles.build}>{row.build}</p>
     <Points items={row.needs}/>
    </article>)}</div>
    <details className={styles.details}>
     <summary>{t.legacyDetails}</summary>
     <Points items={t.legacyLimits}/>
     <h4>{t.legacySources}</h4>
     <div className={styles.inlineSources}>{legacySources.map(id => <SourceLink key={id} id={id} copy={t}/>)}</div>
    </details>
   </section>
  </section>

  <section className={styles.buy} aria-labelledby="buy">
   <h2 id="buy">{t.buyTitle}</h2>
   <dl className={styles.buyPoints}>{t.buyPoints.map(([name, description]) => <div key={name}>
    <dt>{name}</dt>
    <dd>{description}</dd>
   </div>)}</dl>
   <div className={styles.buyLinks}>
    <SourceLink id="stisc-offices" copy={t}>{t.offices}</SourceLink>
    <Link to={local('/docs/start/')}>{t.start}</Link>
    <Link to={local('/downloads/')}>{t.download}</Link>
   </div>
  </section>

  <footer className={cx('devices-notes', styles.notes)}>
   <p>{t.notes}</p>
   <p>{t.checked}</p>
   <div className={styles.inlineSources}>{platformSources.map(id => <SourceLink key={id} id={id} copy={t}/>)}</div>
  </footer>
 </div>;
}

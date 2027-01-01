import React, {useId, useState} from 'react';
import CodeBlock from '@theme/CodeBlock';
import useText from '../i18n/useText';
import useBrowserPlatform from './useBrowserPlatform';
import catalog from '../data/agent-clients.json';
import styles from './AgentConfigurator.module.css';

// The ZIP and the table in the guide come from the same data. Only the app can create a token.
const {clients, endpoint} = catalog;
const desktops = ['macos', 'windows', 'linux'];

export default function AgentConfigurator() {
 const t = useText();
 const title = useId();
 const detected = useBrowserPlatform();
 const [selected, setSelected] = useState(null);
 const [id, setId] = useState('codex');
 const platform = selected ?? (desktops.includes(detected) ? detected : 'macos');
 const client = clients.find(item => item.id === id);
 const file = client?.files[platform];
 return <section className={styles.panel} aria-labelledby={title}>
  <h3 id={title}>{t('agentTitle')}</h3>
  <div className={styles.choices}>
   <label>{t('agentDesktop')}
    <select value={platform} onChange={event => setSelected(event.target.value)}>
     {desktops.map(name => <option key={name} value={name}>{t('platform_' + name)}</option>)}
    </select>
   </label>
   <label>{t('agentClient')}
    <select value={id} onChange={event => setId(event.target.value)}>
     {clients.map(item => <option key={item.id} value={item.id}>{item.name}</option>)}
     <option value="other">{t('agentOther')}</option>
    </select>
   </label>
  </div>
  <div className={styles.result} role="status" aria-atomic="true">
   {!client ? <>
    <strong>{t('agentLocal')} · Streamable HTTP</strong>
    <code className={styles.location} dir="ltr">{endpoint}</code>
    <div className={styles.hint}>{t('agentManual')}</div>
   </> : !file ? <strong>{t('agentWindowsOnly')}</strong> : <>
    <strong>{client.name}</strong> · {client.format.toUpperCase()}
    <div className={styles.hint}>{t(client.preset ? 'agentPreset' : 'agentOwn')}</div>
    {client.note === 'bridge' && <div className={styles.hint}>{t('agentBridge')}</div>}
    <div className={styles.hint}>{t('agentLocation')}</div>
    <code className={styles.location} dir="ltr">{file}</code>
    <CodeBlock language={client.format}>{client.example}</CodeBlock>
    {client.env && <><div className={styles.hint}>{t('agentEnv')}</div><code className={styles.location} dir="ltr">{client.env}</code></>}
    <div className={styles.hint}>{t('agentCheck')}</div>
    <code className={styles.location} dir="ltr">{client.check}</code>
   </>}
  </div>
 </section>;
}

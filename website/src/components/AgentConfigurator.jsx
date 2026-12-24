import React, {useId, useState} from 'react';
import useText from '../i18n/useText';
import useBrowserPlatform from './useBrowserPlatform';
import styles from './AgentConfigurator.module.css';

// Destination hints mirror the desktop presets. Only the app generates credentials.
const clients = {
 antigravity: ['Google Antigravity CLI', '.gemini/config/mcp_config.json'],
 claude: ['Claude Code', '.claude.json'],
 cline: ['Cline CLI', '.cline/data/settings/cline_mcp_settings.json'],
 codex: ['Codex', '.codex/config.toml'],
 cursor: ['Cursor', '.cursor/mcp.json'],
 gemini: ['Gemini CLI', '.gemini/settings.json'],
 copilot: ['GitHub Copilot CLI', '.copilot/mcp-config.json'],
 kiro: ['Kiro', '.kiro/settings/mcp.json'],
 opencode: ['OpenCode', '.config/opencode/opencode.json'],
 zed: ['Zed', '.config/zed/settings.json'],
};
const desktops = ['macos', 'windows', 'linux'];

function destination(client, platform) {
 const path = clients[client]?.[1];
 if (!path) return null;
 if (platform !== 'windows') return '~/' + path;
 return client === 'zed' ? '%APPDATA%\\Zed\\settings.json' : '%USERPROFILE%\\' + path.replaceAll('/', '\\');
}

export default function AgentConfigurator() {
 const t = useText();
 const title = useId();
 const detected = useBrowserPlatform();
 const [selected, setSelected] = useState(null);
 const [client, setClient] = useState('codex');
 const platform = selected ?? (desktops.includes(detected) ? detected : 'macos');
 const file = destination(client, platform);
 const name = clients[client]?.[0] ?? t('agentOther');
 return <section className={styles.panel} aria-labelledby={title}>
  <h3 id={title}>{t('agentTitle')}</h3>
  <div className={styles.choices}>
   <label>{t('agentDesktop')}
    <select value={platform} onChange={event => setSelected(event.target.value)}>
     {desktops.map(id => <option key={id} value={id}>{t('platform_' + id)}</option>)}
    </select>
   </label>
   <label>{t('agentClient')}
    <select value={client} onChange={event => setClient(event.target.value)}>
     {Object.entries(clients).map(([id, [label]]) => <option key={id} value={id}>{label}</option>)}
     <option value="other">{t('agentOther')}</option>
    </select>
   </label>
  </div>
  <div className={styles.result} role="status" aria-atomic="true">
   {file ? <>
    <strong>{name}</strong> · {file.endsWith('.toml') ? 'TOML' : 'JSON'}
    <div className={styles.hint}>{t('agentLocation')}</div>
    <code className={styles.location} dir="ltr">{file}</code>
   </> : <>
    <strong>{t('agentLocal')} · Streamable HTTP</strong>
    <code className={styles.location} dir="ltr">http://127.0.0.1:18481/mcp</code>
    <div className={styles.hint}>{t('agentManual')}</div>
   </>}
  </div>
 </section>;
}

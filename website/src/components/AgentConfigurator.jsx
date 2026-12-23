import React from 'react';
import styles from './AgentConfigurator.module.css';

export default function AgentConfigurator() {
 return <section className={styles.panel} aria-labelledby="agent-configurator-title">
  <h2 id="agent-configurator-title">Connect an agent in the desktop app</h2>
  <ol className={styles.steps}>
   <li>Open eSemnBun on macOS, Windows or Linux and find MCP in Settings.
    On a Mac, open <strong>Settings → General → Local automation → Manage MCP…</strong></li>
   <li>Choose a PDF folder, enable MCP and select <strong>Add Client…</strong></li>
   <li>Choose your agent and merge the configuration into its private settings. Keep the token out of websites and chats.</li>
  </ol>
  <p className={styles.footnote}>The app accepts local connections at <code>http://127.0.0.1:18481/mcp</code>. You approve each signature in eSemnBun.</p>
 </section>;
}

import './support/register.mjs';
import {afterEach, test} from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {jsx, render, textOf} from './support/react.mjs';
import {resetSite} from './support/site.mjs';
import {installBrowser} from './support/browser.mjs';

const {default: AgentConfigurator} = await import('../src/components/AgentConfigurator.jsx');
let browser;
afterEach(() => {
  browser?.restore();
  resetSite();
});
const change = (root, index, value) => root.fire(root.findAll('select')[index], 'onChange', {target: {value}});

test('desktop setup provides local guidance without collecting credentials', () => {
  browser = installBrowser({userAgent: 'Mozilla/5.0 (Macintosh)'});
  const root = render(jsx(AgentConfigurator, {}));
  assert.ok(root.text().includes('Find your client settings'));
  assert.doesNotMatch(root.text(), /Homebrew|unattended|esemnbun-mcp|desktop approval directory|clipboard/i);
  for (const tag of ['pre', 'input', 'textarea', 'form', 'button']) assert.equal(root.findAll(tag).length, 0);
  assert.equal(root.findAll('label').length, 2);
  assert.equal(root.find(node => node.props.role === 'status').props['aria-atomic'], 'true');
  assert.equal(root.find('section').props['aria-labelledby'], root.find('h3').props.id);
  assert.ok(root.text().includes('~/.codex/config.toml'));
  assert.ok(root.text().includes('TOML'));
  change(root, 1, 'claude');
  assert.ok(root.text().includes('~/.claude.json'));
  assert.ok(root.text().includes('JSON'));
  change(root, 1, 'other');
  assert.ok(root.text().includes('Authorization'));
  assert.ok(root.text().includes('http://127.0.0.1:18481/mcp'));
  assert.ok(!root.text().includes('~/.'));
  root.unmount();
});

test('all ten client destinations and manual setup follow the selected platform', () => {
  browser = installBrowser({userAgent: 'Mozilla/5.0 (Windows NT 10.0)'});
  const root = render(jsx(AgentConfigurator, {}));
  assert.equal(root.find('select').props.value, 'windows');
  const names = root.findAll('option').slice(3).map(item => item.props.value);
  assert.deepEqual(names, ['antigravity', 'claude', 'cline', 'codex', 'cursor', 'gemini', 'copilot', 'kiro', 'opencode', 'zed', 'other']);
  for (const name of names.slice(0, -1)) {
    change(root, 1, name);
    assert.ok(root.text().includes(name === 'zed' ? '%APPDATA%\\Zed\\settings.json' : '%USERPROFILE%\\'));
  }
  change(root, 0, 'linux');
  assert.ok(root.text().includes('~/.config/zed/settings.json'));
  assert.ok(!root.text().includes('%APPDATA%'));
  root.unmount();
});

test('mobile visitors can configure a desktop, with localized instructions for each language', () => {
  browser = installBrowser({userAgent: 'Mozilla/5.0 (iPhone)'});
  for (const [locale, title, manual] of [['ro','Găsește setările clientului','În client'],['ru','Где хранятся настройки клиента','В клиенте']]) {
    resetSite({locale});
    const root = render(jsx(AgentConfigurator, {}));
    assert.ok(textOf(root.find('h3')).includes(title));
    change(root, 1, 'other');
    assert.ok(root.text().includes(manual));
    assert.doesNotMatch(root.text(), /Settings|Connect an agent|Choose a PDF/);
    root.unmount();
  }
});

test('displayed configuration files match each native desktop preset', async () => {
  browser = installBrowser();
  const root = render(jsx(AgentConfigurator, {}));
  const sources = {
    macos: 'apple/Apps/macOS/Automation/MCP/MacMCPClient.swift',
    windows: 'windows/src/MoldSign.Desktop/Mcp/AppMcpPreset.cs',
    linux: 'linux/Sources/MoldSignGnome/Infrastructure/MCP/MCPClient.swift',
  };
  const options = root.findAll('option').slice(3).map(node => node.props.value);
  for (const [platform, path] of Object.entries(sources)) {
    const source = await readFile(new URL('../../' + path, import.meta.url), 'utf8');
    // Read the destination switch or C# verbatim path directly, without duplicating paths in tests.
    const pattern = platform === 'windows'
      ? /new\("([a-z]+)",\s*"[^"]+",\s*(?:@"([^"]+)"|null),/g
      : /case\s+\.(\w+):\s*return\s+(?:"(~\/[^"]+)"|nil)/g;
    const paths = new Map([...source.matchAll(pattern)].map(([, client, file]) => [client, file]));
    assert.deepEqual([...paths.keys()].sort(), [...options].sort(), platform);
    const endpoint = source.match(/\bendpoint\s*=\s*"([^"]+)"/i)?.[1];
    change(root, 0, platform);
    for (const client of options) {
      change(root, 1, client);
      const actual = textOf(root.find('code'));
      assert.equal(actual, client === 'other' ? endpoint : paths.get(client), platform + '/' + client);
    }
  }
  root.unmount();
});

import './support/register.mjs';
import {afterEach, test} from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {jsx, render, textOf} from './support/react.mjs';
import {resetSite} from './support/site.mjs';
import {installBrowser} from './support/browser.mjs';
import catalog from '../src/data/agent-clients.json' with {type: 'json'};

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
  assert.ok(root.text().includes('Settings for your agent'));
  assert.doesNotMatch(root.text(), /Homebrew|unattended|esemnbun-mcp|desktop approval directory|clipboard/i);
  for (const tag of ['input', 'textarea', 'form', 'button']) assert.equal(root.findAll(tag).length, 0);
  assert.equal(root.findAll('label').length, 2);
  assert.equal(root.find(node => node.props.role === 'status').props['aria-atomic'], 'true');
  assert.equal(root.find('section').props['aria-labelledby'], root.find('h3').props.id);
  assert.ok(root.text().includes('~/.codex/config.toml'));
  assert.ok(root.text().includes('TOML'));
  assert.ok(root.text().includes('Bearer REPLACE_WITH_TOKEN_FROM_ESEMNBUN'));
  assert.ok(root.text().includes('choose Add Client and this agent'));
  change(root, 1, 'claude');
  assert.ok(root.text().includes('~/.claude.json'));
  assert.ok(root.text().includes('JSON'));
  change(root, 1, 'claude-desktop');
  assert.ok(root.text().includes('type Other'));
  assert.ok(root.text().includes('mcp-remote, a program by another author'));
  change(root, 1, 'other');
  assert.ok(root.text().includes('Authorization'));
  assert.ok(root.text().includes('http://127.0.0.1:18481/mcp'));
  assert.ok(!root.text().includes('~/.'));
  root.unmount();
});

test('twenty agents show their file, entry and check on the selected platform', () => {
  browser = installBrowser({userAgent: 'Mozilla/5.0 (Windows NT 10.0)'});
  const root = render(jsx(AgentConfigurator, {}));
  assert.equal(root.find('select').props.value, 'windows');
  const names = root.findAll('option').slice(3).map(item => item.props.value);
  assert.equal(names.length, 21);
  assert.deepEqual(names, [...catalog.clients.map(client => client.id), 'other']);
  for (const [index, platform] of ['macos', 'windows', 'linux'].entries()) {
    change(root, 0, platform);
    for (const client of catalog.clients) {
      change(root, 1, client.id);
      const text = root.text();
      const file = client.files[platform];
      if (!file) {
        assert.ok(text.includes('runs on Windows only') && !text.includes('Bearer'), client.id);
        continue;
      }
      assert.match(file, index === 1 ? /^%(USERPROFILE|APPDATA)%\\/ : /^~\//, client.id);
      for (const shown of [file, client.example.trim(), client.check, client.env ?? '']) assert.ok(text.includes(shown), client.id + ' ' + shown);
    }
  }
  root.unmount();
});

test('mobile visitors can configure a desktop, with localized instructions for each language', () => {
  browser = installBrowser({userAgent: 'Mozilla/5.0 (iPhone)'});
  for (const [locale, title, manual] of [['ro','Setările agentului tău','În client'],['ru','Настройки вашего агента','В клиенте']]) {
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
  // The app has an entry of its own for these. The others use its general one.
  const options = [...catalog.clients.filter(client => client.preset).map(client => client.id), 'other'];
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

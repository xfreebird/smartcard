import './support/register.mjs';
import {afterEach, test} from 'node:test';
import assert from 'node:assert/strict';
import {jsx, render, textOf} from './support/react.mjs';
import {installBrowser} from './support/browser.mjs';
import {configuration, initialSettings, skill} from '../src/components/agentConfiguration.mjs';

const {default: AgentConfigurator} = await import('../src/components/AgentConfigurator.jsx');
let browser;
afterEach(() => browser?.restore());

const field = (root, label) => root.find(node => node.type === 'label' && textOf(node).startsWith(label));
const input = (root, label) => root.hosts(field(root, label).children).find(node => node.type === 'input' || node.type === 'select');
const change = (root, label, value) => root.fire(input(root, label), 'onChange', {target: {value}});
const mode = (root, value) => root.fire(root.find(node => node.type === 'input' && node.props.value === value), 'onChange');

test('Mac setup directs users to the app without web configuration or downloads', () => {
  browser = installBrowser();
  const root = render(jsx(AgentConfigurator, {}));
  assert.equal(input(root, 'Computer').props.value, 'macos');
  assert.match(root.text(), /Settings → General → Local automation → Manage MCP…/);
  assert.ok(root.text().includes('Add Client…'));
  assert.ok(root.text().includes('http://127.0.0.1:18481/mcp'));
  assert.doesNotMatch(root.text(), /Homebrew|unattended|esemnbun-mcp|desktop approval directory|clipboard/i);
  assert.equal(root.findAll('pre').length, 0);
  assert.equal(root.findAll('input').length, 0);
  assert.equal(root.findAll('button').length, 0);
  assert.equal(root.findAll('select').length, 1);
});

test('platform, client and mode choices update fields, notices and downloads', () => {
  browser = installBrowser();
  const root = render(jsx(AgentConfigurator, {}));
  change(root, 'Computer', 'linux');
  change(root, 'AI agent', 'claude-desktop');
  assert.ok(root.text().includes('Confirm that your Claude Desktop build supports Linux'));
  assert.equal(input(root, 'Installed MCP executable').props.value, '/usr/bin/esemnbun-mcp');
  assert.ok(textOf(root.findAll('button').at(-1)).endsWith('instructions'));
  mode(root, 'approval');
  assert.ok(root.text().includes('Private desktop approval directory'));
  change(root, 'AI agent', 'windsurf');
  assert.ok(textOf(root.findAll('button').at(-1)).endsWith('workflow'));
  change(root, 'AI agent', 'cline');
  assert.ok(textOf(root.findAll('button').at(-1)).endsWith('rule'));
  change(root, 'AI agent', 'codex');
  change(root, 'Computer', 'windows');
  assert.equal(input(root, 'Installed MCP executable').props.value, 'C:\\Program Files\\eSemnBun\\bin\\esemnbun.exe');
  assert.equal(root.find('pre').props['data-language'], 'toml');
  assert.ok(root.findAll(node => node.type === 'input' && node.props.value === 'approval')[0].props.checked);
  assert.ok(textOf(field(root, 'Installed MCP executable')).includes('Use the actual installed executable'));
  change(root, 'Computer', 'macos');
  assert.equal(root.findAll('input').length, 0);
  assert.equal(root.findAll('pre').length, 0);
  assert.equal(root.findAll('button').length, 0);
  change(root, 'Computer', 'windows');
  assert.deepEqual(root.findAll(node => node.props.type === 'radio').map(node => node.props.checked), [true, false, false]);
});

test('unattended signing requires a certificate, provider reference and optional CLI path', () => {
  browser = installBrowser();
  const root = render(jsx(AgentConfigurator, {}));
  change(root, 'Computer', 'linux');
  mode(root, 'unattended');
  assert.ok(root.text().includes('Unattended signing policy'));
  assert.equal(root.findAll('pre').length, 0);
  assert.ok(root.text().includes('Complete the highlighted fields'));
  const certificate = input(root, 'Signing certificate SHA-256');
  assert.equal(certificate.props['aria-invalid'], true);
  assert.equal(root.find(node => node.props.id === certificate.props['aria-describedby']).type, 'span');
  change(root, 'Signing certificate SHA-256', 'a'.repeat(64));
  change(root, 'Credential provider', 'onepassword');
  assert.equal(input(root, 'Credential reference').props.value, 'op://Vault/Item/field');
  assert.ok(textOf(field(root, 'Credential reference')).includes('Example: op://Vault/Item/field.'));
  assert.ok(root.text().includes('Installed 1Password CLI executable'));
  assert.equal(root.findAll('pre').length, 1);
  change(root, 'Credential reference', '1234');
  assert.equal(input(root, 'Credential reference').props['aria-invalid'], true);
  assert.equal(root.findAll(node => node.type === 'option' && node.props.value === 'secret-service').length, 1);
  change(root, 'Computer', 'macos');
  assert.doesNotMatch(root.text(), /unattended|Credential reference|Download configuration/i);
});

test('copy reports success or the manual fallback, and downloads create files', async () => {
  const writes = [];
  browser = installBrowser({clipboard: {writeText: async text => writes.push(text)}});
  const root = render(jsx(AgentConfigurator, {}));
  change(root, 'Computer', 'linux');
  assert.equal(root.find('pre').children[0], configuration(initialSettings('linux')));
  assert.equal(root.find('pre').props['data-language'], 'json');
  assert.ok(root.text().includes('Claude Code · Linux'));
  assert.ok(root.findAll('a').some(node => node.props.href === '/downloads/'));
  assert.equal(input(root, 'Installed MCP executable').props['aria-invalid'], false);
  const button = label => root.find(node => node.type === 'button' && textOf(node).startsWith(label));
  await root.fire(button('Copy configuration'), 'onClick');
  assert.deepEqual(writes, [configuration(initialSettings('linux'))]);
  assert.equal(textOf(root.findAll(node => node.props['aria-live'] === 'polite')[0]), 'Configuration copied.');
  change(root, 'Folder the agent may read', '/home/me/Other');
  assert.equal(textOf(root.find(node => node.props['aria-live'] === 'polite')), '');
  browser.values.navigator.clipboard.writeText = async () => {
    throw new Error('denied');
  };
  await root.fire(button('Copy configuration'), 'onClick');
  assert.match(textOf(root.find(node => node.props['aria-live'] === 'polite')), /^Copy is unavailable here/);

  const created = [];
  const original = URL.createObjectURL;
  URL.createObjectURL = blob => {
    created.push(blob);
    return `blob:fixture-${created.length}`;
  };
  try {
    root.fire(button('Download configuration'), 'onClick');
    root.fire(button('Download installation guide'), 'onClick');
    root.fire(button('Download document'), 'onClick');
  } finally {
    URL.createObjectURL = original;
  }
  assert.deepEqual(browser.created.map(anchor => [anchor.download, anchor.clicked]),
    [['.mcp.json', 1], ['esemnbun-claude-code-linux-setup.md', 1], ['SKILL.md', 1]]);
  assert.equal(await created[2].text(), skill);
  assert.equal(created[0].type, 'text/plain;charset=utf-8');
});

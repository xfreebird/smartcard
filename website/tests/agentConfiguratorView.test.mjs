import './support/register.mjs';
import {test} from 'node:test';
import assert from 'node:assert/strict';
import {jsx, render} from './support/react.mjs';

const {default: AgentConfigurator} = await import('../src/components/AgentConfigurator.jsx');

test('all platforms configure desktop clients locally without entering credentials on the website', () => {
  const root = render(jsx(AgentConfigurator, {}));
  assert.match(root.text(), /macOS, Windows or Linux/);
  assert.match(root.text(), /Settings → General → Local automation → Manage MCP…/);
  assert.ok(root.text().includes('Add Client…'));
  assert.ok(root.text().includes('http://127.0.0.1:18481/mcp'));
  assert.doesNotMatch(root.text(), /Homebrew|unattended|esemnbun-mcp|desktop approval directory|clipboard/i);
  for (const element of ['pre', 'input', 'button', 'select']) assert.equal(root.findAll(element).length, 0);
  root.unmount();
});

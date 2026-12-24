import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {test} from 'node:test';

const site = new URL('../', import.meta.url);
const read = file => readFileSync(new URL(file, site), 'utf8');
const catalog = JSON.parse(read('../localization/catalog.json')).entries;
const locales = ['en', 'ro', 'ru'];
const guide = (locale, page) => read(locale === 'en' ? `docs/${page}` :
  `i18n/${locale}/docusaurus-plugin-content-docs/current/${page}`);
const setup = locale => guide(locale, 'integrations/mcp-agents.md');

test('localized MCP guides cover the same tools, links and JSON examples', () => {
  function references(text) {
    return {
      links: [...text.matchAll(/\]\(([^)]+)\)/g)].map(([, url]) =>
        url.replace(/^https:\/\/esemnbun\.md\/(ro|ru)\//, 'https://esemnbun.md/')).sort(),
      code: [...text.matchAll(/`([^`\n]+)`/g)].map(([, value]) => value).sort(),
      examples: [...text.matchAll(/```json\n([\s\S]+?)\n```/g)].map(([, json]) => JSON.parse(json)),
    };
  }
  for (const page of ['integrations/mcp-agents.md', 'mcp-moldsign.md']) {
    const baseline = references(guide('en', page));
    for (const locale of ['ro', 'ru']) {
      assert.deepEqual(references(guide(locale, page)), baseline, `${locale} ${page}`);
    }
  }
});

test('each MCP setup guide includes the client helper, examples, stamp option and localized walkthrough', () => {
  for (const locale of locales) {
    const text = setup(locale);
    assert.match(text, /<AgentConfigurator\s*\/>/);
    assert.ok(text.includes('](https://esemnbun.md/downloads/esemnbun-agent-integrations.zip)'));
    assert.ok(text.includes('`"stamp": {}`'));
    for (const name of ['mcp', 'mcp-client', 'mcp-review']) {
      const url = `/img/guide/macos/${locale}/${name}.png`;
      assert.ok(text.includes(`src="${url}"`), url);
      const image = readFileSync(new URL(`static${url}`, site));
      assert.equal(image.subarray(1, 4).toString(), 'PNG', url);
    }
  }
});

test('MCP settings paths, switches and client actions match each native translation', () => {
  const routes = {
    apple: ['macOS', 'ui_settings', 'ui_general', 'automation_title', 'automation_mcp_manage'],
    windows: ['Windows', 'SettingsPageTitle.Text', 'automation_title'],
    linux: ['Linux', 'ui_preferences', 'linux_general', 'automation_title', 'automation_mcp_title'],
  };
  for (const locale of locales) {
    const text = setup(locale);
    for (const [platform, [display, ...keys]] of Object.entries(routes)) {
      const label = key => {
        const value = catalog.find(row => row.platform === platform && row.key === key)?.translations[locale];
        assert.ok(value, `${locale} ${platform} ${key}`);
        return value;
      };
      const route = `| ${display} | ${keys.map(label).join(' → ')} | ${label('automation_mcp_enable')} |`;
      assert.ok(text.includes(route), route);
      for (const key of ['automation_mcp_add', 'automation_mcp_other', 'automation_mcp_create_copy']) {
        assert.ok(text.includes(`**${label(key)}**`), `${locale} ${platform} ${key}`);
      }
    }
  }
});

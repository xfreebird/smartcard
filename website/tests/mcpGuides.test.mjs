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
const examples = text => [...text.matchAll(/```json\n([\s\S]+?)\n```/g)].map(([, json]) => JSON.parse(json));

test('localized MCP guides cover the same tools, links and JSON examples', () => {
  function references(text) {
    return {
      links: [...text.matchAll(/\]\(([^)]+)\)/g)].map(([, url]) =>
        url.replace(/^https:\/\/esemnbun\.md\/(ro|ru)\//, 'https://esemnbun.md/')
          .replace(/-(?:en|ro|ru)\.svg$/, '.svg')).sort(),
      code: [...text.matchAll(/`([^`\n]+)`/g)].map(([, value]) => value).sort(),
      examples: examples(text),
    };
  }
  for (const page of ['integrations/mcp-agents.md', 'mcp-moldsign.md']) {
    const baseline = references(guide('en', page));
    for (const locale of ['ro', 'ru']) {
      assert.deepEqual(references(guide(locale, page)), baseline, `${locale} ${page}`);
    }
  }
});

test('MCP guides cover attachment binding, recovery and returning the verified signed copy', () => {
  const contract = read('../spec/mcp.md');
  const calls = examples(contract).filter(item => item.method === 'tools/call').map(item => item.params);
  const tools = new Set(calls.map(call => call.name));
  assert.deepEqual([...tools], ['get_pdf_folder', 'verify_pdf', 'prepare_signing', 'prepare_signing_batch', 'get_job', 'cancel_job']);
  assert.deepEqual(calls.find(call => call.name === 'get_pdf_folder').arguments ?? {}, {});
  const bound = calls.filter(call => call.arguments?.expected_sha256 !== undefined);
  assert.equal(bound.length, 1);
  assert.equal(bound[0].name, 'prepare_signing');
  const args = bound[0].arguments;
  assert.match(args.expected_sha256, /^[0-9A-Fa-f]{64}$/);
  assert.match(args.filename, /^[a-z0-9][a-z0-9-]*\.pdf$/i);
  for (const locale of locales) {
    const overview = guide(locale, 'mcp-moldsign.md');
    const text = setup(locale);
    for (const name of tools) {
      assert.ok(overview.includes('| `' + name + '` |'), `${locale} ${name}`);
    }
    const rows = examples(text);
    assert.deepEqual(rows.filter(item => 'expected_sha256' in item), [args], locale);
    assert.ok(rows.some(item => item.stamp && !('expected_sha256' in item)), locale);
    assert.ok(text.includes('`tools/list`'), locale);
    for (const key of ['get_pdf_folder', 'folder_path', 'max_pdf_bytes', '"33554432"', 'next_step',
      'input_sha256', 'PDF_MISMATCH', 'PDF_UNAVAILABLE', 'FOLDER_UNAVAILABLE', 'completed',
      'output_path', 'output_filename', 'output_sha256']) {
      for (const doc of [contract, text]) assert.ok(doc.includes('`' + key + '`'), `${locale} ${key}`);
    }
  }
});

test('batch examples use one ordered request, distinct PDFs and per-file options', () => {
  const spec = read('../spec/mcp.md');
  const calls = examples(spec).filter(item => item.params?.name === 'prepare_signing_batch');
  assert.equal(calls.length, 1);
  const args = calls[0].params.arguments;
  assert.deepEqual(Object.keys(args), ['documents']);
  const docs = args.documents;
  assert.ok(docs.length >= 2 && docs.length <= 10);
  assert.equal(new Set(docs.map(item => item.filename.toLowerCase())).size, docs.length);
  for (const item of docs) {
    assert.ok(Object.keys(item).every(key => ['filename', 'expected_sha256', 'stamp'].includes(key)));
    assert.match(item.filename, /^[a-z0-9][a-z0-9-]*\.pdf$/i);
    assert.match(item.expected_sha256, /^[0-9A-Fa-f]{64}$/);
  }
  assert.ok(docs.some(item => item.stamp) && docs.some(item => !item.stamp));
  for (const locale of locales) {
    const text = setup(locale);
    assert.deepEqual(examples(text).filter(item => item.documents), [args], locale);
    const batch = text.split(/^## /m).find(section => section.includes('"documents":'));
    assert.ok(batch, locale);
    assert.match(batch, /2–10/);
    assert.match(batch, /32 (?:MiB|МиБ)/);
    for (const key of ['prepare_signing_batch', 'job_id', 'get_job', 'documents', 'input_sha256',
      'output_filename', 'output_sha256', 'output_path', 'failed', 'cancelled']) {
      assert.ok(batch.includes('`' + key + '`'), `${locale} ${key}`);
    }
  }
});

test('offline PDF reports and privacy disclosures match across languages', () => {
  const report = examples(read('../spec/mcp.md')).find(example => Array.isArray(example.signatures));
  assert.equal(report.mode, 'offline');
  assert.equal(report.revocation_checked, false);
  assert.equal(report.timestamp_signature_checked, false);
  const [entry] = report.signatures;
  assert.deepEqual(Object.keys(entry).sort(), [
    'certificate', 'chain_trusted', 'content_intact', 'index', 'kind', 'level',
    'signature_valid', 'signer_name', 'signing_time', 'status', 'timestamp_time',
  ]);
  assert.deepEqual(Object.keys(entry.certificate).sort(), [
    'issuer', 'serial_number', 'sha256', 'valid_from', 'valid_until',
  ]);
  const fields = [...Object.keys(report), ...Object.keys(entry), ...Object.keys(entry.certificate),
    'signatures_truncated', 'offline', 'true', 'false'];
  for (const page of [guide('en', 'developers/formats-and-bridge.md'), ...locales.map(setup)]) {
    for (const field of fields) assert.ok(page.includes('`' + field + '`'), field);
    assert.match(page, /100/);
    assert.match(page, /UTC/);
  }
  for (const locale of locales) {
    const policy = read(locale === 'en' ? 'src/pages/privacy.md' :
      `i18n/${locale}/docusaurus-plugin-content-pages/privacy.md`);
    const disclosure = policy.split(/^## /m).find(section => /^[^\n]*MCP/.test(section));
    for (const term of ['`verify_pdf`', '100', 'UTC', 'IDNP', 'SHA-256']) {
      assert.ok(disclosure?.includes(term), `${locale} MCP privacy disclosure: ${term}`);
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

test('the table of agents says what the shared agent data says', () => {
  const {clients, checked} = JSON.parse(read('src/data/agent-clients.json'));
  assert.equal(clients.length, 20);
  for (const locale of locales) {
    const text = setup(locale);
    const rows = text.split('\n').filter(line => /^\| (?:\*\*)?[A-Z].*`[^`]+` \|$/.test(line) && clients.some(client =>
      line.startsWith(`| ${client.preset ? `**${client.name}**` : client.name} |`)));
    assert.equal(rows.length, 20, locale);
    clients.forEach((client, index) => {
      const codes = [...rows[index].matchAll(/`([^`]+)`/g)].map(([, value]) => value);
      assert.equal(codes.at(-1), client.check, client.id);
      const known = new Set(Object.values(client.files));
      for (const file of codes.slice(0, -1)) assert.ok(known.has(file), `${locale} ${client.id} ${file}`);
      const reached = new Set([...codes, `%USERPROFILE%\\${codes[0].slice(2).replaceAll('/', '\\')}`]);
      for (const file of known) assert.ok(reached.has(file), `${locale} ${client.id} misses ${file}`);
    });
    assert.ok(text.includes('](https://esemnbun.md/downloads/esemnbun-cli-skill.zip)'), locale);
    assert.ok(text.includes(`src="/img/guide/macos/${locale}/mcp.png"`) && text.includes(`](/img/developers/mcp-paths-${locale}.svg)`), locale);
    assert.ok(text.includes(checked.slice(0, 4)), locale);
  }
});

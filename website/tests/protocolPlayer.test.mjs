import './support/register.mjs';
import {afterEach, test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync, readdirSync} from 'node:fs';
import {jsx, render, textOf} from './support/react.mjs';
import {resetSite} from './support/site.mjs';
import protocols from '../src/data/protocols.json' with {type: 'json'};

const {default: ProtocolPlayer, readProtocol} = await import('../src/components/ProtocolPlayer.jsx');
const site = new URL('../', import.meta.url);
afterEach(resetSite);
const button = (root, text) => root.findAll('button').find(node => textOf(node).includes(text));

test('every protocol is complete, and every page that shows one names a real protocol', () => {
  for (const [name, {lanes, steps}] of Object.entries(protocols)) {
    assert.ok(lanes.length >= 2 && lanes.length <= 4, name);
    assert.ok(steps[0].phase, `${name} starts with a phase`);
    for (const step of steps.filter(item => !item.phase)) {
      for (const end of [step.from, step.to]) assert.ok(Number.isInteger(end) && lanes[end], name);
      assert.ok(step.label && step.text, name);
      assert.ok([undefined, 'reply', 'stop'].includes(step.kind), name);
    }
  }
  const pages = readdirSync(new URL('docs', site), {recursive: true}).filter(file => file.endsWith('.md'));
  const used = new Set(pages.flatMap(file => [...readFileSync(new URL(`docs/${file}`, site), 'utf8')
    .matchAll(/<ProtocolPlayer name="([\w-]+)"/g)].map(([, name]) => name)));
  assert.deepEqual([...used].sort(), Object.keys(protocols).sort());
});

test('the agent protocol is translated completely', () => {
  const english = readProtocol('mcp', 'en');
  for (const locale of ['ro', 'ru']) {
    const translated = readProtocol('mcp', locale);
    assert.notEqual(translated.title, english.title);
    translated.steps.forEach((step, index) => {
      assert.notEqual(step.text, english.steps[index].text);
      assert.notEqual(step.phase, english.steps[index].phase);
    });
  }
});

test('a person can step through, and all steps are there as text', () => {
  const root = render(jsx(ProtocolPlayer, {name: 'sign'}));
  const {steps} = readProtocol('sign', 'en');
  assert.equal(root.findAll('li').length, steps.length);
  assert.ok(root.text().includes(`Step 1 of ${steps.length}`));
  assert.equal(button(root, 'Back').props.disabled, true);
  for (let index = 1; index < steps.length; index++) root.fire(button(root, 'Next'), 'onClick');
  assert.ok(root.text().includes(`Step ${steps.length} of ${steps.length}`));
  assert.equal(button(root, 'Next').props.disabled, true);
  root.fire(button(root, 'Back'), 'onClick');
  assert.ok(root.text().includes(`Step ${steps.length - 1} of`));
  root.unmount();
});

test('playing moves by itself, stops at the end and starts again from the first step', t => {
  t.mock.timers.enable({apis: ['setTimeout']});
  const root = render(jsx(ProtocolPlayer, {name: 'mcp'}));
  const {steps} = readProtocol('mcp', 'en');
  root.fire(button(root, 'Play'), 'onClick');
  assert.ok(button(root, 'Pause'));
  t.mock.timers.tick(3000);
  assert.ok(root.text().includes('Step 1 of'));
  for (let index = 0; index <= steps.length; index++) t.mock.timers.tick(20_000);
  assert.ok(root.text().includes(`Step ${steps.length} of`));
  root.fire(button(root, 'Play'), 'onClick');
  assert.ok(root.text().includes('Step 1 of'));
  t.mock.timers.tick(20_000);
  root.fire(button(root, 'Next'), 'onClick');
  assert.ok(button(root, 'Play'), 'a manual step pauses');
  root.unmount();
});

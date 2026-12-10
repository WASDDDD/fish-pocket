import test from 'node:test';
import assert from 'node:assert/strict';
import { parseVScreenCommand, vscreenCommand } from '../runtime/vscreen-cli.mjs';
import { withActionCaller } from '../runtime/action-command.mjs';

// The app's catalog, as `VScreenCatalog.swift` builds it: `vscreen` parses against this list and
// nothing else, so a test of the command is a test of whatever the app happens to offer.
const catalog = {
  actions: [
    { name: 'show', does: 'Put HTML on the screen', takes: ['html', 'width', 'height'], needs: ['html'] },
    { name: 'read', does: 'Read the screen', takes: ['selector'] },
    { name: 'inspect', does: 'Measure elements', takes: ['selector', 'styles'], needs: ['selector'] },
    { name: 'click', does: 'Click', takes: ['x', 'y', 'selector'] },
    { name: 'type', does: 'Type', takes: ['text', 'selector', 'enter'], needs: ['text'] },
    { name: 'eval', does: 'Run a script', takes: ['script', 'argument'], needs: ['script'] },
    { name: 'screenshot', does: 'Photograph the screen', takes: ['fullPage'], image: true },
    { name: 'clear', does: 'Empty it' },
  ],
  params: [
    ['html', 'string'], ['width', 'integer'], ['height', 'integer'], ['selector', 'string'],
    ['styles', { type: 'array', items: { type: 'string' } }], ['x', 'integer'], ['y', 'integer'],
    ['text', 'string'], ['enter', 'boolean'], ['script', 'string'],
    ['argument', { type: 'object', additionalProperties: true }], ['fullPage', 'boolean'],
  ].map(([name, type]) => ({ name, schema: typeof type === 'string' ? { type } : type })),
};

const command = vscreenCommand((_name, run) => run, { catalog: () => catalog,
  invoke: (tools, agent, _name, args, signal) => tools.runScreen(agent, args, signal) });
const signal = new AbortController().signal;

test('vscreen reads a command line against the app catalog', () => {
  assert.deepEqual(parseVScreenCommand(['show', '<p>hi</p>', '--width', '393'], catalog).args,
    { action: 'show', html: '<p>hi</p>', width: 393 });
  assert.deepEqual(parseVScreenCommand(['click', '--x', '10', '--y', '20'], catalog).args,
    { action: 'click', x: 10, y: 20 });
  assert.deepEqual(parseVScreenCommand(['click', '--selector', '#go'], catalog).args,
    { action: 'click', selector: '#go' });
  assert.equal(parseVScreenCommand(['screenshot', '--fullPage'], catalog).args.fullPage, true);
  assert.equal(parseVScreenCommand(['screenshot', '--fullPage', 'false'], catalog).args.fullPage, false);
  assert.deepEqual(parseVScreenCommand(['eval', 'return 1', '--argument', '{"a":1}'], catalog).args.argument,
    { a: 1 });
  assert.match(parseVScreenCommand(['help', 'inspect'], catalog).help, /Measure elements/);
  assert.match(parseVScreenCommand(['--help'], catalog).help, /screenshot/);
});

test('vscreen refuses a call the catalog does not describe', () => {
  assert.throws(() => parseVScreenCommand(['show'], catalog), /needs html/);
  assert.throws(() => parseVScreenCommand(['clear', '--html', 'x'], catalog), /Unexpected argument/);
  assert.throws(() => parseVScreenCommand(['click', '10', '20'], catalog), /Unexpected argument/);
  assert.throws(() => parseVScreenCommand(['draw'], catalog), /Unknown vscreen command/);
  assert.throws(() => parseVScreenCommand(['click', '--x', 'nope'], catalog), /needs integer/);
  assert.throws(() => parseVScreenCommand(['screenshot', '--out', ''], catalog), /--out needs a file path/);
});

test('the screen answers the conversation that asked, and saves pictures where it was told', async () => {
  const owner = id => {
    const agent = { id }, agents = new Map([[id, agent]]);
    return { agent, agents, signal, tools: { async runScreen(caller, args) {
      assert.equal(caller, agent);
      await new Promise(resolve => setImmediate(resolve));
      return { content: [{ type: 'text', text: caller.id + ' ' + args.action }] };
    } } };
  };
  const a = owner('a'), b = owner('b');
  const shell = { signal, cwd: '/work', env: new Map([['DSH_SESSION_ID', 'unrelated']]) };
  const run = who => withActionCaller(who, () => command(['read'], shell));
  const results = await Promise.all([run(a), run(b)]);
  assert.deepEqual(results.map(result => result.stdout), ['a read\n', 'b read\n']);
  // A conversation that is gone has no screen to draw on.
  a.agents.delete('a');
  assert.equal((await run(a)).exitCode, 1);
  assert.equal((await command(['read'], shell)).exitCode, 1);

  const ref = { attachmentId: 'shot' };
  const attachments = { imageHostPath: () => undefined,
    readImage: async reference => { assert.equal(reference, ref); return { data: Buffer.from('pixels') }; } };
  const shot = { agent: { id: 'a', ctx: { get: () => attachments } }, signal, agents: new Map() };
  shot.agents.set('a', shot.agent);
  shot.tools = { runScreen: async () => ({ content: [{ type: 'image', attachment: ref }] }) };
  let saved;
  const files = { cwd: '/work', signal, fs: { writeFile: async (file, data) => { saved = [file, data.toString()]; } } };
  const out = await withActionCaller(shot, () => command(['screenshot', '--out', 'screen.jpg'], files));
  assert.match(out.stdout, /\/work\/screen.jpg/);
  assert.deepEqual(saved, ['/work/screen.jpg', 'pixels']);
  // Without --out and without the shell's image slot, a picture has nowhere to go and says so.
  assert.match((await withActionCaller(shot, () => command(['screenshot'], files))).stderr,
    /screenshot --out/);
  shot.tools.runScreen = async () => ({ isError: true, error: { message: 'the screen is empty' } });
  assert.match((await withActionCaller(shot, () => command(['screenshot'], files))).stderr, /the screen is empty/);
});

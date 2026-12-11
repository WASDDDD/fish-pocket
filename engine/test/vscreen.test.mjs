import test from 'node:test';
import assert from 'node:assert/strict';
import { parseVScreenCommand, vscreenCommand } from '../runtime/vscreen-cli.mjs';
import { withActionCaller } from '../runtime/action-command.mjs';

// The app's catalog, as `VScreenActions.swift` builds it: `vscreen` parses against this list and
// nothing else, so a test of the command is a test of whatever the app happens to offer. The first
// half is the screen on this phone (pages and web apps); the second half is a screen on another
// phone running Agent-VScreen, and only that host has apps of its own to launch.
const catalog = {
  actions: [
    { name: 'open', does: 'Open a page or a web app', takes: ['url', 'app'] },
    { name: 'read', does: 'The text and the numbered elements' },
    { name: 'tap', does: 'Tap an element', takes: ['index', 'x', 'y'] },
    { name: 'type', does: 'Type into a field', takes: ['text', 'index'], needs: ['text'] },
    { name: 'scroll', does: 'Scroll the page', takes: ['way', 'pages'] },
    { name: 'keys', does: 'Press a key', takes: ['key'] },
    { name: 'back', does: 'Go back one page' },
    { name: 'home', does: 'Close the page' },
    { name: 'screenshot', does: 'A picture of the screen', image: true },
    { name: 'launch', does: 'Open an app on the screen', takes: ['app', 'reuse'], needs: ['app'] },
    { name: 'act', does: 'Run a sequence of steps', takes: ['steps', 'stop', 'watch'], needs: ['steps'] },
    { name: 'look', does: 'A picture of the screen', takes: ['region'], image: true },
    { name: 'collect', does: 'Page through a list', takes: ['pages'] },
    { name: 'tasks', does: 'The open tasks' },
    { name: 'handoff', does: 'Move an app to or from the user', takes: ['direction'], needs: ['direction'] },
    { name: 'ask', does: 'Ask the user to point', takes: ['text'], needs: ['text'] },
    { name: 'status', does: 'Whether the host is ready' },
    { name: 'codes', does: "The host's error codes" },
  ],
  params: [
    ['url', 'string'], ['index', 'integer'], ['x', 'integer'], ['y', 'integer'],
    ['way', 'string'], ['key', 'string'], ['text', 'string'], ['app', 'string'],
    ['reuse', 'boolean'], ['pages', 'integer'], ['steps', 'string'], ['stop', 'string'],
    ['watch', 'string'], ['region', 'string'], ['direction', 'string'],
  ].map(([name, type]) => ({ name, schema: { type } })),
};

const command = vscreenCommand((_name, run) => run, { catalog: () => catalog,
  invoke: (tools, agent, _name, args, signal) => tools.runScreen(agent, args, signal) });
const signal = new AbortController().signal;

test('vscreen reads a command line against the app catalog', () => {
  // The screen on this phone.
  assert.deepEqual(parseVScreenCommand(['open', '--app', '小红书'], catalog).args,
    { action: 'open', app: '小红书' });
  assert.deepEqual(parseVScreenCommand(['open', '--url', 'https://example.com'], catalog).args,
    { action: 'open', url: 'https://example.com' });
  assert.deepEqual(parseVScreenCommand(['tap', '--index', '3'], catalog).args,
    { action: 'tap', index: 3 });
  assert.deepEqual(parseVScreenCommand(['tap', '--x', '120', '--y', '640'], catalog).args,
    { action: 'tap', x: 120, y: 640 });
  assert.deepEqual(parseVScreenCommand(['type', '蓝牙耳机'], catalog).args,
    { action: 'type', text: '蓝牙耳机' });
  assert.deepEqual(parseVScreenCommand(['scroll', '--way', 'down', '--pages', '2'], catalog).args,
    { action: 'scroll', way: 'down', pages: 2 });
  assert.deepEqual(parseVScreenCommand(['keys', '--key', 'enter'], catalog).args,
    { action: 'keys', key: 'enter' });
  assert.deepEqual(parseVScreenCommand(['read'], catalog).args, { action: 'read' });
  // The screen on another phone.
  assert.deepEqual(parseVScreenCommand(['launch', '设置'], catalog).args,
    { action: 'launch', app: '设置' });
  assert.deepEqual(parseVScreenCommand(['act', 'tap #3; key enter', '--stop', 'text:到货'], catalog).args,
    { action: 'act', steps: 'tap #3; key enter', stop: 'text:到货' });
  assert.deepEqual(parseVScreenCommand(['look', '--region', '0,0,540,1200'], catalog).args,
    { action: 'look', region: '0,0,540,1200' });
  assert.deepEqual(parseVScreenCommand(['collect', '--pages', '3'], catalog).args,
    { action: 'collect', pages: 3 });
  assert.deepEqual(parseVScreenCommand(['handoff', 'out'], catalog).args,
    { action: 'handoff', direction: 'out' });
  assert.match(parseVScreenCommand(['help', 'act'], catalog).help, /sequence of steps/);
  assert.match(parseVScreenCommand(['--help'], catalog).help, /screenshot/);
});

test('vscreen refuses a call the catalog does not describe', () => {
  assert.throws(() => parseVScreenCommand(['launch'], catalog), /needs app/);
  assert.throws(() => parseVScreenCommand(['type'], catalog), /needs text/);
  assert.throws(() => parseVScreenCommand(['tasks', '--app', 'x'], catalog), /Unexpected argument/);
  assert.throws(() => parseVScreenCommand(['launch', '设置', '--steps', 'x'], catalog), /Unexpected argument/);
  assert.throws(() => parseVScreenCommand(['collect', '--pages', '2.5'], catalog), /needs integer/);
  assert.throws(() => parseVScreenCommand(['frobnicate'], catalog), /Unknown vscreen command/);
  assert.throws(() => parseVScreenCommand(['look', '--out', ''], catalog), /--out needs a file path/);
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
  // A conversation that is gone has no screen to drive.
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
  // Without --out and without the shell's image slot, a picture has nowhere to go and says so,
  // naming the action that takes one.
  assert.match((await withActionCaller(shot, () => command(['screenshot'], files))).stderr,
    /screenshot --out/);
  shot.tools.runScreen = async () => ({ isError: true, error: { message: 'the screen is not open' } });
  assert.match((await withActionCaller(shot, () => command(['screenshot'], files))).stderr, /the screen is not open/);
});

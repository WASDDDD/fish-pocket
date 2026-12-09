// The mainland edition's hold on DS Bot's tools (plugins/ios-host/fish-pocket-gate.mjs): creating a
// Bot or a group, and setting its name, other texts or photo, need the Fish Pocket account, and they
// pass the service's checks first, as on the app's screens.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { Context } from '@deepseek-ai/cordis';
import { createScope } from '@deepseek-ai/dsh-scope';
import { SystemPrompt } from '@deepseek-ai/dsh-system-prompt';
import ToolsService, { defineTool } from '@deepseek-ai/dsh-tools';
import * as nativeExecutor from '@deepseek-ai/dsh-tool-executor-native';
import { Session } from '@deepseek-ai/dsh-session';
import {
  check, gateApplies, gatedPart, installFishPocketGate, nameRefusal, photoBytes,
  PHOTO_REFUSAL, SIGN_IN_REFUSAL, textRefusal,
} from '../plugins/ios-host/fish-pocket-gate.mjs';

const ORIGIN = 'https://fish.example';
const KEY = 'fpk_test';
const PNG = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==', 'base64');

/** A service answering each path with `answers[path]` (an object, or a status number), recording the calls. */
function service(answers = {}) {
  const calls = [];
  const fetcher = async (url, init) => {
    const where = new URL(url).pathname;
    calls.push({ where, headers: init.headers, body: JSON.parse(init.body) });
    const answer = answers[where] ?? { ok: true };
    if (answer instanceof Error) throw answer;
    if (typeof answer === 'number') return new Response('{}', { status: answer });
    return Response.json(answer);
  };
  return { fetcher, calls };
}

const run = (toolName, args, extra = {}) => check({ toolName, args, key: KEY, origin: ORIGIN, bundle: 'com.wsw.dsh-ios', toJpeg: async (bytes) => bytes, ...extra });

test('applies in the mainland edition with the service, and only there', () => {
  assert.equal(gateApplies({ FISH_POCKET_API_URL: ORIGIN, FISH_POCKET_EDITION: 'cn' }), true);
  assert.equal(gateApplies({ FISH_POCKET_API_URL: ORIGIN }), true, 'a build naming no edition is the mainland one');
  assert.equal(gateApplies({ FISH_POCKET_API_URL: ORIGIN, FISH_POCKET_EDITION: 'global' }), false);
  assert.equal(gateApplies({ FISH_POCKET_EDITION: 'cn' }), false, 'no service, no account to ask for');
});

test('looks at creating, and at changing a name, another text or a photo', () => {
  assert.deepEqual(gatedPart('create_bot', { name: ' 小测 ', role: 'r', instructions: ' i ', brief: 'b', model: 'm' }), {
    kind: 'bot', scene: 'agent_create_bot', name: '小测', photo: '',
    texts: [{ kind: 'bot_role', text: 'r' }, { kind: 'bot_instructions', text: 'i' }, { kind: 'bot_brief', text: 'b' }],
  });
  assert.deepEqual(gatedPart('create_group', { members: ['A'] }), { kind: 'group', scene: 'agent_create_group', name: '', photo: '', texts: [] });
  assert.deepEqual(gatedPart('update_bot', { avatar: '/tmp/a.png' }), { kind: 'bot', scene: 'agent_update_bot', name: '', photo: '/tmp/a.png', texts: [] });
  assert.deepEqual(gatedPart('update_bot', { role: 'Editor' }).texts, [{ kind: 'bot_role', text: 'Editor' }]);
  assert.deepEqual(gatedPart('update_group', { notice: 'hi', add_members: ['B'] }).texts, [{ kind: 'group_notice', text: 'hi' }]);
  assert.equal(gatedPart('update_bot', { instructions: '', model: 'm' }), undefined, 'clearing a text needs nothing');
  assert.equal(gatedPart('update_bot', { avatar: '' }), undefined, 'taking the photo away needs nothing');
  assert.equal(gatedPart('update_group', { name: '', add_members: ['B'] }), undefined, 'named after its members again');
  assert.equal(gatedPart('update_bot', { brief: 'x' }), undefined, 'a brief is only for a new Bot');
  assert.equal(gatedPart('send_message', { name: 'x' }), undefined);
});

test('signed out: refused before anything is asked', async () => {
  const { fetcher, calls } = service();
  for (const [tool, args] of [['create_bot', { name: '小测' }], ['create_group', { members: ['A'] }], ['update_bot', { name: '新名字' }], ['update_group', { avatar: 'data:image/png;base64,AAAA' }]]) {
    await assert.rejects(run(tool, args, { key: undefined, fetcher }), { message: SIGN_IN_REFUSAL });
  }
  await assert.rejects(run('update_bot', { role: 'Editor' }, { key: undefined, fetcher }), { message: SIGN_IN_REFUSAL });
  assert.equal(calls.length, 0);
  await run('update_bot', { model: 'other/model' }, { key: undefined, fetcher });
});

test('signed in: the name and the texts go in one call, and a text turned down stops it and is named', async () => {
  const { fetcher, calls } = service({ '/v1/texts/check': { ok: false, refused: ['bot_instructions'] } });
  await assert.rejects(run('update_bot', { instructions: '坏说明' }, { fetcher }), { message: textRefusal('bot_instructions') });
  assert.deepEqual(calls.map((c) => [c.where, c.body]), [['/v1/texts/check', { scene: 'agent_update_bot', items: [{ kind: 'bot_instructions', text: '坏说明' }] }]]);
  assert.equal(calls[0].headers.authorization, `Bearer ${KEY}`);
  // An older service answers a plain no for the whole call.
  const older = service({ '/v1/texts/check': { ok: false } });
  await assert.rejects(run('create_group', { members: ['A'], notice: '坏公告' }, { fetcher: older.fetcher }), { message: textRefusal('group_notice') });

  // Only the one turned down: the name and the other texts pass, all asked at once.
  const picky = service({ '/v1/texts/check': { ok: false, refused: ['bot_brief'] } });
  await assert.rejects(run('create_bot', { name: '小测', role: '研究员', instructions: '查资料', brief: '坏的第一件事' }, { fetcher: picky.fetcher }), { message: textRefusal('bot_brief') });
  assert.equal(picky.calls.length, 1, 'one call for the name and every text');
  assert.deepEqual(picky.calls[0].body.items.map((item) => item.kind), ['bot', 'bot_role', 'bot_instructions', 'bot_brief']);
});

test('signed in: a name the service turns down stops the call', async () => {
  const { fetcher, calls } = service({ '/v1/texts/check': { ok: false, refused: ['bot', 'bot_role'] } });
  await assert.rejects(run('create_bot', { name: '坏名字', role: '坏角色' }, { fetcher }), { message: nameRefusal('坏名字') });
  assert.deepEqual(calls[0].body, { scene: 'agent_create_bot', items: [{ kind: 'bot', text: '坏名字' }, { kind: 'bot_role', text: '坏角色' }] });
  assert.equal(calls[0].headers.authorization, `Bearer ${KEY}`);
  assert.equal(calls[0].headers['x-client-bundle'], 'com.wsw.dsh-ios');
  const older = service({ '/v1/texts/check': { ok: false } });
  await assert.rejects(run('update_group', { name: '坏名字' }, { fetcher: older.fetcher }), { message: nameRefusal('坏名字') });
  assert.deepEqual(older.calls[0].body, { scene: 'agent_update_group', items: [{ kind: 'group', text: '坏名字' }] });
});

test('anything but a plain no lets the call through', async () => {
  for (const answer of [{ ok: true }, { ok: true, refused: [] }, {}, 503, 401, 400, new Error('offline')]) {
    const { fetcher } = service({ '/v1/texts/check': answer, '/v1/avatars/check': answer });
    await run('create_bot', { name: '小测', avatar: `data:image/png;base64,${PNG.toString('base64')}` }, { fetcher });
  }
  const { fetcher, calls } = service();
  await run('create_group', { members: ['A'] }, { fetcher });
  assert.equal(calls.length, 0, 'a group named after its members has no name to check');
});

test('a photo is checked as a JPEG, and one turned down stops the call', async () => {
  const { fetcher, calls } = service({ '/v1/avatars/check': { ok: false } });
  const jpeg = Buffer.from([0xff, 0xd8, 0xff, 0xe0, 1, 2, 3]);
  await assert.rejects(run('update_bot', { avatar: `data:image/png;base64,${PNG.toString('base64')}` }, { fetcher, toJpeg: async () => jpeg }), { message: PHOTO_REFUSAL });
  assert.equal(calls.length, 1, 'no name to check');
  assert.deepEqual(calls[0].body, { kind: 'bot', image: jpeg.toString('base64'), scene: 'agent_update_bot' });
});

test('a photo that cannot be turned into a JPEG goes as it is when the service reads it, else is left to DS Bot', async () => {
  const failing = async () => { throw new Error('no addon'); };
  const { fetcher, calls } = service();
  await run('update_group', { avatar: `data:image/png;base64,${PNG.toString('base64')}` }, { fetcher, toJpeg: failing });
  assert.equal(calls[0].body.image, PNG.toString('base64'));
  const gif = Buffer.from('GIF89a\x01\x00\x01\x00', 'latin1');
  await run('update_group', { avatar: `data:image/gif;base64,${gif.toString('base64')}` }, { fetcher, toJpeg: failing });
  assert.equal(calls.length, 1);
});

test('reads a photo the way DS Bot does: a data URL, or a path from the Session folder', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'fp-gate-'));
  try {
    fs.writeFileSync(path.join(dir, 'face.png'), PNG);
    assert.deepEqual(await photoBytes('face.png', dir), PNG);
    assert.deepEqual(await photoBytes(path.join(dir, 'face.png'), '/elsewhere'), PNG);
    assert.deepEqual(await photoBytes(`data:image/png;base64,${PNG.toString('base64')}`), PNG);
    assert.equal(await photoBytes('missing.png', dir), undefined);
    assert.equal(await photoBytes('https://example.com/a.png', dir), undefined);
    assert.equal(await photoBytes('data:image/png,notbase64', dir), undefined);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('a real photo is shrunk to a JPEG by the sharp stand-in', async (t) => {
  if (!fs.existsSync(new URL('../../vendor/image/dsh_image.node', import.meta.url))) return t.skip('no dsh_image addon on this host');
  const { fetcher, calls } = service();
  await check({ toolName: 'update_bot', args: { avatar: `data:image/png;base64,${PNG.toString('base64')}` }, key: KEY, origin: ORIGIN, fetcher });
  const sent = Buffer.from(calls[0].body.image, 'base64');
  assert.deepEqual([...sent.subarray(0, 3)], [0xff, 0xd8, 0xff]);
});

test('installed, it stands in front of the four tools and lets the rest run', async () => {
  const handlers = [];
  let key;
  const ctx = {
    on: (event, handler) => { assert.equal(event, 'tools/execute'); handlers.push(handler); },
    get: (name) => (name === 'credentials' ? { resolve: async () => (key ? { value: key } : undefined) } : undefined),
  };
  const env = { FISH_POCKET_API_URL: ORIGIN, FISH_POCKET_EDITION: 'cn' };
  installFishPocketGate(ctx, env);
  assert.equal(handlers.length, 1);
  const [handler] = handlers;
  const agent = { session: { header: { cwd: os.tmpdir() } } };
  const ran = [];
  const next = async () => { ran.push(true); return 'done'; };

  assert.equal(await handler({ name: 'bash', agent, arguments: {} }, next), 'done');
  await assert.rejects(handler({ name: 'create_bot', agent, arguments: JSON.stringify({ name: '小测' }) }, next), { message: SIGN_IN_REFUSAL });
  assert.equal(ran.length, 1, 'the refused call never ran');

  const original = globalThis.fetch;
  globalThis.fetch = service().fetcher;
  try {
    key = KEY;
    assert.equal(await handler({ name: 'create_bot', agent, arguments: { name: '小测' } }, next), 'done');
  } finally {
    globalThis.fetch = original;
  }

  const off = [];
  installFishPocketGate({ on: (...args) => off.push(args) }, { ...env, FISH_POCKET_EDITION: 'global' });
  assert.equal(off.length, 0, 'the other edition is not held up');
});

test('through DSH\'s tool pipeline, a refused create_bot never runs and the model reads why', async (t) => {
  const ctx = new Context();
  await ctx.plugin(SystemPrompt, {});
  await ctx.plugin(ToolsService, {});
  await ctx.plugin(nativeExecutor);
  let key;
  ctx.provide('agents');
  ctx.provide('credentials');
  ctx.set('agents', { get: () => undefined });
  ctx.set('credentials', { resolve: async () => (key ? { value: key } : undefined) });
  const tools = ctx.get('tools');
  const created = [];
  tools.register(defineTool({
    name: 'create_bot', description: 'Create a Bot.', parameters: { name: { type: 'string', required: true } },
    output: { schema: { type: 'json' }, render: (_args, value) => [{ type: 'text', text: value }] },
    execute: async ({ name }) => { created.push(name); return `Created ${name}.`; },
  }));
  installFishPocketGate(ctx, { FISH_POCKET_API_URL: ORIGIN, FISH_POCKET_EDITION: 'cn' });
  const modelSelection = { provider: 'local', model: 'fixture' };
  const agent = { id: 'main-bot', session: Session.create('main-bot'), model: { current: () => modelSelection } };
  const scope = createScope(ctx, agent);
  agent.ctx = scope.ctx;
  t.after(() => scope.rawDispose());
  const signal = new AbortController().signal;
  const call = async (args) => {
    const toolSet = await tools.resolve({ agent, modelSelection, signal });
    try {
      const batch = await tools.execute({ agent, signal, toolSet, calls: [{ type: 'tool-call', id: 'c1', name: 'create_bot', arguments: JSON.stringify(args) }] });
      return batch.results[0].result;
    } finally {
      toolSet.dispose();
    }
  };

  const refused = await call({ name: '小测' });
  assert.equal(refused.isError, true);
  assert.match(JSON.stringify(refused.content), /Fish Pocket account/);
  assert.deepEqual(created, []);

  key = KEY;
  const original = globalThis.fetch;
  try {
    globalThis.fetch = service({ '/v1/texts/check': { ok: false, refused: ['bot'] } }).fetcher;
    const turnedDown = await call({ name: '坏名字' });
    assert.equal(turnedDown.isError, true);
    assert.match(JSON.stringify(turnedDown.content), /did not pass Fish Pocket/);
    globalThis.fetch = service().fetcher;
    const ok = await call({ name: '小测' });
    assert.equal(ok.isError, false);
  } finally {
    globalThis.fetch = original;
  }
  assert.deepEqual(created, ['小测']);
});

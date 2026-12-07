import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { registerHooks } from 'node:module';
import { pathToFileURL } from 'node:url';
import { installModuleRedirects } from '../runtime/module-redirects.mjs';
import { AI_LABEL, adaptersStandIn, labelAdapters, labelled, unlabelled } from '../runtime/im-ai-label.mjs';

const IM_FILE = new URL('../node_modules/ds-bot/src/host/im/index.js', import.meta.url);

/** A platform adapter that records what it is asked to send, and hands back what `sent` makes of it. */
function fakeAdapter({ sent = (job) => ({ messageId: 'm1', parts: [{ ids: ['m1'], text: job.text }] }) } = {}) {
  const calls = [];
  const adapter = {
    id: 'fake',
    quote: true,
    async check() { return { account: { id: '1' } }; },
    connect(fields, env, handlers) {
      adapter.handlers = handlers;
      return {
        send: async (chat, job) => { calls.push(job); return sent(job); },
        sendImage: async (chat, image) => { calls.push({ image }); return { messageId: 'i1' }; },
        typing: async () => {},
        stop: () => 'stopped',
      };
    },
  };
  return { adapter, calls };
}

test('the label goes on a line of its own at the end, once, and comes off again', () => {
  assert.equal(labelled('明天见'), `明天见\n\n${AI_LABEL}`);
  assert.equal(labelled('明天见\n\n'), `明天见\n\n${AI_LABEL}`);
  assert.equal(labelled(labelled('明天见')), labelled('明天见'));
  assert.equal(labelled(''), '');
  assert.equal(labelled('  \n'), '  \n');
  assert.equal(unlabelled(labelled('明天见')), '明天见');
  assert.equal(unlabelled(AI_LABEL), '');
  assert.equal(unlabelled('明天见'), '明天见');
  assert.equal(unlabelled(undefined), undefined);
});

test("a Bot's reply is labelled; notices, cards, pictures and files are not", async () => {
  const { adapter, calls } = fakeAdapter();
  const { fake } = labelAdapters({ fake: adapter });
  const handle = fake.connect({}, {}, { onMessage: () => {} });
  const chat = { key: 'c1', kind: 'direct', title: '' };
  // sendReply queues { chat, text }; sendText, sendTo and sendCard add buttons and after.
  await handle.send(chat, { chat, text: '**大肥鱼**: 好的' });
  await handle.send(chat, { chat, text: '已停下。', buttons: undefined, after: undefined });
  await handle.send(chat, { chat, text: '大肥鱼 问你：\n1. 是', buttons: [], after: () => {}, onDrop: () => {} });
  await handle.sendImage(chat, { data: Buffer.from('x') });
  assert.equal(calls[0].text, `**大肥鱼**: 好的\n\n${AI_LABEL}`);
  assert.equal(calls[1].text, '已停下。');
  assert.equal(calls[2].text, '大肥鱼 问你：\n1. 是');
  assert.deepEqual(calls[3], { image: { data: Buffer.from('x') } });
});

test('what DS Bot keeps of a sent reply, and of a quoted one, has no label', async () => {
  const { adapter } = fakeAdapter();
  const received = [];
  const { fake } = labelAdapters({ fake: adapter });
  const handle = fake.connect({}, {}, { onMessage: (msg) => received.push(msg), onStatus: () => 'status' });
  const job = { chat: { key: 'c1' }, text: '长回复' };
  const sent = await handle.send(job.chat, job);
  assert.equal(job.text, '长回复', 'the queued job keeps its text');
  assert.deepEqual(sent.parts, [{ ids: ['m1'], text: '长回复' }]);
  // WeChat hands back the quoted message's text as the user sees it.
  adapter.handlers.onMessage({ text: '这个呢', quote: { ids: ['x'], text: labelled('长回复') } });
  adapter.handlers.onMessage({ text: '没引用' });
  assert.equal(received[0].quote.text, '长回复');
  assert.equal(received[0].text, '这个呢');
  assert.deepEqual(received[1], { text: '没引用' });
  assert.equal(adapter.handlers.onStatus(), 'status');
});

test('a failed send hands back the delivered parts without the label, and a retry sends the same copy', async () => {
  let fail = true;
  const { adapter, calls } = fakeAdapter({
    sent: (job) => {
      if (fail) throw Object.assign(new Error('refused'), { permanent: true, parts: [{ ids: ['p1'], text: job.text }] });
      return { messageId: 'm2' };
    },
  });
  const { fake } = labelAdapters({ fake: adapter });
  const handle = fake.connect({}, {}, { onMessage: () => {} });
  const job = { chat: { key: 'c1' }, text: '第一段' };
  await assert.rejects(handle.send(job.chat, job), (error) => {
    assert.equal(error.permanent, true);
    assert.deepEqual(error.parts, [{ ids: ['p1'], text: '第一段' }]);
    return true;
  });
  fail = false;
  assert.deepEqual(await handle.send(job.chat, job), { messageId: 'm2' });
  assert.equal(calls[0], calls[1], 'QQ resumes a cut reply by the job it was given');
  assert.equal(calls[1].text, labelled('第一段'));
});

test('an adapter keeps everything else it has', async () => {
  const { adapter } = fakeAdapter();
  const { fake } = labelAdapters({ fake: adapter });
  assert.equal(fake.id, 'fake');
  assert.equal(fake.quote, true);
  assert.deepEqual(await fake.check(), { account: { id: '1' } });
  const handle = fake.connect({}, {}, { onMessage: () => {} });
  assert.equal(typeof handle.typing, 'function');
  assert.equal(handle.stop(), 'stopped');
});

test("only DS Bot's IM module, and only in the mainland edition, gets the stand-in", () => {
  const parent = 'file:///app/nodejs-project/node_modules/ds-bot/src/host/im/index.js';
  const url = 'file:///app/nodejs-project/node_modules/ds-bot/src/host/im/platforms/index.js';
  const standIn = adaptersStandIn('./platforms/index.js', parent, url, 'cn');
  assert.match(standIn, /^data:text\/javascript,/);
  assert.ok(decodeURIComponent(standIn).includes(JSON.stringify(url)));
  assert.equal(adaptersStandIn('./platforms/index.js', parent, url, 'global'), undefined);
  assert.equal(adaptersStandIn('./platforms/index.js', parent, url, undefined), undefined);
  assert.equal(adaptersStandIn('./platforms/media.js', parent, url, 'cn'), undefined);
  assert.equal(adaptersStandIn('./platforms/index.js', 'file:///x/ds-bot/src/host/other.js', url, 'cn'), undefined);
  assert.equal(adaptersStandIn('./platforms/index.js', undefined, url, 'cn'), undefined);
  // A profile's own copy, and a parent loaded with a query, are the same module.
  assert.ok(adaptersStandIn('./platforms/index.js', 'file:///p/node_modules/ds-bot/src/host/im/index.js?v=2', url, 'cn'));
});

/** A folder laid out like ds-bot, whose IM module passes its adapters on. */
function fakeDsBot() {
  const im = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-ios-im-')), 'node_modules', 'ds-bot', 'src', 'host', 'im');
  fs.mkdirSync(path.join(im, 'platforms'), { recursive: true });
  fs.writeFileSync(path.join(im, 'index.js'), "export { adapters } from './platforms/index.js'\n");
  fs.writeFileSync(path.join(im, 'platforms', 'index.js'),
    'export const adapters = { telegram: { id: \'telegram\', connect: () => ({ send: async (chat, { text }) => ({ text }) }) } }\n');
  return pathToFileURL(path.join(im, 'index.js')).href;
}

test("the engine's module hooks put the stand-in in, in the mainland edition only", async (t) => {
  const edition = process.env.FISH_POCKET_EDITION;
  t.after(() => {
    if (edition === undefined) delete process.env.FISH_POCKET_EDITION;
    else process.env.FISH_POCKET_EDITION = edition;
  });
  installModuleRedirects();
  const reply = async (adapters) => (await adapters.telegram.connect({}, {}, {}).send({ key: 'c' }, { text: '你好' })).text;
  process.env.FISH_POCKET_EDITION = 'cn';
  assert.equal(await reply((await import(fakeDsBot())).adapters), labelled('你好'));
  process.env.FISH_POCKET_EDITION = 'global';
  assert.equal(await reply((await import(fakeDsBot())).adapters), '你好');
});

test("the pinned ds-bot's IM module loads with the stand-in", async (t) => {
  const edition = process.env.FISH_POCKET_EDITION;
  t.after(() => {
    if (edition === undefined) delete process.env.FISH_POCKET_EDITION;
    else process.env.FISH_POCKET_EDITION = edition;
  });
  installModuleRedirects();
  // Hooks registered later run first: this one sees what the engine's hook makes of the import.
  let standIn;
  registerHooks({
    resolve(specifier, context, nextResolve) {
      const resolved = nextResolve(specifier, context);
      if (specifier === './platforms/index.js' && context.parentURL === IM_FILE.href) standIn = resolved.url;
      return resolved;
    },
  });
  process.env.FISH_POCKET_EDITION = 'cn';
  const im = await import(IM_FILE.href);
  assert.equal(typeof im.install, 'function');
  assert.match(standIn ?? '', /^data:text\/javascript,/);
  const { adapters } = await import(standIn);
  const { adapters: shipped } = await import(new URL('platforms/index.js', IM_FILE).href);
  assert.deepEqual(Object.keys(adapters), Object.keys(shipped));
  assert.equal(adapters.weixin.quote, true);
  assert.equal(adapters.weixin.loginStart, shipped.weixin.loginStart);
  assert.notEqual(adapters.telegram.connect, shipped.telegram.connect);
});

// The stand-in tells a reply from a notice by how ds-bot queues them. When this fails
// after a ds-bot update, see how its IM module queues messages now and bring
// runtime/im-ai-label.mjs up to date: replies must still be labelled, notices not.
test('the pinned ds-bot still queues replies and notices the way the label tells them apart', () => {
  const source = fs.readFileSync(IM_FILE, 'utf8');
  for (const line of [
    "import { adapters } from './platforms/index.js'",
    // sendReply: a Bot's reply, and a group member's line, as { chat, text }.
    'enqueue(conn, chatKey, { chat: where, text: `${prefix}${body}` })',
    'enqueue(before, chatKey, { chat: where, text: `${prefix}${body}` })',
    'enqueue(liveConn, chatKey, { chat: where, text: fullText })',
    // Notices and cards.
    'const sendText = (conn, chat, body, buttons, after) => enqueueAfterStage(conn, chat.key, { chat, text: body, buttons, after })',
    'const sendTo = (conn, chatKey, chat, body, buttons, after) => enqueueAfterStage(conn, chatKey, { chat, text: body, buttons, after })',
    'buttons,\n        after: (sent) => markCard(',
    'sent = await runner.handle.send(job.chat, job)',
  ]) assert.ok(source.includes(line), `ds-bot's IM module changed: ${line.split('\n')[0]}`);
  // The places above, plus the queue's own two, the pictures and files of a reply, and a retry.
  assert.equal(source.match(/\benqueue(?:AfterStage)?\(/g).length, 11, "ds-bot's IM module queues messages in a new place");
});

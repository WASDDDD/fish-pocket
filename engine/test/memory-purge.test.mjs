import assert from 'node:assert/strict';
import { appendFile, mkdir, mkdtemp, readFile, readdir, rm, writeFile } from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { archivePattern, dropJournalRows, purgeMemory, safeId, withoutScope } from '../plugins/ios-host/memory-purge.mjs';

const engine = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const dsBot = path.join(engine, 'node_modules', 'ds-bot');

const row = (scope, extra = {}) => JSON.stringify({ id: `${scope}-${Math.random()}`, time: new Date().toISOString(), op: 'add', scope, after: `- about ${scope}`, ...extra });

async function memory() {
  const root = await mkdtemp(path.join(os.tmpdir(), 'memory-purge-'));
  const archive = path.join(root, 'archive');
  await mkdir(path.join(archive, 'bot-a-2026-12-08T01-02-03-004Z'), { recursive: true });
  await writeFile(path.join(archive, 'bot-a-2026-12-08T01-02-03-004Z', 'MEMORY.md'), '- likes tea\n');
  // A private Bot's own change log goes with its folder.
  await writeFile(path.join(archive, 'bot-a-2026-12-08T01-02-03-004Z', 'journal.jsonl'), `${row('bot:bot-a')}\n`);
  await mkdir(path.join(archive, 'bot-a-b-2026-12-08T01-02-03-004Z'), { recursive: true });
  await mkdir(path.join(archive, 'group-room-1-2026-12-08T01-02-03-004Z'), { recursive: true });
  await mkdir(path.join(root, 'bots', 'bot-c'), { recursive: true });
  const lines = [
    row('bot:bot-a'), row('team', { actor: 'bot-a' }), row('bot:bot-a-b'), row('group:room-1'), row('bot:bot-a'),
    JSON.stringify({ id: 'x', time: 't', op: 'archive', scope: 'bot:bot-a', to: 'archive/bot-a-2026-12-08T01-02-03-004Z' }),
    'not json but mentions bot:bot-a',
  ];
  await writeFile(path.join(root, 'journal.jsonl'), `${lines.join('\n')}\n`);
  return root;
}

const scopes = async (root) => (await readFile(path.join(root, 'journal.jsonl'), 'utf8')).split('\n').filter(Boolean)
  .map((line) => { try { return JSON.parse(line).scope; } catch { return line; } });

test('a deleted Bot: its archive folder and its rows go, nothing of others', async () => {
  const root = await memory();
  try {
    assert.deepEqual(await purgeMemory(root, 'bot', 'bot-a'), { archives: 1, rows: 3 });
    assert.deepEqual((await readdir(path.join(root, 'archive'))).sort(), ['bot-a-b-2026-12-08T01-02-03-004Z', 'group-room-1-2026-12-08T01-02-03-004Z']);
    // The team's rows stay even when the deleted Bot wrote them; a line that does not parse stays too.
    assert.deepEqual(await scopes(root), ['team', 'bot:bot-a-b', 'group:room-1', 'not json but mentions bot:bot-a']);
    assert.deepEqual(await purgeMemory(root, 'bot', 'bot-a'), { archives: 0, rows: 0 });
  } finally {
    await rm(root, { recursive: true, force: true });
  }
});

test('a deleted group chat: its archive folder and its rows', async () => {
  const root = await memory();
  try {
    assert.deepEqual(await purgeMemory(root, 'group', 'room-1'), { archives: 1, rows: 1 });
    assert.ok(!(await readdir(path.join(root, 'archive'))).some((name) => name.startsWith('group-')));
    assert.ok(!(await scopes(root)).includes('group:room-1'));
  } finally {
    await rm(root, { recursive: true, force: true });
  }
});

test('one whose memory is still in place is refused', async () => {
  const root = await memory();
  try {
    const before = await readFile(path.join(root, 'journal.jsonl'), 'utf8');
    assert.equal((await purgeMemory(root, 'bot', 'bot-c')).error.kind, 'conflict');
    assert.equal(await readFile(path.join(root, 'journal.jsonl'), 'utf8'), before);
  } finally {
    await rm(root, { recursive: true, force: true });
  }
});

test('no memory at all is nothing to do', async () => {
  const root = await mkdtemp(path.join(os.tmpdir(), 'memory-purge-'));
  try {
    assert.deepEqual(await purgeMemory(root, 'bot', 'gone'), { archives: 0, rows: 0 });
  } finally {
    await rm(root, { recursive: true, force: true });
  }
});

test('a row appended while the log is rewritten is kept, one of the purged scope is not', async () => {
  const root = await memory();
  const file = path.join(root, 'journal.jsonl');
  try {
    const removed = await dropJournalRows(file, 'bot:bot-a', {
      beforeReplace: async () => {
        await appendFile(file, `${row('bot:bot-z')}\n${row('bot:bot-a')}\n`);
      },
    });
    assert.equal(removed, 4);
    assert.deepEqual(await scopes(root), ['team', 'bot:bot-a-b', 'group:room-1', 'not json but mentions bot:bot-a', 'bot:bot-z']);
    assert.ok(!(await readdir(root)).some((name) => name.includes('.purge-')));
  } finally {
    await rm(root, { recursive: true, force: true });
  }
});

test('archive names match only the one asked for', () => {
  assert.ok(archivePattern('bot', 'bot-a').test('bot-a-2026-12-08T01-02-03-004Z'));
  assert.ok(!archivePattern('bot', 'bot-a').test('bot-a-b-2026-12-08T01-02-03-004Z'));
  assert.ok(!archivePattern('bot', 'room-1').test('group-room-1-2026-12-08T01-02-03-004Z'));
  assert.ok(archivePattern('group', 'room-1').test('group-room-1-2026-12-08T01-02-03-004Z'));
  assert.equal(safeId('a b'), safeId('a b'));
  assert.match(safeId('a b'), /^[0-9a-f]{32}$/);
  assert.deepEqual(withoutScope('', 'bot:x'), { text: '', dropped: 0 });
});

// What the purge relies on in DS Bot. When an upgrade changes one of these, read the new
// memory.js before changing the test: the folder names, the scopes, the home, or how the log is read.
test('DS Bot still keeps deleted memory the way the purge expects', async () => {
  const memoryJs = await readFile(path.join(dsBot, 'src', 'host', 'memory.js'), 'utf8');
  for (const line of [
    "const root = join(home, 'memory')",
    "const journalPath = join(root, 'journal.jsonl')",
    "const safeId = id => (/^[\\w-]{1,128}$/.test(id) ? id : createHash('sha256').update(String(id)).digest('hex').slice(0, 32))",
    "const dirOf = scope => (scope.kind === 'team' ? join(root, 'team') : scope.kind === 'group' ? join(root, 'groups', safeId(scope.roomId)) : join(root, 'bots', safeId(scope.botId)))",
    "const scopeKey = scope => (scope.kind === 'team' ? 'team' : scope.kind === 'group' ? `group:${scope.roomId}` : `bot:${scope.botId}`)",
    "const name = `${safeId(botId)}-${new Date().toISOString().replace(/[:.]/g, '-')}`",
    "const name = `group-${safeId(room.id)}-${new Date().toISOString().replace(/[:.]/g, '-')}`",
    "await rename(dir, join(root, 'archive', name))",
    // A log on a new inode is read anew, not from an offset kept for the old one.
    'const sameFile = prev !== undefined && prev.ino === stat.ino && size >= prev.offset',
  ]) assert.ok(memoryJs.includes(line), `ds-bot memory.js no longer has: ${line}`);
  const indexJs = await readFile(path.join(dsBot, 'index.js'), 'utf8');
  assert.ok(indexJs.includes("const home = config.home ?? join(dshHome, 'bot')"));
  const patch = await readFile(path.join(engine, 'ios.patch.yml'), 'utf8');
  assert.ok(!/^\s+home:/m.test(patch), 'ios.patch.yml moves DS Bot home: memoryRoot() must follow it');
  // deleteBot and deleteRoom wait for the archive before they answer.
  const roster = await readFile(path.join(dsBot, 'src', 'host', 'roster.js'), 'utf8');
  assert.ok(roster.includes('const archivePath = await archived'));
  assert.match(roster, /delete state\.rooms\[id\][\s\S]{0,200}await archived/);
});

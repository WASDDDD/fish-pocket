// The memory a deleted Bot or group chat leaves behind, removed for good. DS Bot keeps it when
// it deletes one (ds-bot src/host/memory.js, archiveBotMemory / archiveGroupMemory): the
// memory folder moves whole to `memory/archive/`, and the change log `memory/journal.jsonl`
// keeps every row of that scope, each with the line it replaced. The app's permanent deletion
// of a Bot or a group chat removes both, after DS Bot is done with it.
//
//   POST /api/ios-host/memory-purge  { kind: "bot" | "group", id }  → { archives, rows }
//
// The archive folder is `<safeId(id)>-<ISO time>` for a Bot and `group-<safeId(id)>-<ISO time>`
// for a group chat; a private Bot's own change log is inside it. The rows are those whose
// `scope` is `bot:<id>` or `group:<id>`, the archive row DS Bot writes last included. What
// other Bots or the team keep is not touched: a group's memory stays with the group when a
// member is deleted, and the team's memory with the team.
//
// DS Bot reads the change log by inode and time, never by an offset kept across a rewrite
// (readTail starts over on a new inode), so the log is written whole to a new file that
// replaces it. Its writer appends by path and is not ours to wait for: a row appended to the
// old file between reading it and replacing it is copied after.
import { createHash } from 'node:crypto';
import { open, readdir, rename, rm, stat, appendFile } from 'node:fs/promises';
import path from 'node:path';

export const ROUTE = '/api/ios-host/memory-purge';

const json = (value, status = 200) =>
  new Response(JSON.stringify(value), { status, headers: { 'content-type': 'application/json' } });
const failure = (kind, message, status) => json({ error: { kind, message } }, status);

/** DS Bot's folder name for an id: the id itself when it is safe, else a hash (memory.js `safeId`). */
export const safeId = (id) => (/^[\w-]{1,128}$/.test(id) ? id : createHash('sha256').update(String(id)).digest('hex').slice(0, 32));

const STAMP = String.raw`\d{4}-\d{2}-\d{2}T\d{2}-\d{2}-\d{2}-\d{3}Z`;
const escape = (text) => text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');

/** The archive folder names DS Bot gives the memory of a deleted Bot or group chat. */
export function archivePattern(kind, id) {
  const prefix = kind === 'group' ? `group-${safeId(id)}` : safeId(id);
  return new RegExp(`^${escape(prefix)}-${STAMP}$`);
}

/** The memory folder of a Bot or group chat that is still there (memory.js `dirOf`). */
const liveDir = (root, kind, id) => path.join(root, kind === 'group' ? 'groups' : 'bots', safeId(id));

const exists = (file) => stat(file).then(() => true, () => false);

/**
 * The change log without the rows of one scope, and how many went. Lines that do not parse
 * stay as they are: a half-written row at the end is DS Bot's to settle.
 * @param {string} text
 * @param {string} scope - `bot:<id>` or `group:<id>`.
 */
export function withoutScope(text, scope) {
  const lines = text.split('\n');
  let dropped = 0;
  const kept = lines.filter((line) => {
    if (!line.includes(scope)) return true;
    try {
      if (JSON.parse(line)?.scope !== scope) return true;
    } catch {
      return true;
    }
    dropped += 1;
    return false;
  });
  return { text: kept.join('\n'), dropped };
}

async function readRange(handle, from, to) {
  const bytes = Buffer.alloc(to - from);
  for (let at = 0; at < bytes.length;) {
    const { bytesRead } = await handle.read(bytes, at, bytes.length - at, from + at);
    if (bytesRead === 0) return bytes.subarray(0, at);
    at += bytesRead;
  }
  return bytes;
}

/**
 * Removes the rows of `scope` from the change log at `file`.
 * @param {string} file
 * @param {string} scope
 * @param {{beforeReplace?: () => Promise<void>}} [hooks] - for tests: runs between reading and replacing.
 * @returns {Promise<number>} the rows removed.
 */
export async function dropJournalRows(file, scope, hooks = {}) {
  let handle;
  try {
    handle = await open(file, 'r');
  } catch (error) {
    if (error?.code === 'ENOENT') return 0;
    throw error;
  }
  try {
    const { size } = await handle.stat();
    const { text, dropped } = withoutScope((await readRange(handle, 0, size)).toString('utf8'), scope);
    if (dropped === 0) return 0;
    const temporary = `${file}.purge-${process.pid}-${Date.now()}`;
    const out = await open(temporary, 'w');
    try {
      await out.writeFile(text, 'utf8');
      await out.sync();
    } finally {
      await out.close();
    }
    try {
      await hooks.beforeReplace?.();
      await rename(temporary, file);
    } catch (error) {
      await rm(temporary, { force: true });
      throw error;
    }
    // Rows DS Bot appended to the old file meanwhile. They start on a line of their own:
    // its writer ends every row it appends.
    const { size: end } = await handle.stat();
    if (end > size) {
      const late = withoutScope((await readRange(handle, size, end)).toString('utf8'), scope);
      if (late.text !== '') await appendFile(file, late.text, 'utf8');
      return dropped + late.dropped;
    }
    return dropped;
  } finally {
    await handle.close();
  }
}

/**
 * Removes what DS Bot kept of a deleted Bot or group chat's memory.
 * @param {string} root - DS Bot's memory folder (`$DSH_HOME/bot/memory`).
 * @param {'bot' | 'group'} kind
 * @param {string} id
 * @returns {Promise<{archives: number, rows: number} | {error: {kind: string, message: string}}>}
 */
export async function purgeMemory(root, kind, id) {
  // One that is still there keeps its memory; DS Bot moves the folder before it says it is deleted.
  if (await exists(liveDir(root, kind, id))) {
    return { error: { kind: 'conflict', message: `the ${kind === 'group' ? 'group chat' : 'Bot'} still has its memory in place` } };
  }
  const archive = path.join(root, 'archive');
  const pattern = archivePattern(kind, id);
  let names = [];
  try {
    names = (await readdir(archive)).filter((name) => pattern.test(name));
  } catch (error) {
    if (error?.code !== 'ENOENT') throw error;
  }
  for (const name of names) await rm(path.join(archive, name), { recursive: true, force: true });
  const rows = await dropJournalRows(path.join(root, 'journal.jsonl'), `${kind}:${id}`);
  return { archives: names.length, rows };
}

/** DS Bot's memory folder: its home is `$DSH_HOME/bot` (ds-bot index.js), which the app does not move. */
export const memoryRoot = (dshHome = process.env.DSH_HOME ?? '') => path.join(dshHome, 'bot', 'memory');

/** Registers the route on `ctx.connection.fetch`. */
export function installMemoryPurge(ctx, root = memoryRoot()) {
  ctx.effect(() => ctx.connection.fetch.register({
    path: ROUTE,
    methods: ['POST'],
    requestBody: 'buffered',
    fetch: async (request) => {
      let body;
      try { body = await request.json(); } catch { body = undefined; }
      const kind = body?.kind;
      const id = typeof body?.id === 'string' ? body.id : '';
      if ((kind !== 'bot' && kind !== 'group') || id === '' || id.length > 256) {
        return failure('invalid-argument', 'expected { kind: "bot" | "group", id }', 400);
      }
      try {
        const result = await purgeMemory(root, kind, id);
        if ('error' in result) return failure(result.error.kind, result.error.message, 409);
        return json(result);
      } catch (error) {
        return failure('failed', error instanceof Error ? error.message : String(error), 500);
      }
    },
  }), 'ios-host: memory purge');
}

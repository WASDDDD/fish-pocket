// The memory a deleted Bot or group chat leaves behind, removed for good. DS Bot keeps it when
// it deletes one (ds-bot src/host/memory.js, archiveBotMemory / archiveGroupMemory): the
// memory folder moves whole to `memory/archive/`. The app's permanent deletion of a Bot or a
// group chat removes that folder, after DS Bot is done with it.
//
//   POST /api/ios-host/memory-purge  { kind: "bot" | "group", id }  → { archives }
//
// The archive folder is `<safeId(id)>-<ISO time>` for a Bot and `group-<safeId(id)>-<ISO time>`
// for a group chat; a private Bot's own change log is inside it and goes with it. What other
// Bots or the team keep is not touched: a group's memory stays with the group when a member is
// deleted, and the team's memory with the team.
//
// The shared change log `memory/journal.jsonl` is left as it is, so it still holds the history
// of the deleted one's memory: each change with the line it replaced, the archive row last.
// Every Bot and group chat writes to that one file, DS Bot appends to it whenever memory
// changes, and nothing lets us hold its writer off: rewriting it to take rows out could lose or
// mix up another Bot's rows. DS Bot itself keeps the text of a memory a user removes in that
// log, so the memory panel can restore it; leaving it alone follows that design.
import { createHash } from 'node:crypto';
import { readdir, rm, stat } from 'node:fs/promises';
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
 * Removes what DS Bot kept of a deleted Bot or group chat's memory.
 * @param {string} root - DS Bot's memory folder (`$DSH_HOME/bot/memory`).
 * @param {'bot' | 'group'} kind
 * @param {string} id
 * @returns {Promise<{archives: number} | {error: {kind: string, message: string}}>}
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
  return { archives: names.length };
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

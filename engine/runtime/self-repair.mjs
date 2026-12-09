// Two things on disk that DSH refuses outright, where the app has no other way back
// in: there is no terminal on iOS, and the launch screen's repair works on settings.
// main.mjs runs both before every start, while no engine runs.
//
// - `.credentials.yaml` readable beyond its owner: DSH will not start and says to
//   `chmod 600` it. Restoring a backup, or a file written anew, can leave it wider.
// - A session log whose header names another place than the folder it is in (a
//   session folder copied or renamed by hand, or carried in from elsewhere): DSH's
//   session listing fails as a whole, the workspace never comes up and the app shows
//   no sessions at all. Such a folder is moved aside whole, never deleted.
import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';

/**
 * Narrow `.credentials.yaml` to owner-only when it is wider. The file is inside the
 * app's container, so no one else could read it anyway.
 * @param {string} home - `$DSH_HOME`.
 * @returns {number | undefined} the mode it had, when it was narrowed.
 */
export function narrowCredentials(home) {
  const file = path.join(home, '.credentials.yaml');
  let mode;
  try {
    mode = fs.statSync(file).mode & 0o777;
  } catch (error) {
    if (error.code === 'ENOENT') return undefined;
    throw error;
  }
  if ((mode & 0o077) === 0) return undefined;
  fs.chmodSync(file, 0o600);
  return mode;
}

// How dsh-session-persistence-jsonl names a session's folder: `<project>/<session>`,
// from the header's `cwd` and `id`. Copied from it, as it does not export them;
// test/self-repair.test.mjs checks they still agree.

/** A session id as one path segment. */
export function encodeSegment(raw) {
  if (raw.length === 0) throw new Error('cannot encode an empty path segment');
  if (raw === '.') return '~002E';
  if (raw === '..') return '~002E~002E';
  let out = '';
  for (let i = 0; i < raw.length; i++) {
    const code = raw.charCodeAt(i);
    const ch = String.fromCharCode(code);
    if (ch !== '~' && /^[A-Za-z0-9._-]$/.test(ch)) out += ch;
    else out += '~' + code.toString(16).toUpperCase().padStart(4, '0');
  }
  return out;
}

/** A project path as the folder name its sessions go in. */
export function projectKey(cwd) {
  if (cwd.length === 0) throw new Error('cannot encode an empty project path');
  let readable = '';
  let separatorRun = false;
  for (let i = 0; i < cwd.length; i++) {
    const code = cwd.charCodeAt(i);
    const ch = String.fromCharCode(code);
    if (ch === '/' || ch === '\\' || ch === ':') {
      if (!separatorRun) readable += '-';
      separatorRun = true;
    } else if (ch !== '~' && /^[A-Za-z0-9._-]$/.test(ch)) {
      readable += ch;
      separatorRun = false;
    } else {
      readable += '~' + code.toString(16).toUpperCase().padStart(4, '0');
      separatorRun = false;
    }
  }
  return `--${(readable.replace(/^-+/, '') || 'root').slice(0, 251)}--`;
}

/** A session's log generations: `session.jsonl` (0) or `session.v<N>.jsonl`, plain or `.zstd`. */
const LOG_NAME = /^session(?:\.v([1-9]\d*))?\.jsonl(\.zstd)?$/;
/** A header is one short line; past this the file is not read further. */
const HEADER_LIMIT = 1 << 20;

/** The log DSH reads in one session folder: the highest generation. */
function currentLog(dir) {
  let best;
  const kinds = new Set();
  for (const name of fs.readdirSync(dir)) {
    const match = LOG_NAME.exec(name);
    if (!match) continue;
    const version = Number(match[1] ?? 0);
    kinds.add(Boolean(match[2]));
    if (!best || version > best.version) best = { file: path.join(dir, name), zstd: Boolean(match[2]), version };
  }
  // Plain and compressed logs side by side is another fault, and DSH's to report.
  return kinds.size === 1 ? best : undefined;
}

/** The first line of a log, as DSH reads its header; undefined when it cannot be read. */
function firstLine(file, zstd) {
  const handle = fs.openSync(file, 'r');
  try {
    let raw = Buffer.alloc(0);
    for (let size = 4096; ; size *= 4) {
      const chunk = Buffer.alloc(Math.min(size, HEADER_LIMIT) - raw.length);
      const read = fs.readSync(handle, chunk, 0, chunk.length, raw.length);
      raw = Buffer.concat([raw, chunk.subarray(0, read)]);
      const text = zstd ? zlib.zstdDecompressSync(raw, { finishFlush: zlib.constants.ZSTD_e_flush }) : raw;
      const end = text.indexOf(0x0a);
      if (end >= 0) return text.subarray(0, end).toString('utf8');
      if (read < chunk.length || raw.length >= HEADER_LIMIT) return undefined;
    }
  } catch {
    return undefined;
  } finally {
    fs.closeSync(handle);
  }
}

/** Where a header says its session lives, relative to the sessions root; undefined when it is no header. */
function placeOf(line) {
  let header;
  try {
    header = JSON.parse(line);
  } catch {
    return undefined;
  }
  if (header?.type !== 'session' || typeof header.id !== 'string') return undefined;
  const { cwd } = header;
  if (cwd !== undefined && (typeof cwd !== 'string' || !path.isAbsolute(cwd))) return undefined;
  // An empty id names no folder at all: DSH fails on it the same way.
  if (header.id === '') return null;
  return path.join(cwd === undefined ? '_no-cwd' : projectKey(cwd), encodeSegment(header.id));
}

const sameDir = (a, b) => {
  try {
    const [x, y] = [fs.statSync(a), fs.statSync(b)];
    return x.dev === y.dev && x.ino === y.ino;
  } catch {
    return false;
  }
};

/**
 * Move aside every session folder whose log header names another folder. Logs that
 * cannot be read are left: DSH skips those itself.
 * @param {string} home - `$DSH_HOME`.
 * @param {string} quarantine - where they go, in a folder named for now.
 * @returns {{from: string, to: string}[]} the folders moved.
 */
export function quarantineMisplacedSessions(home, quarantine, now = new Date()) {
  const root = path.join(home, 'sessions');
  const moved = [];
  let target;
  let projects;
  try {
    projects = fs.readdirSync(root, { withFileTypes: true }).filter((entry) => entry.isDirectory());
  } catch (error) {
    if (error.code === 'ENOENT') return moved;
    throw error;
  }
  for (const project of projects) {
    const projectDir = path.join(root, project.name);
    for (const session of fs.readdirSync(projectDir, { withFileTypes: true })) {
      if (!session.isDirectory()) continue;
      const dir = path.join(projectDir, session.name);
      const log = currentLog(dir);
      const line = log && firstLine(log.file, log.zstd);
      if (line === undefined) continue;
      const place = placeOf(line);
      if (place === undefined) continue;
      if (place === path.join(project.name, session.name)) continue;
      if (place !== null && sameDir(dir, path.join(root, place))) continue;
      target ??= path.join(quarantine, now.toISOString().replace(/\.\d+Z$/, '').replaceAll(':', '-'));
      const to = path.join(target, project.name, session.name);
      fs.mkdirSync(path.dirname(to), { recursive: true, mode: 0o700 });
      fs.renameSync(dir, to);
      moved.push({ from: dir, to });
    }
  }
  return moved;
}

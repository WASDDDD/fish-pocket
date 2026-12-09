// In the mainland edition a Bot's or a group's name, the other texts the user writes for one (a
// Bot's role, instructions and first brief, a group's notice) and a photo for one are saved only
// with a Fish Pocket account and only after the Fish Pocket service has checked them: the app's
// screens do it (FishPocketGate, NameCheck, AvatarCheck in the app). The agent reaches the same
// things through DS Bot's own tools, which do not go through those screens, so the same rules hold
// here, when a tool is called. Nothing is added to or taken from the tool list.
//
// - create_bot and create_group always; update_bot and update_group when they set a name, one of
//   those texts or a photo. Clearing a text, taking a photo away, or naming a group after its
//   members again, needs nothing.
// - Signed out (the engine has no runtime key): refused, and the model is told to ask the user to
//   sign in first.
// - Signed in: the name and the texts go to the Fish Pocket service together, in one call
//   (`POST /v1/texts/check` with `{scene, items}`, as the app saves them: the service is paid per
//   call), then the photo (`POST /v1/avatars/check`), with the runtime key. `scene` says which tool
//   asked (`agent_create_bot` …), as the app names its places; the service does not use it yet. Only a plain `{ok: false}`
//   stops the call; an error, any other answer or none within a few seconds lets it through, as in
//   the app.
// - The other edition, and a build without the service (no FISH_POCKET_API_URL), are not held up.
//
// The app names its edition in FISH_POCKET_EDITION (`cn`, `global`); a build that names none is the
// mainland one, as in the app.
import { readFile, stat } from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';

export const KEY_REF = 'FISH_POCKET_RUNTIME_KEY';
export const CLIENT_BUNDLE_HEADER = 'x-client-bundle';
/** The app gives up on a check after this long; so does the engine. */
export const CHECK_TIMEOUT_MS = 3_000;
/** DS Bot takes photos up to 120 KB; nothing larger is read for a check. */
const MAX_PHOTO_BYTES = 512 * 1024;
/** The longest side of the JPEG a photo is turned into, as the app sends it. */
const PHOTO_SIDE = 512;

/**
 * What each tool names (its `name` and `avatar` are the name and the photo), which of its other
 * arguments are texts, by the kind `/v1/texts/check` takes, and the scene its checks are sent with.
 */
export const GATED = {
  create_bot: { kind: 'bot', scene: 'agent_create_bot', always: true, texts: { role: 'bot_role', instructions: 'bot_instructions', brief: 'bot_brief' } },
  update_bot: { kind: 'bot', scene: 'agent_update_bot', always: false, texts: { role: 'bot_role', instructions: 'bot_instructions' } },
  create_group: { kind: 'group', scene: 'agent_create_group', always: true, texts: { notice: 'group_notice' } },
  update_group: { kind: 'group', scene: 'agent_update_group', always: false, texts: { notice: 'group_notice' } },
};

export const SIGN_IN_REFUSAL = 'Not done: in this app, creating a Bot or a group, and setting its name, role, instructions, notice or photo, need the user\'s Fish Pocket account, and the user is not signed in. Ask the user to sign in first (the app\'s Explore tab → Model Settings → Fish Pocket Account; in the sidebar on an iPad before iOS 18), then try again.';

export const nameRefusal = (name) => `Not done: the name "${name}" did not pass Fish Pocket's content review and cannot be used. Ask the user for another name.`;

const TEXT_NAMES = {
  bot_role: 'the Bot\'s role',
  bot_instructions: 'the Bot\'s instructions',
  bot_brief: 'the brief for the new Bot',
  group_notice: 'the group\'s notice',
};

export const textRefusal = (kind) => `Not done: ${TEXT_NAMES[kind]} did not pass Fish Pocket's content review and cannot be used. Ask the user to change it.`;

export const PHOTO_REFUSAL = 'Not done: this photo did not pass Fish Pocket\'s content review and cannot be used. Leave the photo out, or ask the user for another one.';

/** Whether the gate applies in this build: the mainland edition, with the Fish Pocket service. */
export function gateApplies(env = process.env) {
  return Boolean(env.FISH_POCKET_API_URL) && (env.FISH_POCKET_EDITION ?? 'cn').trim() !== 'global';
}

const text = (value) => (typeof value === 'string' ? value.trim() : '');

/**
 * What a call would save that the gate looks at: a name, the other texts, a photo (its input as the
 * tool takes it). Undefined when it saves none of them and creates nothing.
 */
export function gatedPart(toolName, args) {
  const rule = GATED[toolName];
  if (rule === undefined) return undefined;
  const name = text(args?.name);
  const photo = text(args?.avatar);
  const texts = Object.entries(rule.texts)
    .map(([arg, kind]) => ({ kind, text: text(args?.[arg]) }))
    .filter((item) => item.text !== '');
  if (!rule.always && name === '' && photo === '' && texts.length === 0) return undefined;
  return { kind: rule.kind, scene: rule.scene, name, texts, photo };
}

/** `{ok: false}` and nothing else: no. Anything else, an error or no answer in time: yes. */
async function allowed(fetcher, url, key, bundle, body) {
  return (await answer(fetcher, url, key, bundle, body))?.ok !== false;
}

/** The service's answer, or undefined for an error or no answer in time. */
async function answer(fetcher, url, key, bundle, body) {
  try {
    const response = await fetcher(url, {
      method: 'POST',
      headers: {
        authorization: `Bearer ${key}`,
        'content-type': 'application/json',
        accept: 'application/json',
        ...(bundle ? { [CLIENT_BUNDLE_HEADER]: bundle } : {}),
      },
      body: JSON.stringify(body),
      signal: AbortSignal.timeout(CHECK_TIMEOUT_MS),
    });
    if (!response.ok) return undefined;
    const reply = await response.json();
    return reply && typeof reply === 'object' ? reply : undefined;
  } catch {
    return undefined;
  }
}

/**
 * The kinds the service turned down, of the name and texts asked together. `refused` names them;
 * a plain `{ok: false}` without it (an older service) turns down every one.
 */
export function refusedKinds(reply, items) {
  if (reply?.ok !== false && !Array.isArray(reply?.refused)) return [];
  if (Array.isArray(reply.refused)) return items.map((item) => item.kind).filter((kind) => reply.refused.includes(kind));
  return items.map((item) => item.kind);
}

const isJpeg = (bytes) => bytes.length > 3 && bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff;
const isPng = (bytes) => bytes.length > 8 && bytes.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]));

/**
 * The photo's bytes, read the way DS Bot reads it: a data URL, or a local path from the Session's
 * folder. Undefined when it cannot be read here: DS Bot then turns the call down itself.
 */
export async function photoBytes(input, baseDir) {
  if (/^data:/i.test(input)) {
    const comma = input.indexOf(',');
    if (comma === -1 || !/;base64$/i.test(input.slice(0, comma))) return undefined;
    const bytes = Buffer.from(input.slice(comma + 1).replace(/\s/g, ''), 'base64');
    return bytes.length > 0 && bytes.length <= MAX_PHOTO_BYTES ? bytes : undefined;
  }
  if (/^[a-z][a-z0-9+.-]*:\/\//i.test(input) || /^[\\/]{2}/.test(input)) return undefined;
  const expanded = input === '~' ? os.homedir() : input.startsWith('~/') ? path.join(os.homedir(), input.slice(2)) : input;
  const file = path.resolve(baseDir ?? process.cwd(), expanded);
  try {
    const info = await stat(file);
    if (!info.isFile() || info.size > MAX_PHOTO_BYTES) return undefined;
    return await readFile(file);
  } catch {
    return undefined;
  }
}

/** The photo as the service takes it: a JPEG at most 512 on its longest side, else as it is if a PNG. */
async function forCheck(bytes, toJpeg) {
  try {
    const jpeg = await toJpeg(bytes);
    if (jpeg?.length > 0) return jpeg;
  } catch {
    // Turned into a JPEG below when it already is one.
  }
  return isJpeg(bytes) || isPng(bytes) ? bytes : undefined;
}

async function shrinkToJpeg(bytes) {
  const { default: sharp } = await import('../../shims/sharp.mjs');
  return sharp(bytes).rotate().resize({ width: PHOTO_SIDE, height: PHOTO_SIDE, fit: 'inside', withoutEnlargement: true }).jpeg({ quality: 80 }).toBuffer();
}

/** Where a Session's relative paths start, as DSH reports it. */
function folderOf(ctx, session) {
  if (session?.header === undefined) return undefined;
  try {
    return ctx.get?.('workingDirectory')?.get?.(session) ?? session.header.cwd;
  } catch {
    return session.header.cwd;
  }
}

/**
 * The check before a call, or undefined to let it run. Throws the refusal the model reads.
 * @param {{ toolName: string, args: object, key: string | undefined, origin: string, bundle?: string,
 *   fetcher?: typeof fetch, baseDir?: string, toJpeg?: (bytes: Buffer) => Promise<Buffer> }} call
 */
export async function check({ toolName, args, key, origin, bundle, fetcher = fetch, baseDir, toJpeg = shrinkToJpeg }) {
  const part = gatedPart(toolName, args);
  if (part === undefined) return;
  if (!key) throw new Error(SIGN_IN_REFUSAL);
  const base = `${origin.replace(/\/+$/, '')}/v1`;
  const items = [...(part.name === '' ? [] : [{ kind: part.kind, text: part.name }]), ...part.texts];
  if (items.length > 0) {
    const refused = refusedKinds(await answer(fetcher, `${base}/texts/check`, key, bundle, { scene: part.scene, items }), items);
    if (refused.includes(part.kind)) throw new Error(nameRefusal(part.name));
    if (refused.length > 0) throw new Error(textRefusal(refused[0]));
  }
  if (part.photo === '') return;
  const bytes = await photoBytes(part.photo, baseDir);
  if (bytes === undefined) return;
  const image = await forCheck(bytes, toJpeg);
  if (image === undefined) return;
  if (!(await allowed(fetcher, `${base}/avatars/check`, key, bundle, { kind: part.kind, image: image.toString('base64'), scene: part.scene }))) {
    throw new Error(PHOTO_REFUSAL);
  }
}

/** A tool call's arguments as an object, whether they arrive parsed or as JSON text. */
function argumentsOf(value) {
  if (typeof value === 'string') {
    try { value = JSON.parse(value); } catch { return {}; }
  }
  return value && typeof value === 'object' && !Array.isArray(value) ? value : {};
}

/** Puts the check in front of DS Bot's tools, in the mainland edition. */
export function installFishPocketGate(ctx, env = process.env) {
  if (!gateApplies(env)) return;
  ctx.on('tools/execute', async (exec, next) => {
    if (!exec.agent || GATED[exec.name] === undefined) return next();
    let key;
    try {
      key = (await ctx.get('credentials')?.resolve(KEY_REF))?.value;
    } catch {
      key = undefined;
    }
    await check({
      toolName: exec.name,
      args: argumentsOf(exec.arguments),
      key,
      origin: env.FISH_POCKET_API_URL,
      bundle: env.FISH_POCKET_CLIENT_BUNDLE,
      baseDir: folderOf(ctx, exec.agent.session),
    });
    return next();
  });
}

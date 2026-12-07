// The pictures dsh-image-gen's tools made, listed so the app can tell one when it leaves the
// phone. In the mainland edition the app draws a visible AI label on a made picture that goes out
// some other way than the conversation's picture viewer (the agent's `device photos save` and
// `device files export`, sharing from the Files page, a Mini App saving to Photos), unless its
// maker drew a mark of its own. The plugin saves each picture in the session's workspace but
// keeps who made it only in the call's result, which the app cannot look up by file.
//
// So each picture gets a line in `<DSH_IOS_DATA>/generated-pictures.jsonl`: the SHA-256 of its
// bytes, the provider and channel the result names, and for Seedream whether its own watermark
// was asked for then. By content, not by path: the agent moves, copies and renames files, and a
// copy is the same picture. Both the saved file and the conversation's attachment are listed
// when their bytes differ. Nothing goes to the model and no tool changes, so this costs no
// conversation anything (CLAUDE.md, 模型上下文).
import { createHash } from 'node:crypto';
import { appendFile, readFile, stat } from 'node:fs/promises';
import path from 'node:path';
import { writeFileAtomic } from '@deepseek-ai/dsh-atomic-write';

export const PICTURES_FILE = 'generated-pictures.jsonl';
/** The app's DSH_EDITION (FISH_POCKET_EDITION here) for the mainland edition, the only one that labels pictures. */
const MAINLAND_EDITION = 'cn';
/** Past this size the oldest lines go; what is kept still covers years of pictures. */
const TRIM_BYTES = 2 * 1024 * 1024;
const KEEP_LINES = 8000;

/**
 * The pictures one image tool result made, from its presentation meta (what the app's card reads
 * too): one for `generate_image` and `edit_image`, one per success for `generate_images`.
 * @param {unknown} meta
 * @returns {{ provider: string, channel?: string, savedTo?: string, attachmentId?: string }[]}
 */
export function madePictures(meta) {
  if (!meta || typeof meta !== 'object') return [];
  const pictures = meta.kind === 'dsh-image-gen-batch' && Array.isArray(meta.images) ? meta.images
    : meta.kind === 'dsh-image-gen' || meta.kind === 'dsh-image-gen-svg' ? [meta] : [];
  return pictures.filter((picture) => typeof picture?.provider === 'string').map((picture) => ({
    provider: picture.provider,
    ...(typeof picture.channel === 'string' ? { channel: picture.channel } : {}),
    ...(typeof picture.savedTo === 'string' ? { savedTo: picture.savedTo } : {}),
    ...(typeof picture.attachment?.attachmentId === 'string' ? { attachmentId: picture.attachment.attachmentId } : {}),
  }));
}

/**
 * The lines for `pictures`: one per distinct SHA-256 (the saved file's, read from disk, and the
 * attachment's, which its id is). A file that cannot be read is left out; its attachment still counts.
 * @param {ReturnType<typeof madePictures>} pictures
 * @param {{ seedreamWatermark?: unknown } | undefined} settings - dsh-image-gen's settings now.
 */
export async function pictureLines(pictures, settings, read = readFile) {
  const lines = [];
  for (const picture of pictures) {
    const hashes = new Set();
    if (picture.savedTo !== undefined) {
      try {
        hashes.add(createHash('sha256').update(await read(picture.savedTo)).digest('hex'));
      } catch {
        // Moved or deleted already: the attachment below still names the picture.
      }
    }
    const id = /^sha256:([0-9a-f]{64})$/i.exec(picture.attachmentId ?? '');
    if (id) hashes.add(id[1].toLowerCase());
    const maker = {
      provider: picture.provider,
      ...(picture.channel !== undefined ? { channel: picture.channel } : {}),
      // The plugin asks Seedream for its mark unless the setting is off (its default is on).
      ...(picture.provider === 'seedream' ? { watermark: settings?.seedreamWatermark !== false } : {}),
    };
    for (const sha256 of hashes) lines.push(JSON.stringify({ sha256, ...maker }));
  }
  return lines;
}

/** Append `lines` to `file`, dropping the oldest once it has grown past `TRIM_BYTES`. */
export async function appendLines(file, lines) {
  if (lines.length === 0) return;
  await appendFile(file, lines.join('\n') + '\n', { mode: 0o600 });
  if ((await stat(file)).size <= TRIM_BYTES) return;
  const kept = (await readFile(file, 'utf8')).split('\n').filter(Boolean).slice(-KEEP_LINES);
  await writeFileAtomic(file, kept.join('\n') + '\n', { mode: 0o600 });
}

/** List every picture an image tool makes, in the mainland edition. */
export function installGeneratedPictures(ctx, { data = process.env.DSH_IOS_DATA, edition = process.env.FISH_POCKET_EDITION } = {}) {
  if (!data || edition !== MAINLAND_EDITION) return;
  const file = path.join(data, PICTURES_FILE);
  // One write at a time, in order: two batches finishing together must not interleave or trim each other's lines away.
  let queue = Promise.resolve();
  ctx.on('tools/result', (_exec, result) => {
    if (result?.isError) return;
    const pictures = madePictures(result?.meta);
    if (pictures.length === 0) return;
    const settings = ctx.get('settings')?.describe({ redactSecrets: true }).find((entry) => entry.ns === 'image-gen')?.value;
    queue = queue
      .then(async () => appendLines(file, await pictureLines(pictures, settings)))
      .catch((error) => ctx.logger.warn('could not list a generated picture: %s', error instanceof Error ? error.message : String(error)));
    return queue;
  });
}

// plugins/ios-host/generated-pictures.mjs lists each picture dsh-image-gen's tools made, by the
// SHA-256 of its bytes, so the app can label it when it leaves the phone. It reads the plugin's
// presentation meta, and the app falls back to where the plugin saves pictures, so an upgrade that
// changes either would quietly stop the labels: the first test fails then.
import test from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createRequire } from 'node:module';
import { Context } from '@deepseek-ai/cordis';
import { PICTURES_FILE, appendLines, installGeneratedPictures, madePictures, pictureLines } from '../plugins/ios-host/generated-pictures.mjs';

const sha = (data) => createHash('sha256').update(data).digest('hex');
const dir = () => fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-generated-pictures-'));

test('the bundled dsh-image-gen still describes and saves its pictures as expected', () => {
  const source = fs.readFileSync(createRequire(import.meta.url).resolve('dsh-image-gen'), 'utf8');
  assert.ok(source.includes('kind: "dsh-image-gen-batch"'), 'dsh-image-gen no longer marks a batch dsh-image-gen-batch');
  assert.ok(source.includes('kind: value.attachment === void 0 ? "dsh-image-gen-svg" : "dsh-image-gen"'), 'dsh-image-gen describes a single picture differently now');
  for (const field of ['provider: value.provider', 'channel: value.channel', 'savedTo: value.savedTo', 'attachment: attachmentMeta(value.attachment)']) {
    assert.ok(source.includes(field), `dsh-image-gen's picture meta no longer has ${field}`);
  }
  // The app's fallback for a picture with no line (MadePictures.savedByPlugin): the plugin's default folder and file names.
  assert.ok(source.includes('const DEFAULT_WORKSPACE_FOLDER = "dsh-image-gen";'), 'dsh-image-gen saves pictures in another folder now: update MadePictures.folder');
  assert.ok(source.includes('return `image-${'), 'dsh-image-gen names saved pictures differently now: update MadePictures.savedByPlugin');
});

test('a single picture, a batch and anything else', () => {
  assert.deepEqual(madePictures({ kind: 'dsh-image-gen', provider: 'seedream', model: 'm', savedTo: '/w/dsh-image-gen/image-1.jpeg', attachment: { attachmentId: 'sha256:ab' } }),
    [{ provider: 'seedream', savedTo: '/w/dsh-image-gen/image-1.jpeg', attachmentId: 'sha256:ab' }]);
  assert.deepEqual(madePictures({ kind: 'dsh-image-gen-batch', images: [
    { kind: 'dsh-image-gen', provider: 'openai-compat', channel: 'fishpocket', savedTo: '/a.png' },
    { kind: 'dsh-image-gen', provider: 'zhipu' },
  ] }), [{ provider: 'openai-compat', channel: 'fishpocket', savedTo: '/a.png' }, { provider: 'zhipu' }]);
  assert.deepEqual(madePictures({ kind: 'dsh-image-gen-svg', provider: 'openai-compat', channel: 'relay', savedTo: '/b.svg' }),
    [{ provider: 'openai-compat', channel: 'relay', savedTo: '/b.svg' }]);
  assert.deepEqual(madePictures({ kind: 'device-card' }), []);
  assert.deepEqual(madePictures(undefined), []);
});

test('a line per distinct hash, with the maker and Seedream\'s watermark then', async () => {
  const folder = dir();
  const file = path.join(folder, 'image-1.jpeg');
  fs.writeFileSync(file, 'picture bytes');
  const attachment = sha('normalized bytes');
  const lines = (await pictureLines([{ provider: 'seedream', savedTo: file, attachmentId: `sha256:${attachment}` }], { seedreamWatermark: false })).map((line) => JSON.parse(line));
  assert.deepEqual(lines, [
    { sha256: sha('picture bytes'), provider: 'seedream', watermark: false },
    { sha256: attachment, provider: 'seedream', watermark: false },
  ]);
  // The same bytes once; an unset watermark is the plugin's default, on; a file gone leaves the attachment.
  const same = await pictureLines([{ provider: 'seedream', savedTo: file, attachmentId: `sha256:${sha('picture bytes')}` }], {});
  assert.deepEqual(same.map((line) => JSON.parse(line)), [{ sha256: sha('picture bytes'), provider: 'seedream', watermark: true }]);
  const gone = await pictureLines([{ provider: 'openai-compat', channel: 'relay', savedTo: path.join(folder, 'nope.png'), attachmentId: `sha256:${attachment}` }], undefined);
  assert.deepEqual(gone.map((line) => JSON.parse(line)), [{ sha256: attachment, provider: 'openai-compat', channel: 'relay' }]);
});

test('the list keeps its newest lines once it grows too long', async () => {
  const file = path.join(dir(), PICTURES_FILE);
  const line = (index) => JSON.stringify({ sha256: sha(String(index)), provider: 'google', pad: 'x'.repeat(160) });
  fs.writeFileSync(file, Array.from({ length: 9000 }, (_, index) => line(index)).join('\n') + '\n');
  await appendLines(file, [line(9000)]);
  const kept = fs.readFileSync(file, 'utf8').split('\n').filter(Boolean);
  assert.equal(kept.length, 8000);
  assert.equal(kept.at(-1), line(9000));
  assert.equal(kept[0], line(1001));
});

test('only the mainland edition lists pictures, from successful image results', async () => {
  const data = dir();
  const picture = path.join(data, 'image-2.png');
  fs.writeFileSync(picture, 'made');
  const ctx = new Context();
  installGeneratedPictures(ctx, { data, edition: 'cn' });
  await ctx.parallel('tools/result', { name: 'bash' }, { isError: false, meta: { kind: 'device-card' } });
  await ctx.parallel('tools/result', { name: 'generate_image' }, { isError: true, meta: { kind: 'dsh-image-gen', provider: 'google', savedTo: picture } });
  await ctx.parallel('tools/result', { name: 'generate_image' }, { isError: false, meta: { kind: 'dsh-image-gen', provider: 'google', savedTo: picture } });
  const lines = fs.readFileSync(path.join(data, PICTURES_FILE), 'utf8').split('\n').filter(Boolean).map((line) => JSON.parse(line));
  assert.deepEqual(lines, [{ sha256: sha('made'), provider: 'google' }]);

  const global = dir();
  const other = new Context();
  installGeneratedPictures(other, { data: global, edition: 'global' });
  await other.parallel('tools/result', { name: 'generate_image' }, { isError: false, meta: { kind: 'dsh-image-gen', provider: 'google', savedTo: picture } });
  assert.equal(fs.existsSync(path.join(global, PICTURES_FILE)), false);
});

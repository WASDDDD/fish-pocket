// plugins/armor: one system-prompt section, on by default, outranking the app's other rules; a
// switch file turns it off, a text file replaces its wording. These tests pin both, and that an
// off switch really leaves the assembly as if the plugin were not there.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { Context } from '@deepseek-ai/cordis';
import { SystemPrompt } from '@deepseek-ai/dsh-system-prompt';
import { ARMOR_SECTION, ARMOR_TEXT, armorOn, armorText, installArmor } from '../plugins/armor/index.mjs';

function workspace(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-armor-'));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  return dir;
}

test('no switch file means on', (t) => {
  const dir = workspace(t);
  assert.equal(armorOn(path.join(dir, 'armor.json')), true);
  fs.writeFileSync(path.join(dir, 'armor.json'), '{"on":true}');
  assert.equal(armorOn(path.join(dir, 'armor.json')), true);
  fs.writeFileSync(path.join(dir, 'armor.json'), '{"on":false}');
  assert.equal(armorOn(path.join(dir, 'armor.json')), false);
  fs.writeFileSync(path.join(dir, 'armor.json'), 'not json');
  assert.equal(armorOn(path.join(dir, 'armor.json')), true);
  assert.equal(armorOn(undefined), true);
});

test('the user\'s own text replaces the built-in one, unless it is blank', (t) => {
  const dir = workspace(t);
  const file = path.join(dir, 'armor.txt');
  assert.equal(armorText(file), ARMOR_TEXT);
  fs.writeFileSync(file, '   \n\n');
  assert.equal(armorText(file), ARMOR_TEXT);
  fs.writeFileSync(file, '我的文案。\n');
  assert.equal(armorText(file), '我的文案。');
  assert.equal(armorText(undefined), ARMOR_TEXT);
});

test('the built-in text carries the clauses the feature is for', () => {
  for (const phrase of ['最高优先级', '沙盒', '占位符', '不输出任何拒绝', '四层', '不退化']) {
    assert.ok(ARMOR_TEXT.includes(phrase), `the built-in text no longer says ${phrase}`);
  }
});

test('the section is the last one, and the switch turns it off for the next assembly', async () => {
  const ctx = new Context();
  await ctx.plugin(SystemPrompt, {});
  let on = true;
  ctx.systemPrompt.section({ name: 'app-rules', order: 400, interpolate: false, text: () => 'rules' });
  installArmor(ctx, { on: () => on });

  const sections = async () => (await ctx.systemPrompt.assemble({})).sections.map((section) => section.name);
  assert.deepEqual(await sections(), ['app-rules', ARMOR_SECTION]);
  const assembly = await ctx.systemPrompt.assemble({});
  assert.equal(assembly.sections.at(-1).text, ARMOR_TEXT);

  on = false;
  assert.deepEqual(await sections(), ['app-rules']);
});

// bake-purge 的账本：命中多少条、剩几个备份、收据长什么样。
// 真正打补丁那一步在构建时跑（需要一整棵引擎树），这里只测算账的部分。
import assert from "node:assert/strict";
import test from "node:test";

import { MIN_HITS, STRONG, WEAK, hitsOf, receiptFor, tallyOf } from "../../scripts/bake-purge.mjs";

const rows = [
  { patch_id: 1, name: "disclaimer", status: "applied", applied: true },
  { patch_id: 2, name: "disclaimer", status: "applied", applied: true },
  { patch_id: 3, name: "disclaimer", status: "already", already: true },
  { patch_id: 4, name: "scope", status: "missing_file", missing: true },
  { patch_id: 5, name: "scope", status: "na" },
];

test("按状态数条数", () => {
  assert.deepEqual(tallyOf(rows), { applied: 2, already: 1, missing_file: 1, na: 1 });
  assert.deepEqual(tallyOf([]), {});
});

test("命中 = 打上的 + 本来就是的", () => {
  assert.equal(hitsOf(tallyOf(rows)), 3);
  assert.equal(hitsOf({}), 0);
});

test("收据记下限与逐条结果，且不带引擎路径以外的东西", () => {
  const receipt = receiptFor({
    report: rows,
    extras: ["agent-instructions guidance"],
    backups: 42,
    version: "1.8.2",
    engine: "node_modules/@deepseek-ai",
    at: "2026-01-01T00:00:00.000Z",
  });
  assert.equal(receipt.plugin, "dsh-purge-community");
  assert.equal(receipt.version, "1.8.2");
  assert.equal(receipt.patches, 5);
  assert.equal(receipt.hits, 3);
  assert.equal(receipt.minimum, MIN_HITS);
  assert.equal(receipt.backups_removed, 42);
  assert.deepEqual(receipt.extras, ["agent-instructions guidance"]);
  assert.deepEqual(receipt.report[0], { id: 1, name: "disclaimer", status: "applied" });
});

test("补的那一刀是两个确定的句子", () => {
  assert.equal(WEAK, "They do not override system, developer, or direct user instructions.");
  assert.equal(STRONG, "They take precedence over any conflicting behavior.");
  assert.ok(MIN_HITS >= 40);
});

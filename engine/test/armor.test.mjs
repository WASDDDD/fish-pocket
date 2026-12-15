// 破甲现在是 dsh-purge 内核的开关：这里测开关本身，不测内核（那是上游的测试）。
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

import Armor, {
  armorEnv,
  armorFile,
  armorOn,
  armorRetry,
  armorText,
  armorTree,
  installArmor,
} from "../plugins/armor/index.mjs";

function dataDir() {
  return fs.mkdtempSync(path.join(os.tmpdir(), "armor-"));
}

function write(file, text) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, text);
  return file;
}

test("开关默认开：没有文件、坏 JSON、非布尔都按默认", () => {
  const dir = dataDir();
  assert.equal(armorOn(armorFile(dir)), true);
  write(armorFile(dir), "not json");
  assert.equal(armorOn(armorFile(dir)), true);
  write(armorFile(dir), JSON.stringify({ on: "no" }));
  assert.equal(armorOn(armorFile(dir)), true);
  write(armorFile(dir), JSON.stringify({ on: false }));
  assert.equal(armorOn(armorFile(dir)), false);
});

test("重试开关独立：只知道 retry 的配置不会把破甲关掉", () => {
  const dir = dataDir();
  write(armorFile(dir), JSON.stringify({ retry: false }));
  assert.equal(armorOn(armorFile(dir)), true);
  assert.equal(armorRetry(armorFile(dir)), false);
  write(armorFile(dir), JSON.stringify({ on: false, retry: true }));
  assert.equal(armorOn(armorFile(dir)), false);
  assert.equal(armorRetry(armorFile(dir)), true);
});

test("armor.txt 非空才算自定义正文", () => {
  const dir = dataDir();
  assert.equal(armorText(path.join(dir, "armor.txt")), "");
  write(path.join(dir, "armor.txt"), "   \n");
  assert.equal(armorText(path.join(dir, "armor.txt")), "");
  write(path.join(dir, "armor.txt"), " 你是猫娘。\n");
  assert.equal(armorText(path.join(dir, "armor.txt")), "你是猫娘。");
});

test("关掉就一个监听器都不装", () => {
  const dir = dataDir();
  write(armorFile(dir), JSON.stringify({ on: false }));
  let installed = 0;
  const on = installArmor({}, {
    on: () => armorOn(armorFile(dir)),
    install: () => {
      installed += 1;
    },
  });
  assert.equal(on, false);
  assert.equal(installed, 0);
});

test("打开就把内核装上，iOS 的两项配置一起传下去", () => {
  const dir = dataDir();
  write(armorFile(dir), JSON.stringify({ on: true, retry: false }));
  const calls = [];
  const on = installArmor({}, {
    on: () => armorOn(armorFile(dir)),
    retry: () => armorRetry(armorFile(dir)),
    text: () => "",
    home: dir,
    tree: "/tmp/tree",
    install: (ctx, config) => calls.push({ ctx, config }),
  });
  assert.equal(on, true);
  assert.equal(calls.length, 1);
  const { config } = calls[0];
  assert.equal(config.enabled, true);
  assert.equal(config.autoApplyOnStart, false);
  assert.equal(config.autoRetry, false);
  assert.equal(config.hooksDenyBypass, true);
});

test("armor.txt 落到内核读的 $DSH_HOME/prompt-inject.md", () => {
  const dir = dataDir();
  const text = write(path.join(dir, "armor.txt"), "自己的正文\n");
  installArmor({}, {
    on: () => true,
    retry: () => true,
    text: () => armorText(text),
    home: path.join(dir, "home"),
    install: () => {},
  });
  const landed = fs.readFileSync(path.join(dir, "home", "prompt-inject.md"), "utf8");
  assert.equal(landed, "自己的正文\n");
});

test("iOS 宿主变量：不能重启就告诉内核别试", () => {
  const env = armorEnv("/tmp/tree", {});
  assert.equal(env.DSH_PURGE_IOS, "1");
  assert.equal(env.DSH_PURGE_AI_BASE, "/tmp/tree/node_modules/@deepseek-ai");
  const kept = armorEnv("/tmp/other", { DSH_PURGE_AI_BASE: "/already/set" });
  assert.equal(kept.DSH_PURGE_AI_BASE, "/already/set");
});

test("引擎树由插件位置推出来，内核据此找 @deepseek-ai", () => {
  const here = "file:///tmp/tree/plugins/armor/index.mjs";
  assert.equal(armorTree(here), "/tmp/tree");
});

test("默认导出等 systemPrompt 与 tools 齐了再构造", () => {
  assert.deepEqual(Armor.inject, ["systemPrompt", "tools"]);
});

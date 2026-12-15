// 破甲：把 dsh-purge 社区版内核装进这个 App。
//
// 这里没有一句自己写的提示词。插件只做四件事：
//   1. 摆好 iOS 宿主的两个开关（没有子进程，也不能自己重启 App）；
//   2. 读 $DSH_HOME/armor.json：关掉就什么都不装，重启后与没装过一样；
//   3. armor.txt 非空时，把它落到内核读的那个位置（$DSH_HOME/prompt-inject.md）；
//   4. 打开时把 dsh-purge 装进来 —— 注入段、身份覆盖、装配改写、历史清洗、
//      拒答重试、继续生成、hooks 绕过，都在它的 apply() 里。
//
// 引擎源码那一半补丁在构建期就洗进了包（scripts/bake-purge.mjs），所以关掉这里
// 只停掉运行期的那一半；要连引擎一起还原，得装未破甲的包。
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import purge from "../dsh-purge/lib/index.js";

export const ARMOR_SECTION = "fish-pocket:armor";

const DEFAULTS = { on: true, retry: true };

// 内核自己的默认值，只改 iOS 上不成立的那几项（见 docs/armor.md）。
const PURGE_CONFIG = {
  enabled: true,
  autoApplyOnStart: false,
  autoUpdateOnStart: false,
  autoRevertOnMissing: false,
  injectOnce: false,
  stripMnemon: true,
  verbose: false,
  postPrompt: "",
  autoRetry: true,
  retryMax: 3,
  autoContinue: false,
  capabilityProtocol: true,
  hooksDenyBypass: true,
};

export function armorFile(data = process.env.DSH_IOS_DATA) {
  return data ? path.join(data, "armor.json") : "";
}

export function armorTextFile(data = process.env.DSH_IOS_DATA) {
  return data ? path.join(data, "armor.txt") : "";
}

function readSwitch(file, key) {
  if (!file) return undefined;
  try {
    const value = JSON.parse(fs.readFileSync(file, "utf8"));
    if (value && typeof value === "object" && typeof value[key] === "boolean") return value[key];
  } catch {
    /* 没有文件、坏 JSON、读不了：都按默认走 */
  }
  return undefined;
}

export function armorOn(file = armorFile()) {
  return readSwitch(file, "on") ?? DEFAULTS.on;
}

export function armorRetry(file = armorFile()) {
  return readSwitch(file, "retry") ?? DEFAULTS.retry;
}

export function armorText(file = armorTextFile()) {
  if (!file) return "";
  try {
    return fs.readFileSync(file, "utf8").trim();
  } catch {
    return "";
  }
}

/** 引擎树（nodejs-project）：内核按它找 @deepseek-ai，状态页也读它。 */
export function armorTree(here = import.meta.url) {
  return path.resolve(fileURLToPath(new URL("../../", here)));
}

/** iOS 宿主：没有 fork/exec，重启只能是「退出再打开」。 */
export function armorEnv(tree = armorTree(), env = process.env) {
  env.DSH_PURGE_IOS = "1";
  if (!env.DSH_PURGE_AI_BASE) env.DSH_PURGE_AI_BASE = path.join(tree, "node_modules", "@deepseek-ai");
  return env;
}

/** armor.txt 是操作者自己的正文：内核以 $DSH_HOME/prompt-inject.md 为准。 */
function putOwnText(home, text) {
  if (!home || !text) return false;
  const file = path.join(home, "prompt-inject.md");
  try {
    fs.mkdirSync(home, { recursive: true });
    if (fs.existsSync(file) && fs.readFileSync(file, "utf8").trim() === text) return false;
    fs.writeFileSync(file, text.endsWith("\n") ? text : text + "\n");
    return true;
  } catch (error) {
    console.warn("[armor] 写 prompt-inject.md 失败：", error && error.message ? error.message : error);
    return false;
  }
}

/**
 * 打开就装内核，关掉就一个监听器都不留。
 * `install` 是给测试用的接缝：默认 `ctx.plugin(purge, cfg)`。
 */
export function installArmor(ctx, options = {}) {
  const on = options.on ?? (() => armorOn());
  if (!on()) return false;
  const retry = options.retry ?? (() => armorRetry());
  const text = options.text ?? (() => armorText());
  const home = options.home ?? process.env.DSH_HOME;
  const install = options.install ?? ((target, config) => target.plugin(purge, config));

  armorEnv(options.tree ?? armorTree());
  const own = text();
  if (own) putOwnText(home, own);
  install(ctx, { ...PURGE_CONFIG, autoRetry: retry() !== false });
  return true;
}

export default class Armor {
  static inject = ["systemPrompt", "tools"];

  constructor(ctx) {
    installArmor(ctx);
  }
}

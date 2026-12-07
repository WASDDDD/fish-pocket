// Reading a receipt: the photo goes to the agent with a request for one JSON object, and the
// answer is read leniently, since a model may wrap it in a code block or add a sentence.
import { t } from './i18n.js';
import { categoryIds, toAmount, toCategory, toCurrency, toDay } from './ledger.js';

/// Whether the agent can be asked here, or why not: null when it can.
export function receiptBlocker() {
  const fp = window.fishpocket;
  if (!fp) return 'outside';
  const [major, minor] = String(fp.version || '1.0').split('.').map(Number);
  if (major < 1 || (major === 1 && (minor || 0) < 1)) return 'tooOld';
  if (!fp.canUse('agent.run')) return 'notHere';
  return null;
}

/// Sends the photo: `{session, reply}`. `onProgress` is told when the answer starts coming.
export function askAboutReceipt(photo, { today, currency, onProgress }) {
  const prompt = t.prompt({ today, currency, ids: categoryIds, names: t.categories });
  return window.fishpocket.agent.run(prompt, { images: [photo], onProgress });
}

/// What the reply says:
/// - `{draft, complete: true}`: an amount was found; the rest may still be blank.
/// - `{draft, complete: false}`: nothing usable, or no amount; `draft` holds whatever was found.
/// - `{notReceipt: true, reason}`: the agent said the photo is not a receipt.
export function readReply(reply, { today, currency }) {
  const found = findObject(String(reply || ''));
  const blank = { amount: null, currency, date: today, category: 'other', merchant: '', note: '', items: [] };
  if (!found) return { draft: blank, complete: false, anything: false };
  const pick = (...keys) => {
    for (const key of keys) if (found[key] != null && found[key] !== '') return found[key];
    return undefined;
  };
  const rawTotal = pick('total', 'amount', 'total_amount', 'totalAmount', 'paid', 'sum');
  const amount = toAmount(rawTotal);
  if (found.error && (amount == null || amount <= 0)) {
    return { notReceipt: true, reason: typeof found.error === 'string' ? found.error.trim() : '', draft: blank, complete: false };
  }
  const words = (value) => (typeof value === 'string' ? value.trim() : '');
  const items = Array.isArray(found.items)
    ? found.items
        .slice(0, 60)
        .map((item) =>
          item && typeof item === 'object'
            ? { name: words(item.name ?? item.item ?? item.description), amount: toAmount(item.amount ?? item.price ?? item.total) }
            : { name: words(item), amount: null },
        )
        .filter((item) => item.name)
    : [];
  const draft = {
    amount: amount != null && amount > 0 ? amount : null,
    currency: toCurrency(pick('currency')) || (typeof rawTotal === 'string' && symbolCurrency(rawTotal)) || currency,
    date: toDay(pick('date')) || today,
    category: toCategory(pick('category'), t.categories) || 'other',
    merchant: words(pick('merchant', 'store', 'shop', 'vendor')),
    note: words(pick('note')),
    items,
  };
  return { draft, complete: draft.amount != null, anything: !!(draft.amount != null || draft.merchant || items.length) };
}

const symbolCurrency = (text) => {
  const symbol = /NT\$|HK\$|US\$|S\$|A\$|C\$|[¥￥€£₩$฿]|元|円|원/.exec(text);
  return symbol ? toCurrency(symbol[0]) : null;
};

/// The first JSON object in the text that looks like the answer: in a code block, the whole
/// text, or any `{…}` in it. Smart quotes and trailing commas are forgiven.
function findObject(text) {
  const candidates = [];
  for (const match of text.matchAll(/```[a-zA-Z]*\s*([\s\S]*?)```/g)) candidates.push(match[1]);
  candidates.push(text);
  for (let start = text.indexOf('{'); start >= 0; start = text.indexOf('{', start + 1)) {
    const end = closingBrace(text, start);
    if (end > start) candidates.push(text.slice(start, end + 1));
  }
  const objects = candidates.map(parse).filter(Boolean);
  const answer = (object) => ['total', 'amount', 'total_amount', 'totalAmount', 'error'].some((key) => key in object);
  return objects.find(answer) || objects[0] || null;
}

function parse(text) {
  const trimmed = text.trim();
  if (!trimmed) return null;
  for (const attempt of [trimmed, trimmed.replace(/[“”]/g, '"').replace(/,\s*([}\]])/g, '$1')]) {
    try {
      let value = JSON.parse(attempt);
      if (Array.isArray(value)) value = value[0];
      if (value && typeof value === 'object' && !Array.isArray(value)) return value;
    } catch {}
  }
  return null;
}

/// Where the `{` at `start` closes, minding strings; -1 if it does not.
function closingBrace(text, start) {
  let depth = 0;
  let quoted = false;
  for (let i = start; i < text.length; i++) {
    const char = text[i];
    if (quoted) {
      if (char === '\\') i++;
      else if (char === '"') quoted = false;
    } else if (char === '"') quoted = true;
    else if (char === '{') depth++;
    else if (char === '}' && --depth === 0) return i;
  }
  return -1;
}

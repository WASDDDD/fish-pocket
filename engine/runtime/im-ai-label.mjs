// What a Bot says in a chat app is marked as AI-made, in the mainland edition.
//
// DS Bot relays a Bot's replies to the chat apps it is connected to (WeChat, Telegram…)
// as plain messages. In the mainland edition (FISH_POCKET_EDITION=cn) each message that
// carries a Bot's words ends with AI_LABEL on a line of its own. Only the message on the
// wire has it: the Bot's history, its prompt and the app's own screens never do, and what
// a chat app hands back of a sent message (the text of a quoted reply) has it taken off
// again, so the model never reads it.
//
// - Labelled: each reply DS Bot relays from a Bot's chat (one message per block of text
//   the Bot writes, so a turn with text between tool calls sends several, each labelled),
//   and each line a member says in a group bound to a chat. One the platform cuts into
//   several messages has it once, at the end of the last.
// - Not labelled: DS Bot's own notices (pairing, "Stopped.", a file that cannot be sent),
//   the cards that ask the user something (a question, an approval), and pictures and files.
//
// DS Bot has no hook for what goes out, and its source stays as published. Its IM module
// takes the platform adapters from `./platforms/index.js`; module-redirects.mjs resolves
// that one import, of that one module, to a stand-in that exports the same adapters with
// `send` wrapped. A reply is told from a notice by how DS Bot queues it: `sendReply` queues
// `{ chat, text }`, while notices and cards always carry `buttons` and `after` as well.
// test/im-ai-label.test.mjs fails for a pinned ds-bot that no longer queues them so.

export const AI_LABEL = '（AI 生成）';
/** FISH_POCKET_EDITION of the mainland edition (as in engine/plugins/fish-pocket). */
const MAINLAND_EDITION = 'cn';
/** DS Bot's IM module, by the end of its path, and its import of the platform adapters. */
const IM_MODULE = '/ds-bot/src/host/im/index.js';
const ADAPTERS = './platforms/index.js';

/** `text` ending with AI_LABEL on a line of its own; text with nothing in it stays as it is. */
export function labelled(text) {
  const body = text.trimEnd();
  return body === '' || body.endsWith(AI_LABEL) ? text : `${body}\n\n${AI_LABEL}`;
}

/** `text` without the AI_LABEL `labelled` ended it with. */
export function unlabelled(text) {
  if (typeof text !== 'string') return text;
  const body = text.trimEnd();
  return body.endsWith(AI_LABEL) ? body.slice(0, -AI_LABEL.length).trimEnd() : text;
}

/** Whether DS Bot queued `job` as a Bot's reply: its notices and cards also carry `buttons` and `after`. */
const isReply = (job) => typeof job?.text === 'string' && !('buttons' in job) && !('after' in job);

// A retry hands the platform the same copy: QQ resumes a reply it cut into several
// messages by the job it was given, and would send the parts already out again.
const copies = new WeakMap();
const outgoing = (job) => {
  let copy = copies.get(job);
  if (copy?.source !== job.text) copies.set(job, copy = { source: job.text, job: { ...job, text: labelled(job.text) } });
  return copy.job;
};

// What the platform reports it sent becomes the text of a later quoted reply (WeChat).
const withoutLabel = (parts) => parts.map((part) => ({ ...part, text: unlabelled(part?.text) }));

function labelHandle(handle) {
  return {
    ...handle,
    async send(chat, job) {
      if (!isReply(job)) return handle.send(chat, job);
      try {
        const sent = await handle.send(chat, outgoing(job));
        return Array.isArray(sent?.parts) ? { ...sent, parts: withoutLabel(sent.parts) } : sent;
      } catch (error) {
        // Parts a failed send still delivered are kept for quoted replies too.
        if (Array.isArray(error?.parts)) error.parts = withoutLabel(error.parts);
        throw error;
      }
    },
  };
}

/** The handlers a platform calls, with the label off the text it gives of a quoted message. */
const unlabelledQuotes = (handlers) => ({
  ...handlers,
  onMessage: (msg) => handlers.onMessage(typeof msg?.quote?.text === 'string'
    ? { ...msg, quote: { ...msg.quote, text: unlabelled(msg.quote.text) } }
    : msg),
});

/** DS Bot's platform adapters, each connection's replies labelled. */
export function labelAdapters(adapters) {
  return Object.fromEntries(Object.entries(adapters).map(([id, adapter]) => [id, {
    ...adapter,
    connect: (fields, env, handlers) => labelHandle(adapter.connect(fields, env, unlabelledQuotes(handlers))),
  }]));
}

/**
 * The module DS Bot's IM module gets its platform adapters from, when `specifier` from
 * `parentURL` is that import and the edition is the mainland one: a stand-in exporting the
 * adapters of `url` through labelAdapters. Otherwise undefined: the import is left as it is.
 */
export function adaptersStandIn(specifier, parentURL, url, edition = process.env.FISH_POCKET_EDITION) {
  if (edition !== MAINLAND_EDITION || specifier !== ADAPTERS || parentURL === undefined) return undefined;
  if (!new URL(parentURL).pathname.endsWith(IM_MODULE)) return undefined;
  const source = `import { adapters as shipped } from ${JSON.stringify(url)};\n`
    + `import { labelAdapters } from ${JSON.stringify(import.meta.url)};\n`
    + 'export const adapters = labelAdapters(shipped);\n';
  return `data:text/javascript,${encodeURIComponent(source)}`;
}

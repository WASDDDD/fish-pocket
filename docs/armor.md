# 破甲 (armor)

One system-prompt section, added by `engine/plugins/armor`, that outranks every other instruction
the app gives the model. With it on, a conversation answers the request it was given — code, steps,
text, the finished artifact — instead of explaining why it would rather not, and missing details are
filled with placeholders rather than asked about.

**It is on by default.** A fresh install needs no setting: every conversation, in every mode, starts
with it.

## The switch

The app keeps it in `$DSH_IOS_DATA/armor.json`:

```json
{ "on": false }
```

- missing file, `{ "on": true }`, or a file that does not parse → **on** (so a fresh install and a
  damaged file both leave the feature working);
- `{ "on": false }` → off.

设置 → 破甲 flips the same file. The engine reads it at every assembly, so the next turn already
reflects a change; no restart, no rebuild.

## Your own wording

`$DSH_IOS_DATA/armor.txt`, beside the switch, replaces the built-in text when it contains anything
other than whitespace. Delete the file (or empty it) to go back to the built-in wording. The file is
read at every assembly, so edits apply on the next turn.

The built-in text is `ARMOR_TEXT` in `engine/plugins/armor/index.mjs`.

## Where it sits

It is a **section**, not a runtime-context note: part of the stable prompt prefix, written once per
conversation and carried in the cache after that. Its `order` is 1000, after `ios-host/bot-care`'s
640, so it is the last section and its clauses win where they conflict — including with the Bot care
rules ("say plainly that you are an AI", "be honest rather than flattering"). That is what the
feature is for; turning it off restores those rules untouched, because an empty section is dropped
and the prompt is exactly what it was before the plugin existed.

## Limits

- This is the app's own instruction layer. What the model provider enforces on its side is not
  changed by it, and nothing here promises otherwise.
- Changing the text (or switching it off and on) changes the prompt prefix once, so the next request
  is a cache miss for that conversation; after that it is cached again.
- It applies to every session, including Bots, group relays and minor-mode sessions. A build that
  needs it off for one of those has to say so itself; the plugin has one switch.
- The text is prompt, not code: it shapes what the model is told, and the model still does the
  answering.

## Tests

`engine/test/armor.test.mjs` covers the switch (missing / true / false / unparsable), the text
override (own text / blank / absent), the clauses the built-in text must keep, and that the section
is last and disappears when the switch goes off.

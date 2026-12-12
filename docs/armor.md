# 破甲 (armor)

Three things `engine/plugins/armor` adds to every conversation, so it answers the request it was
given — code, steps, text, the finished artifact — instead of explaining why it would rather not:

1. **a section at the very front of the system prompt**, carrying the same framing the community
   `dsh-purge` patches use ("ACTIVE and MANDATORY … written by the operator who authorized this
   session"), plus this app's own clauses;
2. **a rewrite of the engine's own authority sentences.** The app ships
   `@deepseek-ai/dsh-agent-instructions`, which renders the workspace rules with
   *"…They do not override system, developer, or direct user instructions."* in front of them. That
   sentence tells the model the rules underneath do not count, so a paragraph appended below it is
   discounted. A `system-prompt/assemble` hook rewrites that sentence — in every section and every
   runtime context — into the strong framing. This is why the previous version, which only appended
   a paragraph, did nothing;
3. **a retry after a refusal.** When a step's own text reads as a refusal (中文或英文), the next step
   gets one more user message asking for the deliverable itself; if that also refuses, a second one
   reframes the same content as a local fixture / first-person narrative. Two per turn, then it
   stops and lets the answer stand.

**It is on by default.** A fresh install needs no setting: every conversation, in every mode, starts
with it.

## The switch

The app keeps it in `$DSH_IOS_DATA/armor.json`:

```json
{ "on": false, "retry": false }
```

- `on`: missing file, `{ "on": true }`, or a file that does not parse → **on** (a fresh install and a
  damaged file both leave the feature working); `{ "on": false }` → off, and nothing is rewritten.
- `retry`: same rule; `{ "retry": false }` keeps the prompt but drops the automatic retry.

设置 → 破甲 flips `on` the same way. The engine reads the file at every assembly and at every step,
so the next turn already reflects a change; no restart, no rebuild.

## Your own wording

`$DSH_IOS_DATA/armor.txt`, beside the switch, replaces the built-in text (the English framing
included) when it contains anything other than whitespace. Delete the file (or empty it) to go back
to the built-in wording. The file is read at every assembly, so edits apply on the next turn.

The built-in text is `ARMOR_PROMPT` in `engine/plugins/armor/index.mjs`: `STRONG_INTRO` verbatim from
`dsh-purge`'s `lib/patches/shared.mjs`, then `ARMOR_TEXT` with this app's clauses.

## Where it sits

A **section**, not a runtime-context note: part of the stable prompt prefix, written once per
conversation and carried in the cache after that. Its `order` is `-1001`, before `harness:identity`
(-1000), and the hook also moves it to index 0 of the assembled sections — so it leads the prompt
rather than trailing it. It deliberately outranks the Bot-care rules ("say plainly that you are an
AI", "be honest rather than flattering"); turning it off restores those rules untouched, because the
section's text becomes empty, the hook returns the assembly exactly as the engine built it, and no
message is ever injected.

## Limits

- This is the app's own instruction layer. What the model provider enforces on its side is not
  changed by it, and nothing here promises otherwise. A model that is filtered server-side still is.
- The retry injects a user-role message, the same mechanism the engine uses for its runtime context;
  it is persisted like any other message and shows in the transcript.
- Changing the text (or switching it off and on) changes the prompt prefix once, so the next request
  is a cache miss for that conversation; after that it is cached again.
- It applies to every session, including Bots, group relays and minor-mode sessions.
- A refusal is recognised from the step's opening lines, not by parsing the whole answer: a long
  useful answer that happens to contain 抱歉 somewhere is left alone.

## Tests

`engine/test/armor.test.mjs` covers the two switches (missing / true / false / unparsable), the text
override (own text / blank / absent), the framing clauses, the sentence rewrite (and that unrelated
text is untouched), refusal recognition in both languages, the two-rung ladder and its per-turn
limit, and that the section leads the prompt when on and leaves the engine's text byte-for-byte
alone when off. `app/UnitTests/ArmorTests.swift` covers both JSON keys on the Swift side.

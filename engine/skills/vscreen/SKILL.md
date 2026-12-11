---
name: vscreen
description: Use the virtual screen — a second Android screen that runs on another phone, out of the user's way — with the `vscreen` command, to open apps there, tap and type into them, read the picture it returns, and move an app back to the user's own phone when a step needs them. Load this skill before running `vscreen`.
---

`vscreen` is a shell command (run it through `bash`) that drives this conversation's **virtual
screen**: an Android phone running [Agent-VScreen](https://github.com/kilolonion/agent-vscreen),
which owns a hidden display. Apps you launch there do not appear on the phone in the user's hand,
so they can keep using it while you work.

This app does not draw the screen and does not run the apps. It writes one command line per
action, sends it to the host's HTTP API, and hands you back the host's words, the elements it
found, and a picture.

`vscreen --help` lists every action; `vscreen help ACTION` gives one action's arguments. Required
arguments go in order, the rest as `--name value`.

## Read the picture, then act

- `vscreen look` returns a picture and the elements on it. **You can see the picture** — that is
  how you find out what is on the screen. Do this before choosing what to tap.
- Elements come back as a list of `n`, `text`, `desc`, `x`, `y`, `clickable`. `n` is the host's
  node number, so `act "tap #n"` taps it exactly; `x y` are pixels from the screen's top left.
- Coordinates are the host's pixels, which `look` also reports as `size`. The picture you get is
  scaled down for reading — do not measure it and multiply; use the element coordinates.

## The nine actions

- `vscreen launch 设置` opens an app by the name the user says, or by package
  (`vscreen launch com.android.settings`). `--reuse` brings an existing task forward instead of
  starting a second one. The answer is a picture plus elements — you do not need a `look` after it.
- `vscreen act 'tap 搜索; type 蓝牙; key enter'` runs steps in one call: `tap <text|#n|x y>`,
  `type <text>`, `swipe <方向>`, `key <back|home|recents|enter>`, `wait <时长>`. Add
  `--stop 'text:到货'` to keep watching until something appears, and `--keep notify|wake` to say
  what should happen when it does.
- `vscreen look` again, any time. `--region 0,0,540,1200` zooms into one area when the screen is
  dense.
- `vscreen collect --pages 5` pages through a long list and returns every row, de-duplicated —
  orders, chat history, search results. Cheaper and more complete than looking at five pictures.
- `vscreen tasks` lists the apps open on the screen, which one is in front.
- `vscreen handoff out` moves an app from the hidden screen onto the user's own phone, at the same
  page. Use it when a step needs the user in person: a password, an SMS code, a face, a scan, a
  payment confirmation. `handoff in` takes an app they were using onto the hidden screen.
- `vscreen ask '点哪一个'` asks the user to point at something inside the screen's picture, when
  several candidates look alike.
- `vscreen status` says whether the host is ready — service, permissions, screen built. `codes`
  is the host's whole table of error codes when you want to read it.

## When a run stops, read `next` — do not retry blindly

Every answer carries `ok`, and when `ok` is false it also carries `code` and `next`:

- `look` — see the screen before trying again (the page moved, or something unexpected appeared).
- `fix_command` — the command was wrong; the `text` says which step.
- `ask_user` — the screen is ambiguous; ask which one they mean (`vscreen ask`).
- `user_on_phone` — only the user can do this (password, code, face); `handoff out` and tell them.
- `retry_later` — the screen is busy or animating; wait, then `look` again.

Notes come back with the answer as `notes`; they explain what the host noticed.

## The user is watching

The same screen is on 工作台 → 虚拟屏, and the host's floating window lets the user take over at
any moment. If they do, your next call answers `CONTROL_CHANGED`, or `USER_STOPPED` if they pressed
stop — stop acting and say what you were doing. Read `look` again after they hand it back.

## Before a host is set

Until the user points the app at a host (工作台 → 虚拟屏 → the gear: the address, and a token or a
pairing code), every action answers with that instead of pretending. Say so plainly and tell them
where the gear is; do not try to start a host yourself.
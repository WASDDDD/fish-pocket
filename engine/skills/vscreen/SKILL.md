---
name: vscreen
description: Use the virtual screen — a second phone that runs somewhere else, with real apps on it — to open apps, tap, type and read the screen as a picture with the `vscreen` command. Load this skill before running `vscreen`.
---

`vscreen` is a shell command (run it through `bash`) that drives this conversation's **virtual
screen**. It answers to two things, and they are not the same:

- **A device** (the default, and what "虚拟屏" means to the user): a real Android running somewhere
  else — a headless one on a server, or a spare phone on a charger. Real apps, real taps, its own
  screen. Nothing you do on it appears on the phone in the user's hand, which is why it is usable
  while they do something else.
- **A canvas**: HTML you write, rendered by the app itself. Fast and exact for a form or a chart,
  but it is not a phone and runs no apps.

`vscreen --help` lists every action; `vscreen help ACTION` gives one action's arguments. Required
arguments go in order, the rest as `--name value`. Objects and arrays are quoted JSON.

## On the device

- `vscreen state` first: it answers with the device, its **pixel size**, and the app in front. Every
  coordinate you pass is in those pixels, from the device's top left.
- `vscreen capture` returns a picture of the screen and you can see it — that is how you find out
  what is on it. There is no accessibility tree on the other end and no DOM, so look at the picture
  and work in coordinates; do not guess what is where.
- `vscreen apps` lists the installed packages (`--query xhs` to filter). `vscreen launch
  com.xingin.xhs` opens one the way tapping its icon would. `vscreen home` / `back` / `recents` are
  the three buttons at the bottom of every Android.
- `vscreen tap 540 1600` taps; `vscreen swipe 540 1800 540 600 --duration 300` scrolls. Tap a field
  before `vscreen text 'hello'` — typing goes to whatever has focus. `vscreen key enter` submits,
  `--key back` and the other keys are in `vscreen help key`.
- The user is watching the same screen under 工作台 → 虚拟屏 and can tap it themselves, so read
  `state`/`capture` again before acting on what you last saw.
- Before the user has pointed the app at a host, every action answers with that instead of
  pretending. `vscreen connect --url http://192.168.1.20:8787 --token …` sets and checks it.

## On the canvas

- Laid out in **CSS pixels**, 393 x 852 unless `show` passes `--width`/`--height`.
- `vscreen show '<h1>Hi</h1>'` puts HTML on it; scripts run, so it can be interactive.
- `vscreen read` answers with its text and size (`--selector` narrows it); `vscreen inspect '.row'
  --styles '["height","display"]'` measures up to 20 matches.
- `vscreen click 120 340` or `--selector '#go'`; `vscreen type 'hello' --selector 'input[name=q]'
  --enter true`; `vscreen eval 'return document.title'` for anything else (an async function body,
  `arg` holds `--argument`).
- `vscreen screenshot` photographs the canvas (`--fullPage true` for the whole document).

Pictures need a model that takes images; without one, save them with `--out screen.jpg` and read the
file later, or use `read`/`inspect` for numbers. Use `browser` instead when a real site, a login or
the user's cookies are involved — the virtual screen has neither.

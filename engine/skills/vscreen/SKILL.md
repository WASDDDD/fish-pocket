---
name: vscreen
description: Use the conversation's virtual screen — a display the app renders — to build an interface in HTML, click and type in it, and read it back as text or a picture. Load this skill before running the `vscreen` command.
---

`vscreen` is a shell command (run it through `bash`) that drives this conversation's **virtual screen**: a WKWebView the app owns and renders, where you write the HTML yourself. It is not the browser and cannot become one — nothing in it is signed in to anything, its storage goes away with the screen, and a link that would leave it is refused — so use it for what you build: a form to fill in, a chart, a small interface, a page laid out exactly so you can photograph it. Use `browser` instead when a real site, a login or the user's cookies are involved.

`vscreen --help` lists the actions; `vscreen help ACTION` gives an action's arguments. Required arguments go in order, the rest as `--name value`. Objects and arrays are quoted JSON: `vscreen eval 'return 1' --argument '{"a":1}'`.

- The screen is laid out in **CSS pixels**, the same on every phone: 393 x 852 unless `show` passes `--width` and `--height`. Coordinates are in those pixels from the top left, so a click lands where you measured it, not where the phone's screen says.
- `vscreen show '<h1>Hi</h1>'` puts HTML on it — a fragment or a whole document; either way it lands in a page that already sets the viewport and a base style (system font, no body margin, `box-sizing: border-box`). Scripts in it run, so the screen can be interactive.
- `vscreen read` answers with its text and size; `--selector` narrows it to one element. `vscreen inspect '.row' --styles '["height","display"]'` measures up to 20 matches — for why something is the wrong size or in the wrong place.
- `vscreen click 120 340` or `vscreen click --selector '#go'` clicks; `vscreen type 'hello' --selector 'input[name=q]' --enter true` types, sending `input`/`change`, and submits the field's form when `enter`. Clicking a field first, then `type` without a selector, also works.
- `vscreen eval 'return document.querySelectorAll("li").length'` runs a script and answers with what it returns: the script is the body of an async function, `arg` holds `--argument`, and `await` works. It is the escape hatch for anything the other actions do not cover — geometry, scrolling, a canvas's `toDataURL()`.
- `vscreen screenshot` shows the screen as an image (`--fullPage true` for the whole document, not just the part that fits). It needs a model that takes images; without one, save it with `--out screen.jpg` and look at it later, or use `inspect`/`eval` to get numbers instead.
- The user can watch the same screen under 工作台 → 虚拟屏 while you work, and can type in it themselves; what you do next is worked out against the document as it stands, not against what you last drew.

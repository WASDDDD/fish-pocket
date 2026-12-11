# The virtual screen

A phone screen that is **not the phone in your hand**: a real Android running somewhere else,
pictured live in the app, tapped by the user and by the agent, with real apps on it. Under
工作台 → 虚拟屏 the user watches that screen; the agent drives the same one through the `vscreen`
command.

```
iPhone (this app)                          host (`host/vscreen/`)
┌────────────────────────┐   MJPEG/HTTP   ┌───────────────────────────────┐
│ 虚拟屏 · 设备            │ ◄──────────────│ server.mjs                    │
│  DeviceScreenView       │                │  GET /stream   GET /screenshot│
│  taps → device pixels   │ ──────────────►│  POST /op {tap, text, launch…}│
│ VScreenAgent            │                │        │ adb                  │
│  └ DshVScreenBridge     │◄── `vscreen` ──│        ▼                      │
└────────────────────────┘   the command   │  redroid, or a spare phone    │
                                            └───────────────────────────────┘
```

iOS cannot host another app's interface inside this app — there is no `VirtualDisplay` and no
accessibility injection, and the store would not allow it — so "a screen that is not your screen"
has to mean "a screen somewhere else". `host/vscreen/` in this repository is that somewhere else;
`docs/native-services.md` §5 is the seam both halves of the screen use.

## Two things answer to the name

| | 设备 (device) | 画布 (canvas) |
| --- | --- | --- |
| what is on it | a real Android's screen | HTML the agent handed it |
| apps | yes, real ones | none — it is not a browser |
| where it lives | the host, over HTTP | a `WKWebView` in this app |
| coordinates | the device's pixels, from `state` | CSS pixels, 393 x 852 by default |
| the user's screen | untouched | untouched |
| owner | `DeviceScreen`, one per conversation, in `VScreenDeviceStore` | `VScreenPage`, one per conversation, in `VScreenStore` |

The picker remembers which one is showing (`dsh.vscreen.mode`); the default is the device, because
that is what the user means by 虚拟屏.

## The device half

- `app/DshIOS/VScreen/VScreenDeviceCatalog.swift` — the device's actions and their arguments:
  `connect`, `state`, `tap`, `swipe`, `text`, `key`, `launch`, `apps`, `capture`, `home`, `back`,
  `recents`. Names never collide with the canvas's (`tap` vs `click`), so both halves are offered
  by one capability.
- `app/DshIOS/VScreen/VScreenHost.swift` — the address and token, remembered in the app's defaults
  (`dsh.vscreen.host`), and the three HTTP calls (`/health`, `/op`, `/screenshot`). Errors come back
  as the host's own sentence.
- `app/DshIOS/VScreen/DeviceScreenView.swift` — the stage. The picture is the host's MJPEG stream
  in a plain `<img>`; the stage is sized to the device's aspect so a finger position maps to the
  same point in the device's pixels, and a drag becomes `swipe` rather than a tap.
- `app/DshIOS/VScreen/VScreenHostEditor.swift` — 齿轮: address, token, 测试连接. `/health` is the
  one endpoint that needs no token, so the test can say whether the address or the token is wrong.
- `VScreenAgent.perform` routes by name **before** it creates a canvas page, so a conversation that
  only ever tapped a device never grows an empty `WKWebView`.

The host is deliberately thin: `adb` does the work (`input tap`, `screencap`, `am start`), and
`screenrecord` → `ffmpeg` makes the stream. There is no agent running on the Android, so nothing
there needs to be installed or trusted beyond adb.

## The canvas half

`VScreenPage` is a `WKWebView` in a holder `UIView`. The holder is what the workbench shows; when
no tab is showing it, the holder sits behind the window's content (`attach()`), because a web view
that is not in a window does not lay out and cannot be read. Operations are serialised through a
tail task — two at once would read, or click, a screen the other is changing — and each JavaScript
call has a deadline, so a script that never settles cannot hold the conversation.

The helper (`window.__vscreen`) is injected into its own content world (`dsh-vscreen`), so a
document cannot see it or shadow it. Clicks are dispatched as the full pointer/mouse sequence
after `elementFromPoint`; typing goes through the native value setter so a framework's own
listeners see it, then `input`/`change`, and Return submits the field's form.

Screenshots use `WKSnapshotConfiguration`; `fullPage` measures the document, lays the screen out at
its whole height for the picture and puts it back afterwards.

Either half's picture comes back as base64 and the engine's tool puts it in the attachment store,
which is how it reaches the model — the same path the browser's screenshots take.

## The command and the tool

- `engine/plugins/vscreen/index.mjs` — the `vscreen` tool, shaped from the app's catalog
  (`describe('vscreen')`, which is `VScreenCatalog.dictionary`: both halves), registered through
  `registerDeviceTools` so it is reachable from the command and never listed to the model. A
  picture is refused up front when the conversation's model cannot see images.
- `engine/runtime/vscreen-cli.mjs` — the `vscreen` shell command: a command line parsed against
  the same catalog, handed to the tool, and `--out` writing the picture through the shell's
  filesystem.
- `engine/runtime/shell.mjs` adds it next to `browser`; `engine/ios.patch.yml` inserts
  `./plugins/vscreen/index.mjs` next to the `ios-native` plugin.
- `engine/skills/vscreen/SKILL.md` — what the model reads before using it.

## Limits

- One device screen and one canvas per conversation; at most two device screens and four canvases
  are kept at once, and the one the workbench is showing is the last to go.
- The device half needs a host the user set up. Without one, every action answers with that.
- The stream is MJPEG at 8 fps and 540 px wide (~0.3 MB/s) — sharp enough to see, not to read a
  paragraph of small text; `capture` is the full-resolution picture, and the agent should use it
  when it needs to read.
- `screenrecord` stops after three minutes; the app reconnects, the host does not pretend.
- A public host over plain HTTP is blocked by App Transport Security unless it is https; LAN
  addresses and `NSAllowsLocalNetworking` are fine.
- No PDF, no downloads, no tabs, no cookies on the canvas; the device has whatever its own apps do.

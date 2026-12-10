# The virtual screen

A display the agent draws on: a `WKWebView` the app owns, one per conversation, filled with HTML
the model writes, then measured, clicked, typed into and photographed. The user watches the same
screen under Workbench → 虚拟屏.

It is deliberately **not** the browser (`docs/native-services.md` §5 describes the seam both use).
What separates them:

| | browser | virtual screen |
| --- | --- | --- |
| what is on it | pages the user navigated to, with their sign-ins | HTML the agent handed it |
| storage | shared, persistent, the user's | non-persistent, per screen, thrown away |
| navigation | anywhere the user can go | refused: a link or redirect out does not follow |
| who owns it | `BrowserModel`, one per conversation, in the workbench | `VScreenPage`, one per conversation, in `VScreenStore` |
| audit | recorded as a device capability | recorded as a device capability |

## The seam

Exactly the browser's shape, because that is the shape the addon already knows:

1. `native/ios-native/DshVScreenBridge.h` — `@protocol DshVScreenProviding` with `catalog` and
   `performOperation:arguments:completion:`, plus `DshVScreenSetProvider`, `DshVScreenCatalog`
   and `dsh_native_vscreen`.
2. `native/ios-native/caps_vscreen.m` — a shim and nothing else: a serial queue around the
   provider, a check that the call names its conversation, and a sentence when no provider has
   registered (the app's Swift side always does, before the engine starts).
3. `native/ios-native/ios_native.m` — one row in `CAPABILITIES`:
   `{"vscreen", dsh_native_vscreen, {NULL}, NULL, {NULL}, false, DshVScreenCatalog}`. Empty `ops`
   and a `catalog` function, as `browser` has: the actions come from the app, not from a table
   compiled into the addon. No system permission, no write operations, not app-gated: a screen
   touches nothing of the user's.
4. `app/DshIOS/VScreen/VScreenAgent.swift` — the provider. `install()` is called from
   `NodeEngine.swift` next to `BrowserAgent.install()`, before the engine starts.

A new screen ability is written in two places and nowhere else: `VScreenCatalog.swift` (the
action and its arguments — the engine builds its command and tool from that list, and the
arguments are checked against it before anything moves) and `VScreenPage.swift` (what it does).

## The page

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
its whole height for the picture and puts it back afterwards. A picture comes back as base64 and
the engine's tool puts it in the attachment store, which is how it reaches the model — the same
path the browser's screenshots take.

## The command and the tool

- `engine/plugins/vscreen/index.mjs` — the `vscreen` tool, shaped from the app's catalog
  (`describe('vscreen')`), registered through `registerDeviceTools` so it is reachable from the
  command and never listed to the model. A picture is refused up front when the conversation's
  model cannot see images.
- `engine/runtime/vscreen-cli.mjs` — the `vscreen` shell command: a command line parsed against
  the same catalog, handed to the tool, and `--out` writing the picture through the shell's
  filesystem.
- `engine/runtime/shell.mjs` adds it next to `browser`; `engine/ios.patch.yml` inserts
  `./plugins/vscreen/index.mjs` next to the `ios-native` plugin.
- `engine/skills/vscreen/SKILL.md` — what the model reads before using it.

## Limits

- One screen per conversation, kept until the conversation ends; at most four are kept at once,
  and the one the workbench is showing is the last to go.
- A document may still reference external images or fonts; it carries no credentials and stores
  nothing, so what that leaks is a request, not an identity.
- No PDF, no downloads, no tabs, no cookies, no `localStorage` that outlives the screen.

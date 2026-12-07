# The Mini App SDK

`window.fishpocket`, version 1.1. It is in every page of a Mini App before the app's own scripts, in Fish Pocket only: anywhere else it is missing. Each method's version and what it needs are listed in `/opt/dsh/nodejs-project/skills/mini-apps/sdk.json`, which the checker reads.

## app.json

```json
{
  "name": "天气日记",
  "icon": "🌤️",
  "color": "#3FA9F5",
  "sdk": "1.1",
  "permissions": {
    "location": "记下写日记时所在的城市",
    "calendar": "在日记旁边显示当天的日程"
  }
}
```

- `sdk`: the version the app was written for: `"1.1"` for a new app. A Fish Pocket older than that shows an update screen instead of the app. 1.1 added `images` to `agent.run` and `agent.start`, and `agent.reply`; an app that uses none of them still works with `"1.0"`.
- `permissions`: each capability the app uses, with one sentence the user reads on the card that asks them (in the user's language; or `{"zh-Hans": …, "en": …}` by language). `location` for `location.getCurrent` and `navigator.geolocation`; `calendar` for `calendar.getEvents`; `camera` for `getUserMedia` video; `microphone` for `getUserMedia` audio; `photos` for `photos.save`. `calendar.addEvent` and `camera.scanCode` need none: the user sees the system's editor or the scanner and decides there. Vibration, keeping the screen on and the motion sensors need none either.

## Calling

Every method returns a promise. A failure is a `fishpocket.FishPocketError` with a `code`:

| code | meaning |
| --- | --- |
| `invalid-argument` | a bad argument; the message says which |
| `not-declared` | the capability is not under `permissions` in app.json |
| `denied` | the user said no (on the card, or in iOS Settings) |
| `unavailable` | not here: outside Fish Pocket, in the agent's browser, or the device cannot |
| `not-found` | no such session |
| `too-large` | a stored value over 10 MB |
| `invalid-data` | a data file that is not valid JSON |
| `engine-unavailable` | the agent did not start in time |
| `turn-failed` | the agent's turn ended in an error |
| `unsupported` | a method this Fish Pocket does not have |
| `failed` | anything else; the message says what |

A user who cancels (closes the scanner, cancels the editor) is not an error: the method resolves `null`.

`fishpocket.canUse('location.getCurrent')` says whether a method can work here: declared, and not in the agent's browser. It does not ask the user.

## storage

Values are anything JSON can hold. Keys are 1 to 128 letters, digits, `_`, `-` and `.`, not starting with `.` or `-`. Each key is the file `~/apps/<id>/.data/<key>.json`.

- `storage.get(key)`: the value, or `null` when there is none.
- `storage.set(key, value)`: stores it, replacing the file whole.
- `storage.remove(key)`.
- `storage.keys()`: every key, sorted.
- `storage.onChange(fn)`: `fn({key, value})` when a key changed outside this page, `value` null when it was removed; returns a function that stops it. The page's own writes are not echoed back.

Keep one key per thing the user keeps (`entries`, `settings`), not one per item: the agent reads and changes the files too, and a few well-named ones are easy to understand.

## agent

The messages go to you, in conversations of the app's own, listed with the user's under Mini Apps and in the app's ··· menu. Each message ends with a line naming the app and its folder, so the agent knows where it came from.

- `agent.run(prompt, {session, images, onProgress})`: sends the message and waits for the turn to end: `{session, reply}`, `reply` being the text of the answer's last part. Without `session` it starts a new conversation; with one this app started, it continues it. `onProgress(text, session)` gets the answer so far as it streams. A turn can take minutes; the page should show that it is waiting.
- `agent.start(prompt, {session, images})`: sends it and returns `{session}` once the agent has it. The work goes on after the page closes. Use it for work whose result is written into the app's data (`.data`), which the page reads the next time it opens or through `onChange`.
- `images` (SDK 1.1): up to 4 pictures sent with the message, each a `Blob` or `File` (a photo from `<input type="file" accept="image/*" capture="environment">`), a `<canvas>`, or a URL the page can fetch. They arrive as JPEG, at most 2048 px on the long side. Whether the agent can look at them depends on the model the user chose; Fish Pocket's default model can. The pictures stay in that conversation only: to keep one, the page stores it itself (a small `toDataURL` thumbnail in storage is fine).
- `agent.reply(session, {onProgress})` (SDK 1.1): the answer in one of this app's conversations: `{session, reply}`, as `agent.run` gives it. While a turn is going, or the last message has no answer yet, it waits for it. A page closes whenever the user leaves it, and an `agent.run` still waiting then gets no answer: for anything slow (reading a photo, searching), `start` it, keep `{session}` in storage, then `reply(session)`; when the page opens again with a session still kept, call `reply` again and pick the answer up.
- `agent.sessions()`: this app's conversations, newest first: `[{session, title, updatedAt, running}]`, `updatedAt` in milliseconds.
- `agent.open(session)`: closes the app and shows that conversation.

## location

- `location.getCurrent({accuracy})`: `{latitude, longitude, accuracy, altitude, timestamp}`; `accuracy` in metres, `timestamp` in milliseconds. `{accuracy: 'precise'}` asks for the exact position; the default, `'approximate'`, is enough for a city or the weather.
- `navigator.geolocation.getCurrentPosition` goes through the same card. `watchPosition` gives one reading: an app does not follow the position.

## calendar

- `calendar.getEvents({from, to})`: the events between two times (a `Date`, milliseconds, or a date string): `[{id, title, start, end, allDay, calendar, location, notes}]`, `start` and `end` as ISO 8601 text. At most 200; keep the range to what is shown.
- `calendar.addEvent({title, start, end, allDay, location, notes})`: opens the system's event editor filled in. `{id}` when the user adds it, `null` when they cancel. Without `end` the event is an hour long.

## camera

- `camera.scanCode()`: the scanner over the app: `{text, format}` for the first QR code or barcode it reads, `null` when the user closes it. `format` is like `qr`, `ean13`. It only reads codes; it does not take photos. The first time, iOS asks whether Fish Pocket may use the camera; a no throws `denied`.
- `navigator.mediaDevices.getUserMedia({video: true})` works after the card. To take a picture from it, draw the `<video>` onto a `<canvas>` and use `canvas.toBlob`.

## microphone

- `navigator.mediaDevices.getUserMedia({audio: true})` works after the card. Asking for `{video: true, audio: true}` needs both `camera` and `microphone`, and both cards come first. Record with `MediaRecorder` (on iOS it records `audio/mp4`), or measure the level with Web Audio's `AnalyserNode`. During a Fish Pocket voice call it is refused (`NotAllowedError`). Stop the tracks when done, so the microphone is let go.

## photos

- `photos.save(source)`: saves one picture or video into the user's photo library. `source` is a `Blob` or `File`, a `<canvas>` (saved as PNG), or a URL the page can fetch (`data:`, `blob:`, a file of the app). `{saved: true}`, or `null` when the user turns it down at Fish Pocket's confirmation (shown only if they set photo writes to ask first). Pictures are any format iOS opens (JPEG, PNG, HEIC, GIF, WebP); SVG is not one, so draw it onto a canvas first. Videos are `video/*` blobs (MP4, MOV). At most 50 MB. The app cannot read the library: to let the user pick photos, use `<input type="file">` (below).

## device

- `vibrate.short(style)`: one tap of haptic feedback: `'light'`, `'medium'` (the default) or `'heavy'`. For a press, a hit in a game, a step done.
- `vibrate.long()`: one long vibration, about 0.4 s, like a call coming in. Keep it for what the user must notice.
- Neither throws on a device without a vibration motor (iPad); nothing happens.
- `screen.keepOn(on)`: `true` keeps the screen from dimming and locking while the app is open (a timer, a recipe, a game watched without touching); `false` lets it sleep again. It ends by itself when the app closes or reloads.
- Motion sensors: `DeviceMotionEvent` and `DeviceOrientationEvent`, nothing to declare. On iOS, call `DeviceMotionEvent.requestPermission()` from a tap first; in Fish Pocket it resolves `'granted'` without asking. Then listen for `devicemotion` (`rotationRate` from the gyroscope in degrees per second, `acceleration` and `accelerationIncludingGravity` in m/s²) or `deviceorientation` (`alpha`, `beta`, `gamma` in degrees).

## Not in the SDK

- Photos and files: `<input type="file" accept="image/*">` opens the system's picker, no permission needed. Add `capture="environment"` (or `"user"`) to open the system camera directly and take one photo; also no permission, the app gets only the photo the user keeps.
- Notifications, contacts, health and the rest of the phone: not available to an app. Ask the user to have you do it instead.

# vScreen host — a screen with no phone in front of it

Fish Pocket's 虚拟屏 is a **second screen the agent and you share**: it runs real Android apps
(小红书、微信、浏览器都行), you tap on it, the agent taps on it, and none of it takes over the
iPhone in your hand.

iOS cannot host another app's UI inside Fish Pocket — there is no `VirtualDisplay` and no
accessibility injection, and the App Store would not allow it either. So the screen lives
somewhere else and the picture comes to you: this directory is that "somewhere else".

```
Fish Pocket (iPhone)                      this host (Linux + KVM, or a spare Android phone)
┌──────────────────────┐   MJPEG / HTTP   ┌────────────────────────────────┐
│ 工作台 → 虚拟屏        │ ◄─────────────── │ server.mjs                     │
│  · live picture       │                  │  GET  /stream     (MJPEG)      │
│  · your taps          │ ──────────────►  │  POST /op         (tap, text…) │
│  · agent's taps       │                  │  GET  /screenshot (PNG)        │
└──────────────────────┘                  │        │ adb                   │
                                          │        ▼                       │
                                          │   redroid (Android 14, headless)│
                                          └────────────────────────────────┘
```

## What you need

- A Linux machine with **KVM** and **binder** (Ubuntu 22.04+ works: `sudo modprobe binder_linux`,
  and `binder_linux` is in `linux-modules-extra`). 4 vCPU / 8 GB RAM is comfortable.
- Docker + Docker Compose.
- That machine reachable from the phone: same Wi-Fi, a VPN, or a public address with TLS in
  front (see *Security* below).

**Docker Desktop on macOS / Windows will not work** — redroid needs a Linux kernel with binder;
there is no such kernel inside Docker Desktop's VM. Use a Linux box, a KVM VPS, or the
spare-phone route below.

## Run it

```bash
cd host/vscreen
cp .env.example .env
sed -i "s/^VS_HOST_TOKEN=.*/VS_HOST_TOKEN=$(openssl rand -hex 24)/" .env
docker compose up -d
curl -s localhost:8787/health          # {"ok":true,"model":"redroid","width":1080,…}
```

Then install an app in it like you would on a phone — either through the Play Store (add
`opengapps`/`microG` to the compose file) or by sideloading an APK:

```bash
adb connect localhost:5555
adb -s localhost:5555 install xhs.apk
```

In the app: **工作台 → 虚拟屏 → 齿轮** → 填 `http://<that machine>:8787` 和同一个 token →
「测试连接」→ 保存。画面上出现的就是那台 Android。

## Point it at a real phone instead

redroid is a convenience, not a requirement. Any Android with `adb` works — an old phone on a
charger is often better than a VM, because apps notice emulators less:

```bash
adb tcpip 5555
adb connect <phone-ip>:5555
VS_HOST_TOKEN=… ANDROID_SERIAL=<phone-ip>:5555 node server.mjs
```

The host needs `adb` and `ffmpeg` on `PATH` (Debian: `apt install android-tools-adb ffmpeg`).

## Endpoints

| | |
|---|---|
| `GET /health` | device model, Android version, pixel size, whether a stream is running. No token needed on purpose: it is what "测试连接" calls. |
| `GET /stream?fps=8&width=540` | `multipart/x-mixed-replace` of JPEG frames, straight from `screenrecord` → `ffmpeg`. ~0.3 MB/s at the defaults. |
| `GET /screenshot` | one PNG in base64 with its pixel size — what the agent's `vscreen capture` returns. |
| `POST /op {"op":"tap","x":540,"y":1200}` | `tap`, `swipe`, `text`, `key`, `launch`, `apps`, `home`, `back`, `recents`, `state`. |

Everything but `/health` needs the token, as `?token=` or `X-VScreen-Token`.

## Security

- The device behind this host is **fully driven** by anyone who has the token: it can install,
  read, and type into anything on it. Treat it like a phone you do not leave unlocked, and do not
  point it at a device that holds accounts you care about.
- Plain HTTP on a LAN is fine; over the internet put TLS in front (Caddy with a hostname, or a
  WireGuard/Tailscale link) — the token travels in a header, not in a URL, for `/op` and
  `/screenshot`.
- `VS_HOST_TOKEN` unset means "no auth"; the server says so on startup. Do not leave it that way
  on a reachable address.

## Troubleshooting

| Symptom | Cause |
|---|---|
| `no Android device on this host` | `adb devices` is empty — container not up yet, or `ANDROID_SERIAL` wrong. |
| black stream, `/health` fine | `screenrecord` refused (some devices need `--size`; add `-vf` scale instead) or `ffmpeg` missing in the host image. |
| `input text` types garbage | the string had shell metacharacters; the host escapes them, but a device with a non-QWERTY IME may still drop them. |
| taps land off-target | the app scales from the device's pixel size to the picture; if `wm size` reports an override, reset it: `adb shell wm size reset`. |
| stream stops after 3 minutes | `screenrecord --time-limit 180`; the app reconnects, the host does not try to be clever about it. |

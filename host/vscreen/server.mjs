#!/usr/bin/env node
// vScreen host: puts an Android device's own screen on the network, and takes taps for it.
//
// The app (Fish Pocket → 工作台 → 虚拟屏) shows `/stream` and calls `/op`; the agent reaches the
// same two through the `vscreen` command. Everything here is `adb` plus `ffmpeg` — no Android
// code, no custom agent on the device, so the "virtual screen" is a real Android, with real apps
// in it, that simply is not the phone you are holding.
//
//   VS_HOST_TOKEN=… node server.mjs            # listens on 8787
//   PORT=9000 VS_HOST_TOKEN=… node server.mjs
//
// Endpoints (all but /health need the token, as `?token=` or `X-VScreen-Token`):
//   GET  /health                 the device, its size, whether a stream is running
//   GET  /stream?fps=&width=     multipart/x-mixed-replace of JPEG frames
//   GET  /screenshot             one PNG, base64, with the device's pixel size
//   POST /op {"op":"tap",…}      tap, swipe, text, key, launch, apps, home, back, recents, state

import { createServer } from 'node:http';
import { execFile, spawn } from 'node:child_process';
import { promisify } from 'node:util';

const run = promisify(execFile);

const PORT = Number(process.env.PORT ?? 8787);
const TOKEN = process.env.VS_HOST_TOKEN ?? '';
const SERIAL = process.env.ANDROID_SERIAL ?? '';
const ADB = process.env.ADB ?? 'adb';
const FFMPEG = process.env.FFMPEG ?? 'ffmpeg';

/// adb, with the serial this host was pointed at (a container usually has exactly one).
function adb(args, options = {}) {
  const all = SERIAL === '' ? args : ['-s', SERIAL, ...args];
  return run(ADB, all, { maxBuffer: 64 * 1024 * 1024, ...options });
}

async function shell(command) {
  const { stdout } = await adb(['shell', command]);
  return stdout;
}

/// The device behind this host, or an error that says which piece is missing.
async function device() {
  let model = 'android';
  let android = '';
  let size = { width: 0, height: 0 };
  try {
    const { stdout: props } = await adb(['shell', 'getprop']);
    model = /\[ro\.product\.model\]: \[(.*?)\]/.exec(props)?.[1] ?? model;
    android = /\[ro\.build\.version\.release\]: \[(.*?)\]/.exec(props)?.[1] ?? android;
    const { stdout: wm } = await adb(['shell', 'wm', 'size']);
    const match = /(\d+)x(\d+)/.exec(wm);
    if (match) size = { width: Number(match[1]), height: Number(match[2]) };
  } catch (error) {
    throw new Error(`no Android device on this host: ${error.message}`);
  }
  if (size.width === 0) {
    // Some builds only answer `wm size` with "Physical size:"; fall back to the screenshot.
    size = { width: 0, height: 0 };
  }
  return { model, android, width: size.width, height: size.height, serial: SERIAL || 'default' };
}

/// `input text` takes spaces as %s, and every shell metacharacter has to survive adb's shell.
function inputText(text) {
  const escaped = text.replace(/([\\'"`$&|;<>()*?[\]{}!#~])/g, '\\$1').replace(/ /g, '%s');
  return shell(`input text "${escaped}"`);
}

const KEYS = {
  home: 'KEYCODE_HOME',
  back: 'KEYCODE_BACK',
  recents: 'KEYCODE_APP_SWITCH',
  enter: 'KEYCODE_ENTER',
  delete: 'KEYCODE_DEL',
  tab: 'KEYCODE_TAB',
  escape: 'KEYCODE_ESCAPE',
  up: 'KEYCODE_DPAD_UP',
  down: 'KEYCODE_DPAD_DOWN',
  left: 'KEYCODE_DPAD_LEFT',
  right: 'KEYCODE_DPAD_RIGHT',
  power: 'KEYCODE_POWER',
  volume_up: 'KEYCODE_VOLUME_UP',
  volume_down: 'KEYCODE_VOLUME_DOWN',
};

/// The operations `POST /op` understands. Each answers with the fields the app shows or forwards.
const OPS = {
  async tap({ x, y }) {
    await shell(`input tap ${whole(x)} ${whole(y)}`);
    return { tapped: { x: whole(x), y: whole(y) } };
  },

  async swipe({ x, y, x2, y2, duration }) {
    const ms = Math.min(Math.max(whole(duration ?? 300), 50), 5000);
    await shell(`input swipe ${whole(x)} ${whole(y)} ${whole(x2)} ${whole(y2)} ${ms}`);
    return { swiped: { x: whole(x), y: whole(y), x2: whole(x2), y2: whole(y2), duration: ms } };
  },

  async text({ text }) {
    if (typeof text !== 'string' || text === '') throw new Error('text needs a `text`');
    await inputText(text);
    return { typed: text };
  },

  async key({ key }) {
    const code = KEYS[String(key ?? '').toLowerCase()];
    if (!code) throw new Error(`key '${key}' is not one of: ${Object.keys(KEYS).join(', ')}`);
    await shell(`input keyevent ${code}`);
    return { pressed: key };
  },

  async home() { await shell(`input keyevent ${KEYS.home}`); return { pressed: 'home' }; },
  async back() { await shell(`input keyevent ${KEYS.back}`); return { pressed: 'back' }; },
  async recents() { await shell(`input keyevent ${KEYS.recents}`); return { pressed: 'recents' }; },

  async launch({ package: name, activity }) {
    if (typeof name !== 'string' || name === '') throw new Error('launch needs a `package`');
    const target = activity ? `${name}/${activity}` : name;
    try {
      await shell(`monkey -p ${name} -c android.intent.category.LAUNCHER 1`);
    } catch {
      await shell(`am start -n ${target}`);
    }
    const shown = await foreground();
    return { launched: name, foreground: shown };
  },

  async apps({ query }) {
    const { stdout } = await adb(['shell', 'pm', 'list', 'packages', '-3']);
    let names = stdout
      .split('\n')
      .map(line => line.replace(/^package:/, '').trim())
      .filter(Boolean)
      .sort();
    if (typeof query === 'string' && query !== '') {
      const needle = query.toLowerCase();
      names = names.filter(name => name.toLowerCase().includes(needle));
    }
    return { apps: names.slice(0, 200), count: names.length };
  },

  async state() {
    const device_ = await device();
    const shown = await foreground().catch(() => '');
    return { ...device_, foreground: shown, streaming: streams > 0 };
  },
};

function whole(value) {
  const number = Number(value);
  if (!Number.isFinite(number) || number < 0) throw new Error(`expected a point, got '${value}'`);
  return Math.round(number);
}

/// The package in front, from `dumpsys window` — the cheap way to tell the agent what is on.
async function foreground() {
  const dump = await shell('dumpsys window 2>/dev/null | grep -E "mCurrentFocus|mFocusedApp" | head -2');
  const match = /([a-zA-Z][\w.]*)\/([\w.$]+)/.exec(dump);
  return match ? `${match[1]}/${match[2]}` : '';
}

// ---------------------------------------------------------------------------------------------
// Streaming: `screenrecord` already produces H.264, and ffmpeg turns that into JPEG frames on a
// multipart response. 540 px wide at 8 fps is ~0.3 MB/s — usable over a phone connection, and it
// keeps the CPU cost on the host instead of the iPhone.

let streams = 0;

// ffmpeg's mpjpeg muxer writes parts delimited by `--ffmpeg`; the header has to say the same.
const BOUNDARY = 'ffmpeg';

function stream(request, response, { fps, width }) {
  const headers = {
    'Content-Type': `multipart/x-mixed-replace; boundary=${BOUNDARY}`,
    'Cache-Control': 'no-store, no-cache, must-revalidate',
    Pragma: 'no-cache',
    Connection: 'close',
  };
  response.writeHead(200, headers);

  const record = spawn(ADB, SERIAL === ''
    ? ['exec-out', 'screenrecord', '--output-format=h264', '--time-limit', '180', '-']
    : ['-s', SERIAL, 'exec-out', 'screenrecord', '--output-format=h264', '--time-limit', '180', '-']);

  const transcode = spawn(FFMPEG, [
    '-hide_banner', '-loglevel', 'error',
    '-f', 'h264', '-i', 'pipe:0',
    '-vf', `fps=${fps},scale=${width}:-2`,
    '-q:v', '7',
    '-f', 'mpjpeg',
    '-',
  ]);

  record.stdout.pipe(transcode.stdin);
  record.on('error', error => finish(error));
  transcode.on('error', error => finish(error));
  transcode.stdout.pipe(response, { end: false });

  streams += 1;
  let done = false;
  function finish(error) {
    if (done) return;
    done = true;
    streams -= 1;
    if (error) response.destroy(error);
    else response.end();
    record.kill('SIGKILL');
    transcode.kill('SIGKILL');
  }

  transcode.on('close', () => finish());
  request.on('close', () => finish());
}

/// One PNG, base64: `screencap -p` is already a PNG file on stdout.
async function screenshot() {
  const { stdout } = await adb(['exec-out', 'screencap', '-p'], { encoding: 'buffer' });
  const size = pngSize(stdout);
  return {
    image: {
      data: stdout.toString('base64'),
      mediaType: 'image/png',
      name: 'vscreen.png',
      width: size.width,
      height: size.height,
    },
  };
}

/// The width and height out of a PNG header, so the app knows the device's pixels without asking.
function pngSize(buffer) {
  if (buffer.length < 24) return { width: 0, height: 0 };
  return { width: buffer.readUInt32BE(16), height: buffer.readUInt32BE(20) };
}

// ---------------------------------------------------------------------------------------------

function authorised(request, url) {
  if (TOKEN === '') return true;
  const header = request.headers['x-vscreen-token'];
  return header === TOKEN || url.searchParams.get('token') === TOKEN;
}

function json(response, status, value) {
  const body = JSON.stringify(value);
  response.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' });
  response.end(body);
}

async function body(request) {
  const chunks = [];
  for await (const chunk of request) chunks.push(chunk);
  const text = Buffer.concat(chunks).toString('utf8');
  if (text.trim() === '') return {};
  try {
    return JSON.parse(text);
  } catch {
    throw new Error('the body is not JSON');
  }
}

const server = createServer(async (request, response) => {
  const url = new URL(request.url ?? '/', `http://${request.headers.host ?? 'localhost'}`);

  if (url.pathname === '/health') {
    try {
      json(response, 200, { ok: true, ...(await device()), streaming: streams > 0 });
    } catch (error) {
      json(response, 503, { ok: false, error: error.message });
    }
    return;
  }

  if (!authorised(request, url)) {
    json(response, 401, { ok: false, error: 'wrong or missing token' });
    return;
  }

  try {
    if (url.pathname === '/stream') {
      const fps = Math.min(Math.max(Number(url.searchParams.get('fps') ?? 8) || 8, 1), 30);
      const width = Math.min(Math.max(Number(url.searchParams.get('width') ?? 540) || 540, 180), 1440);
      stream(request, response, { fps, width });
      return;
    }

    if (url.pathname === '/screenshot') {
      json(response, 200, { ok: true, ...(await screenshot()) });
      return;
    }

    if (url.pathname === '/op' && request.method === 'POST') {
      const args = await body(request);
      const op = OPS[String(args.op ?? '')];
      if (!op) throw new Error(`no such operation '${args.op}'. Operations: ${Object.keys(OPS).join(', ')}`);
      const answer = await op(args);
      json(response, 200, { ok: true, ...answer });
      return;
    }

    if (url.pathname === '/op' && request.method === 'GET') {
      json(response, 200, { ok: true, operations: Object.keys(OPS), keys: Object.keys(KEYS) });
      return;
    }

    json(response, 404, { ok: false, error: `nothing at ${url.pathname}` });
  } catch (error) {
    json(response, 500, { ok: false, error: error.message });
  }
});

server.listen(PORT, '0.0.0.0', () => {
  const auth = TOKEN === '' ? 'no token (anyone who can reach this port can drive the device)' : 'token required';
  process.stdout.write(`vscreen host on :${PORT} — ${auth}\n`);
});

import { useEffect, useRef, useState } from 'react';
import './style.css';
import { t } from './i18n.js';

/// Every capability a Mini App has, each on a card of its own: a button calls it once and the card
/// shows what came back, or the error's code. Nothing is kept but what the storage cards write.
const fp = window.fishpocket;
const folder = `~/apps/${location.host || 'capabilities'}`;

export default function App() {
  return (
    <main className="page">
      <p className="intro">{t.intro}</p>
      {fp ? (
        <>
          <p className="version">SDK {fp.version} · {folder}</p>
          <Storage />
          <Agent />
          <Location />
          <Calendar />
          <Camera />
          <Microphone />
          <Device />
          <Music />
          <Weather />
          <Methods />
        </>
      ) : (
        <p className="outside">{t.outside}</p>
      )}
    </main>
  );
}

// MARK: Calling and showing what came back

/// One call at a time per card: `[result, call]`. `call(fn)` runs `fn(partial)`; `partial(text)`
/// shows text while it is still waiting (the agent's answer as it streams).
function useCall() {
  const [result, setResult] = useState(null);
  const call = async (fn) => {
    const started = Date.now();
    setResult({ waiting: true });
    try {
      const value = await fn((partial) => setResult({ waiting: true, partial }));
      setResult(value === undefined ? { done: true, ms: Date.now() - started } : { value, ms: Date.now() - started });
    } catch (error) {
      setResult({ error: { code: error.code || error.name || 'error', message: error.message || String(error) }, ms: Date.now() - started });
    }
  };
  return [result, call];
}

const shown = (value) => {
  const text = JSON.stringify(value, null, 2) ?? String(value);
  return text.length > 4000 ? `${text.slice(0, 4000)}\n…` : text;
};

/// What a call gave: `children` draws the value when it has a better look than its JSON.
function Output({ result, children }) {
  if (!result) return null;
  if (result.waiting) return <div className="out waiting">{result.partial || t.waiting}</div>;
  if (result.error) {
    return (
      <div className="out failed">
        <b>{result.error.code}</b> {result.error.message}
        <span className="ms">{result.ms} ms</span>
      </div>
    );
  }
  return (
    <div className="out">
      {children}
      {result.done ? <span className="null">{t.done}</span> : result.value === null ? <span className="null">{t.nullResult}</span> : <pre>{shown(result.value)}</pre>}
      <span className="ms">{result.ms} ms</span>
    </div>
  );
}

/// Whether the SDK `version` ("1.1") is at least `major.minor`.
function atLeast(version, major, minor) {
  const [a, b] = String(version || '0').split('.').map(Number);
  return a > major || (a === major && (b || 0) >= minor);
}

/// One capability. `method` is an SDK method (its availability shows beside it) or a web API.
function Card({ method, web, note, children, usable: known }) {
  const usable = known !== undefined ? known : web ? null : fp.canUse(method);
  return (
    <section className="card">
      <header>
        <code>{method}</code>
        {usable !== null && <span className={usable ? 'badge on' : 'badge off'}>{usable ? t.available : t.unavailable}</span>}
      </header>
      {note && <p className="note">{note}</p>}
      {children}
    </section>
  );
}

function Section({ title, note, children }) {
  return (
    <>
      <h2>{title}</h2>
      {note && <p className="section-note">{note}</p>}
      {children}
    </>
  );
}

function Button({ result, onClick, children, quiet, disabled }) {
  return (
    <button className={quiet ? 'action quiet' : 'action'} disabled={disabled || result?.waiting} onClick={onClick}>
      {children}
    </button>
  );
}

// MARK: storage

function Storage() {
  const [key, setKey] = useState('demo');
  const [text, setText] = useState('{\n  "count": 1\n}');
  const [got, get] = useCall();
  const [stored, set] = useCall();
  const [removed, remove] = useCall();
  const [listed, list] = useCall();
  const [listening, setListening] = useState(true);
  const [changes, setChanges] = useState([]);

  useEffect(() => {
    if (!listening) return undefined;
    return fp.storage.onChange((change) => {
      setChanges((earlier) => [{ ...change, at: new Date().toLocaleTimeString() }, ...earlier].slice(0, 8));
    });
  }, [listening]);

  const value = () => {
    try {
      return JSON.parse(text);
    } catch {
      throw Object.assign(new Error(t.badJson), { code: 'invalid-json' });
    }
  };

  return (
    <Section title={t.sections.storage} note={t.storageNote(folder)}>
      <div className="fields">
        <label>
          {t.key}
          <input value={key} onChange={(event) => setKey(event.target.value)} autoCapitalize="off" autoCorrect="off" spellCheck={false} />
        </label>
        <label>
          {t.value}
          <textarea rows={3} value={text} onChange={(event) => setText(event.target.value)} autoCapitalize="off" autoCorrect="off" spellCheck={false} />
        </label>
      </div>
      <Card method="storage.get">
        <Button result={got} onClick={() => get(() => fp.storage.get(key))}>{t.get}</Button>
        <Output result={got} />
      </Card>
      <Card method="storage.set">
        <Button result={stored} onClick={() => set(() => fp.storage.set(key, value()))}>{t.set}</Button>
        <Output result={stored} />
      </Card>
      <Card method="storage.remove">
        <Button result={removed} onClick={() => remove(() => fp.storage.remove(key))}>{t.remove}</Button>
        <Output result={removed} />
      </Card>
      <Card method="storage.keys">
        <Button result={listed} onClick={() => list(() => fp.storage.keys())}>{t.keys}</Button>
        <Output result={listed} />
      </Card>
      <Card method="storage.onChange" note={t.changeNote}>
        <div className="row">
          <span className={listening ? 'dot live' : 'dot'} />
          <span className="state">{listening ? t.listening : t.notListening}</span>
          <button className="action quiet" onClick={() => setListening(!listening)}>{listening ? t.stop : t.listen}</button>
        </div>
        <div className="out">
          {changes.length === 0 ? (
            <span className="null">{t.noChanges}</span>
          ) : (
            changes.map((change, index) => (
              <pre key={index}>{`${change.at}  ${change.key}\n${shown(change.value)}`}</pre>
            ))
          )}
        </div>
      </Card>
    </Section>
  );
}

// MARK: agent

function Agent() {
  const [runPrompt, setRunPrompt] = useState(t.runPrompt);
  const [startPrompt, setStartPrompt] = useState(t.startPrompt(folder));
  const [goOn, setGoOn] = useState(false);
  const [session, setSession] = useState('');
  const [ran, run] = useCall();
  const [asked, ask] = useCall();
  const [picture, setPicture] = useState(null);
  const [started, start] = useCall();
  const [replied, reply] = useCall();
  const [listed, list] = useCall();
  const [opened, open] = useCall();

  const remember = (answer) => {
    if (answer?.session) setSession(answer.session);
    return answer;
  };

  return (
    <Section title={t.sections.agent}>
      <Card method="agent.run" note={t.runNote}>
        <textarea rows={2} aria-label={t.prompt} value={runPrompt} onChange={(event) => setRunPrompt(event.target.value)} />
        <label className="check">
          <input type="checkbox" checked={goOn && !!session} disabled={!session} onChange={(event) => setGoOn(event.target.checked)} />
          {t.goOn}
        </label>
        <Button
          result={ran}
          onClick={() =>
            run(async (partial) =>
              remember(await fp.agent.run(runPrompt, { session: goOn && session ? session : undefined, onProgress: (text) => partial(text) })),
            )
          }
        >
          {t.send}
        </Button>
        <Output result={ran} />
      </Card>
      <Card method="agent.run({images})" note={t.imagesNote} usable={fp.canUse('agent.run') && atLeast(fp.version, 1, 1)}>
        <label className="action quiet">
          {picture ? t.retake : t.capture}
          <input
            type="file"
            accept="image/*"
            capture="environment"
            hidden
            onChange={(event) => {
              const file = event.target.files?.[0];
              event.target.value = '';
              if (file) setPicture({ file, url: URL.createObjectURL(file) });
            }}
          />
        </label>
        {picture && <img className="preview" src={picture.url} alt="" />}
        <Button
          result={asked}
          disabled={!picture}
          onClick={() => ask(async (partial) => fp.agent.run(t.imagesPrompt, { images: [picture.file], onProgress: (text) => partial(text) }))}
        >
          {t.askPicture}
        </Button>
        <Output result={asked} />
      </Card>
      <Card method="agent.start" note={t.startNote}>
        <textarea rows={3} aria-label={t.prompt} value={startPrompt} onChange={(event) => setStartPrompt(event.target.value)} />
        <Button result={started} onClick={() => start(async () => remember(await fp.agent.start(startPrompt)))}>{t.send}</Button>
        <Output result={started} />
      </Card>
      <Card method="agent.reply" note={t.replyNote}>
        <input aria-label={t.sessionId} placeholder={t.sessionId} value={session} onChange={(event) => setSession(event.target.value)} autoCapitalize="off" autoCorrect="off" spellCheck={false} />
        <Button result={replied} disabled={!session} onClick={() => reply(async (partial) => fp.agent.reply(session, { onProgress: (text) => partial(text) }))}>
          {t.waitReply}
        </Button>
        <Output result={replied} />
      </Card>
      <Card method="agent.sessions" note={t.sessionsNote}>
        <Button result={listed} onClick={() => list(() => fp.agent.sessions())}>{t.keys}</Button>
        <Output result={listed}>
          {Array.isArray(listed?.value) &&
            (listed.value.length === 0 ? (
              <span className="null">{t.noSessions}</span>
            ) : (
              <ul className="list">
                {listed.value.map((item) => (
                  <li key={item.session}>
                    <div>
                      <strong>{item.title}</strong>
                      <small>
                        {new Date(item.updatedAt).toLocaleString()}
                        {item.running ? ` · ${t.running}` : ''}
                      </small>
                    </div>
                    <button className="action quiet" onClick={() => open(() => fp.agent.open(item.session))}>{t.open}</button>
                  </li>
                ))}
              </ul>
            ))}
        </Output>
      </Card>
      <Card method="agent.open" note={t.openNote}>
        <input aria-label={t.sessionId} placeholder={t.sessionId} value={session} onChange={(event) => setSession(event.target.value)} autoCapitalize="off" autoCorrect="off" spellCheck={false} />
        <Button result={opened} onClick={() => open(() => fp.agent.open(session))}>{t.open}</Button>
        <Output result={opened} />
      </Card>
    </Section>
  );
}

// MARK: location

function Location() {
  const [accuracy, setAccuracy] = useState('approximate');
  const [found, find] = useCall();
  const [web, ask] = useCall();

  const fromWeb = () =>
    new Promise((resolve, reject) =>
      navigator.geolocation.getCurrentPosition(
        (position) => resolve({ latitude: position.coords.latitude, longitude: position.coords.longitude, accuracy: position.coords.accuracy, timestamp: position.timestamp }),
        (error) => reject(Object.assign(new Error(error.message), { code: `GeolocationPositionError ${error.code}` })),
        { enableHighAccuracy: accuracy === 'precise', timeout: 30000 },
      ),
    );

  return (
    <Section title={t.sections.location}>
      <div className="segments">
        {['approximate', 'precise'].map((choice) => (
          <button key={choice} className={accuracy === choice ? 'on' : ''} onClick={() => setAccuracy(choice)}>
            {t[choice]}
          </button>
        ))}
      </div>
      <Card method="location.getCurrent" note={t.locationNote}>
        <Button result={found} onClick={() => find(() => fp.location.getCurrent({ accuracy }))}>{t.get}</Button>
        <Output result={found} />
      </Card>
      <Card method="navigator.geolocation" web note={t.geoNote}>
        <Button result={web} onClick={() => ask(fromWeb)}>{t.get}</Button>
        <Output result={web} />
      </Card>
    </Section>
  );
}

// MARK: calendar

const nextHour = () => {
  const date = new Date();
  date.setHours(date.getHours() + 1, 0, 0, 0);
  const pad = (number) => String(number).padStart(2, '0');
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}T${pad(date.getHours())}:00`;
};

function Calendar() {
  const [events, read] = useCall();
  const [added, add] = useCall();
  const [title, setTitle] = useState(t.eventTitle);
  const [when, setWhen] = useState(nextHour);
  const [allDay, setAllDay] = useState(false);

  const week = () => {
    const from = new Date();
    from.setHours(0, 0, 0, 0);
    return { from, to: new Date(from.getTime() + 7 * 86400000) };
  };

  return (
    <Section title={t.sections.calendar}>
      <Card method="calendar.getEvents" note={t.eventsNote}>
        <Button result={events} onClick={() => read(() => fp.calendar.getEvents(week()))}>{t.get}</Button>
        <Output result={events} />
      </Card>
      <Card method="calendar.addEvent" note={t.addNote}>
        <div className="fields">
          <label>
            {t.eventName}
            <input value={title} onChange={(event) => setTitle(event.target.value)} />
          </label>
          <label>
            {t.when}
            <input type="datetime-local" value={when} onChange={(event) => setWhen(event.target.value)} />
          </label>
        </div>
        <label className="check">
          <input type="checkbox" checked={allDay} onChange={(event) => setAllDay(event.target.checked)} />
          {t.allDay}
        </label>
        <Button result={added} onClick={() => add(() => fp.calendar.addEvent({ title, start: new Date(when), allDay }))}>{t.add}</Button>
        <Output result={added} />
      </Card>
    </Section>
  );
}

// MARK: camera and photos

/// Pictures a card got: thumbnails, then what the page knows about each.
function Pictures({ photos }) {
  if (photos.length === 0) return null;
  return (
    <div className="out">
      <div className={photos.length === 1 ? 'photos one' : 'photos'}>
        {photos.map((photo) => (
          <img key={photo.url} src={photo.url} alt={photo.name} />
        ))}
      </div>
      <pre>{shown(photos.map(({ url, ...about }) => about))}</pre>
    </div>
  );
}

/// Pictures for `<img>`, let go when new ones come and when the page goes.
function usePictures() {
  const [photos, setPhotos] = useState([]);
  useEffect(() => () => photos.forEach((photo) => URL.revokeObjectURL(photo.url)), [photos]);
  const fromFiles = (event) => {
    const files = [...event.target.files];
    setPhotos(files.map((file) => ({ name: file.name, type: file.type, size: file.size, url: URL.createObjectURL(file) })));
    event.target.value = '';
  };
  return [photos, setPhotos, fromFiles];
}

/// A picture drawn on the spot, for `photos.save`: the demo's colours and the time it was made.
const drawPicture = () => {
  const canvas = document.createElement('canvas');
  canvas.width = canvas.height = 720;
  const context = canvas.getContext('2d');
  const fill = context.createLinearGradient(0, 0, 720, 720);
  fill.addColorStop(0, '#13A39A');
  fill.addColorStop(1, '#0B5F7A');
  context.fillStyle = fill;
  context.fillRect(0, 0, 720, 720);
  context.textAlign = 'center';
  // A gradient fill would also paint the emoji's glyph, hiding it in the background.
  context.fillStyle = '#fff';
  context.font = '260px system-ui';
  context.fillText('🧰', 360, 400);
  context.font = '600 40px system-ui';
  context.fillText(new Date().toLocaleString(), 360, 580);
  return canvas;
};

function Camera() {
  const [scanned, scan] = useCall();
  const [opened, open] = useCall();
  const [saved, save] = useCall();
  const [drawn, setDrawn] = usePictures();
  const [stream, setStream] = useState(null);
  const [snapshot, setSnapshot] = usePictures();
  const [taken, , fromCamera] = usePictures();
  const [picked, , fromPicker] = usePictures();
  const video = useRef(null);

  useEffect(() => {
    if (video.current) video.current.srcObject = stream;
    return () => stream?.getTracks().forEach((track) => track.stop());
  }, [stream]);

  const startCamera = () =>
    open(async () => {
      const media = await navigator.mediaDevices.getUserMedia({ video: { facingMode: 'environment' }, audio: false });
      setStream(media);
      return media.getVideoTracks().map((track) => {
        const { width, height, frameRate, facingMode } = track.getSettings();
        return { label: track.label, width, height, frameRate, facingMode };
      });
    });

  // The frame on screen, drawn onto a canvas and kept as a JPEG: how a page takes a picture itself.
  const snap = () => {
    const frame = video.current;
    if (!frame?.videoWidth) return;
    const canvas = document.createElement('canvas');
    canvas.width = frame.videoWidth;
    canvas.height = frame.videoHeight;
    canvas.getContext('2d').drawImage(frame, 0, 0);
    canvas.toBlob((blob) => {
      if (!blob) return;
      const { width, height } = canvas;
      setSnapshot([{ name: 'snapshot.jpg', type: blob.type, size: blob.size, width, height, url: URL.createObjectURL(blob) }]);
    }, 'image/jpeg', 0.9);
  };

  const savePicture = () =>
    save(async () => {
      const canvas = drawPicture();
      const blob = await new Promise((resolve) => canvas.toBlob(resolve, 'image/png'));
      setDrawn([{ name: 'picture.png', type: blob.type, size: blob.size, url: URL.createObjectURL(blob) }]);
      return fp.photos.save(blob);
    });

  return (
    <Section title={t.sections.camera}>
      <Card method="camera.scanCode" note={t.scanNote}>
        <Button result={scanned} onClick={() => scan(() => fp.camera.scanCode())}>{t.scan}</Button>
        <Output result={scanned} />
      </Card>
      <Card method="getUserMedia({video})" web note={t.cameraNote}>
        {stream ? (
          <div className="row">
            <button className="action" onClick={snap}>{t.snap}</button>
            <button className="action quiet" onClick={() => setStream(null)}>{t.cameraOff}</button>
          </div>
        ) : (
          <Button result={opened} onClick={startCamera}>{t.cameraOn}</Button>
        )}
        {stream && <video ref={video} className="preview" autoPlay playsInline muted />}
        <Output result={opened} />
        <Pictures photos={snapshot} />
      </Card>
      <Card method={'<input type="file" capture>'} web note={t.captureNote}>
        <label className="action">
          {t.capture}
          <input type="file" accept="image/*" capture="environment" hidden onChange={fromCamera} />
        </label>
        <Pictures photos={taken} />
      </Card>
      <Card method={'<input type="file">'} web note={t.photosNote}>
        <label className="action">
          {t.photos}
          <input type="file" accept="image/*" multiple hidden onChange={fromPicker} />
        </label>
        <Pictures photos={picked} />
      </Card>
      <Card method="photos.save" note={t.saveNote}>
        <Button result={saved} onClick={savePicture}>{t.save}</Button>
        <Output result={saved} />
        <Pictures photos={drawn} />
      </Card>
    </Section>
  );
}

// MARK: microphone

function Microphone() {
  const [recorded, record] = useCall();
  const [clip, setClip] = useState(null);
  useEffect(() => () => clip && URL.revokeObjectURL(clip), [clip]);

  // Three seconds through MediaRecorder, then the microphone is let go and the clip can be played.
  const recordClip = () =>
    record(async (partial) => {
      const media = await navigator.mediaDevices.getUserMedia({ audio: true, video: false });
      try {
        const recorder = new MediaRecorder(media);
        const chunks = [];
        recorder.ondataavailable = (event) => event.data.size && chunks.push(event.data);
        const stopped = new Promise((resolve) => (recorder.onstop = resolve));
        const started = Date.now();
        recorder.start();
        partial(t.recording);
        await new Promise((resolve) => setTimeout(resolve, 3000));
        recorder.stop();
        await stopped;
        const blob = new Blob(chunks, { type: recorder.mimeType });
        setClip(URL.createObjectURL(blob));
        return { track: media.getAudioTracks()[0]?.label, mimeType: recorder.mimeType, size: blob.size, seconds: (Date.now() - started) / 1000 };
      } finally {
        media.getTracks().forEach((track) => track.stop());
      }
    });

  return (
    <Section title={t.sections.microphone}>
      <Card method="getUserMedia({audio})" web note={t.micNote}>
        <Button result={recorded} onClick={recordClip}>{t.record}</Button>
        <Output result={recorded} />
        {clip && !recorded?.waiting && <audio className="clip" src={clip} controls />}
      </Card>
    </Section>
  );
}

// MARK: device

const fixed = (value) => (typeof value === 'number' ? value.toFixed(1).padStart(7) : '      —');

function Device() {
  const [tapped, tap] = useCall();
  const [buzzed, buzz] = useCall();
  const [kept, keep] = useCall();
  const [on, setOn] = useState(false);
  const [asked, ask] = useCall();
  const [listening, setListening] = useState(false);
  const [motion, setMotion] = useState(null);

  // Ten readings a second are plenty to watch; the sensor sends far more.
  useEffect(() => {
    if (!listening) return;
    let last = 0;
    const onMotion = (event) => {
      if (event.timeStamp - last < 100) return;
      last = event.timeStamp;
      setMotion({ rotation: event.rotationRate || {}, gravity: event.accelerationIncludingGravity || {} });
    };
    window.addEventListener('devicemotion', onMotion);
    return () => window.removeEventListener('devicemotion', onMotion);
  }, [listening]);

  // iOS wants `requestPermission` from a tap before it sends any motion; the answer is "granted" or "denied".
  const startMotion = () =>
    ask(async () => {
      const request = window.DeviceMotionEvent?.requestPermission;
      const state = typeof request === 'function' ? await request.call(DeviceMotionEvent) : 'granted';
      if (state === 'granted') setListening(true);
      return state;
    });

  const stopMotion = () => {
    setListening(false);
    setMotion(null);
  };

  return (
    <Section title={t.sections.device}>
      <Card method="vibrate.short" note={t.shortNote}>
        <div className="row">
          {['light', 'medium', 'heavy'].map((style) => (
            <Button key={style} result={tapped} onClick={() => tap(() => fp.vibrate.short(style))}>{t[style]}</Button>
          ))}
        </div>
        <Output result={tapped} />
      </Card>
      <Card method="vibrate.long" note={t.longNote}>
        <Button result={buzzed} onClick={() => buzz(() => fp.vibrate.long())}>{t.vibrate}</Button>
        <Output result={buzzed} />
      </Card>
      <Card method="screen.keepOn" note={t.keepOnNote}>
        <Button
          result={kept}
          onClick={() =>
            keep(async () => {
              await fp.screen.keepOn(!on);
              setOn(!on);
            })
          }
        >
          {on ? t.keepOff : t.keepOn}
        </Button>
        <Output result={kept} />
      </Card>
      <Card method="DeviceMotionEvent" web note={t.motionNote}>
        {listening ? (
          <button className="action quiet" onClick={stopMotion}>{t.stop}</button>
        ) : (
          <Button result={asked} onClick={startMotion}>{t.start}</Button>
        )}
        <Output result={asked} />
        {listening &&
          (motion ? (
            <div className="out">
              <pre>{`${t.rotation}\nα${fixed(motion.rotation.alpha)}  β${fixed(motion.rotation.beta)}  γ${fixed(motion.rotation.gamma)}\n\n${t.gravity}\nx${fixed(motion.gravity.x)}  y${fixed(motion.gravity.y)}  z${fixed(motion.gravity.z)}`}</pre>
            </div>
          ) : (
            <div className="out waiting">{t.noMotion}</div>
          ))}
      </Card>
    </Section>
  );
}

// MARK: music

/// Songs as a list: cover, title, the 30-second preview when there is one and the Apple Music
/// link (Apple asks for the link beside catalogue items and previews).
function Songs({ songs }) {
  if (!songs?.length) return null;
  return (
    <ul className="songs">
      {songs.slice(0, 5).map((song) => (
        <li key={song.id}>
          {song.artwork ? <img src={song.artwork} alt="" /> : <span className="cover" />}
          <div>
            <b>{song.title}</b>
            <span>{song.artist}</span>
            {song.preview && (
              <>
                <audio controls preload="none" src={song.preview} />
                <span className="hint">{t.preview}</span>
              </>
            )}
            {song.url && <a href={song.url}>{t.inAppleMusic}</a>}
          </div>
        </li>
      ))}
    </ul>
  );
}

function Music() {
  const [subscription, readSubscription] = useCall();
  const [offered, offer] = useCall();
  const [catalogQuery, setCatalogQuery] = useState(t.catalogQuery);
  const [catalog, searchCatalog] = useCall();
  const [charts, readCharts] = useCall();
  const [catalogPlayed, playCatalog] = useCall();
  const [libraryQuery, setLibraryQuery] = useState('');
  const [library, searchLibrary] = useCall();
  const [playlists, readPlaylists] = useCall();
  const [played, play] = useCall();
  const [controlled, control] = useCall();
  const [now, readNow] = useCall();
  const [changes, setChanges] = useState([]);

  useEffect(() => {
    if (!fp.canUse('music.onChange')) return undefined;
    return fp.music.onChange((change) => {
      setChanges((earlier) => [{ ...change, at: new Date().toLocaleTimeString() }, ...earlier].slice(0, 6));
    });
  }, []);

  const firstCatalogSong = catalog?.value?.songs?.[0];
  const firstLibrarySong = library?.value?.results?.[0];
  const chartSongs = charts?.value?.songs?.[0]?.items;

  return (
    <Section title={t.sections.music} note={t.musicNote}>
      <Card method="music.subscription" note={t.subscriptionNote}>
        <Button result={subscription} onClick={() => readSubscription(() => fp.music.subscription())}>{t.get}</Button>
        <Output result={subscription} />
      </Card>
      <Card method="music.subscribe" note={t.subscribeNote}>
        <Button result={offered} onClick={() => offer(() => fp.music.subscribe())}>{t.subscribe}</Button>
        <Output result={offered} />
      </Card>
      <Card method="music.catalog.search" note={t.catalogSearchNote}>
        <div className="fields">
          <input value={catalogQuery} onChange={(event) => setCatalogQuery(event.target.value)} />
        </div>
        <Button result={catalog} onClick={() => searchCatalog(() => fp.music.catalog.search(catalogQuery, { types: ['songs', 'albums'], limit: 5 }))}>{t.search}</Button>
        <Output result={catalog}>
          <Songs songs={catalog?.value?.songs} />
        </Output>
      </Card>
      <Card method="music.catalog.charts" note={t.chartsNote}>
        <Button result={charts} onClick={() => readCharts(() => fp.music.catalog.charts({ types: ['songs'], limit: 5 }))}>{t.get}</Button>
        <Output result={charts}>
          <Songs songs={chartSongs} />
        </Output>
      </Card>
      <Card method="music.catalog.play" note={t.catalogPlayNote}>
        <Button
          result={catalogPlayed}
          disabled={!firstCatalogSong}
          onClick={() => playCatalog(() => fp.music.catalog.play({ songs: [firstCatalogSong.id] }))}
        >
          {firstCatalogSong ? t.playThis(firstCatalogSong.title) : t.searchFirst}
        </Button>
        <Output result={catalogPlayed} />
      </Card>
      <Card method="music.search" note={t.librarySearchNote}>
        <div className="fields">
          <input value={libraryQuery} placeholder={t.libraryQuery} onChange={(event) => setLibraryQuery(event.target.value)} />
        </div>
        <Button result={library} disabled={!libraryQuery.trim()} onClick={() => searchLibrary(() => fp.music.search(libraryQuery, { limit: 5 }))}>{t.search}</Button>
        <Output result={library}>
          <Songs songs={library?.value?.results} />
        </Output>
      </Card>
      <Card method="music.playlists" note={t.playlistsNote}>
        <Button result={playlists} onClick={() => readPlaylists(() => fp.music.playlists({ artwork: 0 }))}>{t.get}</Button>
        <Output result={playlists} />
      </Card>
      <Card method="music.play" note={t.libraryPlayNote}>
        <Button
          result={played}
          disabled={!firstLibrarySong}
          onClick={() => play(() => fp.music.play({ songs: [firstLibrarySong.id] }))}
        >
          {firstLibrarySong ? t.playThis(firstLibrarySong.title) : t.searchFirst}
        </Button>
        <Output result={played} />
      </Card>
      <Card method="music.control" note={t.controlNote}>
        <div className="row">
          {['pause', 'resume', 'previous', 'next'].map((action) => (
            <Button key={action} result={controlled} onClick={() => control(() => fp.music.control(action))}>{t[action]}</Button>
          ))}
        </div>
        <Output result={controlled} />
      </Card>
      <Card method="music.nowPlaying" note={t.nowNote}>
        <Button result={now} onClick={() => readNow(() => fp.music.nowPlaying({ artwork: 120 }))}>{t.get}</Button>
        <Output result={now}>
          <Songs songs={now?.value?.item ? [now.value.item] : null} />
        </Output>
      </Card>
      <Card method="music.onChange" note={t.musicChangeNote}>
        {changes.length ? (
          <div className="out">
            <pre>{changes.map((change) => `${change.at}  ${change.state}`).join('\n')}</pre>
          </div>
        ) : (
          <div className="out waiting">{t.noChanges}</div>
        )}
      </Card>
    </Section>
  );
}

// MARK: weather

/// Where the weather cards ask: a city to start with, or where the phone is.
const cities = { beijing: { latitude: 39.9042, longitude: 116.4074 }, here: null };

/// Apple's mark, linked to its legal page: Apple asks for it beside the data.
function WeatherMark({ attribution }) {
  if (!attribution) return null;
  return (
    <a className="weather-mark" href={attribution.legalURL}>
      {attribution.markLight ? (
        <picture>
          <source srcSet={attribution.markDark} media="(prefers-color-scheme: dark)" />
          <img src={attribution.markLight} alt={attribution.service} />
        </picture>
      ) : (
        attribution.service
      )}
    </a>
  );
}

function Weather() {
  const [place, setPlace] = useState('beijing');
  const [current, readCurrent] = useCall();
  const [hourly, readHourly] = useCall();
  const [daily, readDaily] = useCall();

  const point = async () => {
    if (cities[place]) return cities[place];
    const found = await fp.location.getCurrent();
    return { latitude: found.latitude, longitude: found.longitude };
  };

  const now = current?.value?.current;
  return (
    <Section title={t.sections.weather} note={t.weatherNote}>
      <div className="segments">
        {Object.keys(cities).map((choice) => (
          <button key={choice} className={place === choice ? 'on' : ''} onClick={() => setPlace(choice)}>
            {t[choice]}
          </button>
        ))}
      </div>
      <Card method="weather.current" note={t.currentNote}>
        <Button result={current} onClick={() => readCurrent(async () => fp.weather.current(await point()))}>{t.get}</Button>
        <Output result={current}>
          {now && <p className="weather-now">{`${Math.round(now.temperature)}°  ${now.conditionDescription}`}</p>}
          <WeatherMark attribution={current?.value?.attribution} />
        </Output>
      </Card>
      <Card method="weather.hourly" note={t.hourlyNote}>
        <Button result={hourly} onClick={() => readHourly(async () => fp.weather.hourly(await point(), { hours: 6 }))}>{t.get}</Button>
        <Output result={hourly}>
          <WeatherMark attribution={hourly?.value?.attribution} />
        </Output>
      </Card>
      <Card method="weather.daily" note={t.dailyNote}>
        <Button result={daily} onClick={() => readDaily(async () => fp.weather.daily(await point(), { days: 3 }))}>{t.get}</Button>
        <Output result={daily}>
          <WeatherMark attribution={daily?.value?.attribution} />
        </Output>
      </Card>
    </Section>
  );
}

// MARK: every method

/// The SDK's own list, so a method a newer Fish Pocket adds shows up here too.
function Methods() {
  const names = (object, prefix) =>
    Object.entries(object).flatMap(([name, value]) =>
      typeof value === 'function' ? (prefix ? [`${prefix}${name}`] : []) : value && typeof value === 'object' ? names(value, `${prefix}${name}.`) : [],
    );
  const methods = names(fp, '');
  return (
    <Section title={t.sections.all} note={t.allNote}>
      <ul className="methods">
        {methods.map((method) => {
          const usable = fp.canUse(method);
          return (
            <li key={method}>
              <code>{method}</code>
              <span className={usable ? 'badge on' : 'badge off'}>{usable ? t.available : t.unavailable}</span>
            </li>
          );
        })}
      </ul>
    </Section>
  );
}

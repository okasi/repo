// The live screen. As video where the browser can: through WebCodecs, or, as browsers offer that only on
// 127.0.0.1 and https, through a video player that isn't shown. Otherwise as single pictures.
// Tools/dashboard/video.h says what arrives.
'use strict';

const screen = { running: false, stop: null, how: '' };
function screenIdle(text) {
  $('#screen').classList.add('idle'); $('#screen-note').hidden = false; $('#screen-bar').hidden = true; $('#watch').hidden = !state?.screen;
  if (text || !$('#screen-note p').dataset.error) $('#screen-note p').textContent = text || (state?.screen ? `The iPhone shows a red dot while its screen is viewed${state.control ? ' or used' : ''}.` : 'Screen viewing is off. Turn it on in Settings → OkasiKit → Remote Access on the iPhone.');
  if (text) $('#screen-note p').dataset.error = 1;
}
function stopScreen() { screen.stop?.abort(); }

const picture2d = $('#screen canvas').getContext('2d', { alpha: false });
function paint(image, w, h) {
  const c = picture2d.canvas; if (c.width !== w || c.height !== h) { c.width = w; c.height = h; }
  picture2d.drawImage(image, 0, 0, w, h); rate.frame();
}
// Frames a second while something moves: iOS shows no new ones while nothing does.
const rate = {
  times: [], frame() { this.times.push(performance.now()); },
  show() {
    const now = performance.now(), t = this.times = this.times.filter((x) => now - x < 2000); let moving = 0, n = 0;
    for (let i = 1; i < t.length; i++) if (t[i] - t[i - 1] < 100) { moving += t[i] - t[i - 1]; n++; }
    $('#screen-bar span').textContent = n > 10 ? `${Math.round(n * 1000 / moving)} fps` : 'Live';
  },
};

class CannotPlay extends Error {}   // the next way may
const hex = (b) => [...b].map((x) => x.toString(16).padStart(2, '0')).join('');

// Each takes messages: config(width, height, avcC), then frame(ms, key, data).
function codecPlayer(fail) {
  let decoder, w, h, queue = [], asked = 0;
  // One picture for each time this display refreshes; two may wait, so an uneven connection doesn't show.
  const show = () => {
    asked = queue.length ? requestAnimationFrame(show) : 0; if (!asked) return;
    while (queue.length > 3) queue.shift().close();
    const f = queue.shift(); paint(f, w, h); f.close();
  };
  return {
    config(width, height, avcC) {
      w = width; h = height; decoder?.close();
      decoder = new VideoDecoder({ output(f) { queue.push(f); while (queue.length > 8) queue.shift().close(); asked ||= requestAnimationFrame(show); }, error: (x) => fail(new CannotPlay(x.message)) });
      decoder.configure({ codec: 'avc1.' + hex(avcC.subarray(1, 4)), description: avcC, optimizeForLatency: true });
    },
    frame(ms, key, data) { decoder.decode(new EncodedVideoChunk({ type: key ? 'key' : 'delta', timestamp: ms * 1000, data })); },
    close() { cancelAnimationFrame(asked); for (const f of queue) f.close(); queue = []; if (decoder && decoder.state !== 'closed') decoder.close(); },
  };
}

// The least of an MP4 file: one track, then a fragment for every frame.
const u32 = (...n) => n.flatMap((v) => [v >>> 24, v >>> 16 & 255, v >>> 8 & 255, v & 255]), u16 = (...n) => n.flatMap((v) => [v >> 8, v & 255]), zeros = (n) => Array(n).fill(0);
function box(name, ...parts) {
  const n = parts.reduce((a, p) => a + p.length, 8), b = new Uint8Array(n); b.set(u32(n)); b.set([...name].map((c) => c.charCodeAt(0)), 4);
  let at = 8; for (const p of parts) { b.set(p, at); at += p.length; } return b;
}
const TIME = 60000, STEP = 1000, MATRIX = u32(0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x40000000);
const mp4Head = (w, h, avcC) => [box('ftyp', [105, 115, 111, 53], u32(512), [105, 115, 111, 53, 105, 115, 111, 54, 109, 112, 52, 49]), box('moov',
  box('mvhd', u32(0, 0, 0, TIME, 0, 0x10000), u16(0x100, 0), u32(0, 0), MATRIX, zeros(24), u32(2)),
  box('trak', box('tkhd', u32(3, 0, 0, 1, 0, 0, 0, 0), u16(0, 0, 0, 0), MATRIX, u32(w * 65536, h * 65536)),
    box('mdia', box('mdhd', u32(0, 0, 0, TIME, 0), u16(0x55c4, 0)), box('hdlr', u32(0, 0), [118, 105, 100, 101], zeros(12), [0]),
      box('minf', box('vmhd', u32(1), zeros(8)), box('dinf', box('dref', u32(0, 1), box('url ', u32(1)))),
        box('stbl', box('stsd', u32(0, 1), box('avc1', zeros(6), u16(1), zeros(16), u16(w, h), u32(0x480000, 0x480000, 0), u16(1), zeros(32), u16(24, 0xffff), box('avcC', avcC))),
          box('stts', u32(0, 0)), box('stsc', u32(0, 0)), box('stsz', u32(0, 0, 0)), box('stco', u32(0, 0)))))),
  box('mvex', box('trex', u32(0, 1, 1, STEP, 0, 0))))];
function mp4Frame(n, key, data) {
  const flags = key ? 0x2000000 : 0x1010000, moof = (at) => box('moof', box('mfhd', u32(0, n + 1)), box('traf', box('tfhd', u32(0x20000, 1)), box('tfdt', u32(0x1000000, 0, n * STEP)), box('trun', u32(0x305, 1, at, flags, STEP, data.length))));
  return [moof(moof(0).length + 8), box('mdat', data)];
}

function mediaPlayer(fail) {
  const Source = window.ManagedMediaSource || window.MediaSource, video = Object.assign(document.createElement('video'), { muted: true, playsInline: true, disableRemotePlayback: true });
  let source, buffer, url, waiting = [], n = 0, w, h, closed = false, shown = false;
  const more = () => {
    if (closed || !buffer || buffer.updating) return;
    try {
      const b = video.buffered, end = b.length ? b.end(b.length - 1) : 0, behind = end - video.currentTime;
      // Every frame counts as a 60th of a second, so there are no gaps; what's behind is caught up on.
      if (b.length && (behind > 0.4 || video.currentTime < b.start(0))) video.currentTime = Math.max(b.start(0), end - 0.05);
      video.playbackRate = behind > 0.12 ? 1.3 : 1;
      if (b.length && video.currentTime - b.start(0) > 20) return buffer.remove(0, video.currentTime - 8);
      if (waiting.length) { const all = waiting; waiting = []; buffer.appendBuffer(join(all)); }
      if (video.paused) video.play().catch(() => {});
    } catch (x) { fail(new CannotPlay(x.message)); }
  };
  const join = (parts) => { const all = new Uint8Array(parts.reduce((a, p) => a + p.length, 0)); let at = 0; for (const p of parts) { all.set(p, at); at += p.length; } return all; };
  const show = () => { if (closed) return; shown = true; paint(video, w, h); video.requestVideoFrameCallback(show); };
  return {
    config(width, height, avcC) {
      if (source) throw new CannotPlay('The picture changed.');
      w = width; h = height; waiting.push(...mp4Head(w, h, avcC));
      source = new Source(); url = URL.createObjectURL(source); video.src = url; video.requestVideoFrameCallback(show);
      source.addEventListener('sourceopen', () => {
        try { buffer = source.addSourceBuffer(`video/mp4; codecs="avc1.${hex(avcC.subarray(1, 4))}"`); source.duration = Infinity; } catch (x) { return fail(new CannotPlay(x.message)); }
        buffer.addEventListener('updateend', more); more();
      }, { once: true });
      video.addEventListener('error', () => fail(new CannotPlay(video.error?.message || 'No video.')));
      setTimeout(() => { if (!shown && !closed && !document.hidden) fail(new CannotPlay('No picture came.')); }, 5000);
    },
    frame(ms, key, data) { waiting.push(...mp4Frame(n++, key, data)); more(); },
    close() { closed = true; video.removeAttribute('src'); video.load(); if (url) URL.revokeObjectURL(url); },
  };
}

function ways() {
  const all = [], Source = window.ManagedMediaSource || window.MediaSource;
  if (window.VideoDecoder) all.push(['codec', codecPlayer]);
  if (Source?.isTypeSupported('video/mp4; codecs="avc1.640028"') && 'requestVideoFrameCallback' in HTMLVideoElement.prototype) all.push(['player', mediaPlayer]);
  return [...all, ['pictures', null]];
}

async function show(player, stop) {
  let broken, wake; const failed = new Promise((_, no) => { broken = no; wake = () => no(new DOMException('', 'AbortError')); }); failed.catch(() => {});
  const cut = new AbortController(); stop.addEventListener('abort', () => { cut.abort(); wake(); });
  const p = player?.((x) => broken(x)); let ticking;
  try {
    const r = await fetch('api/screen' + (p ? '?as=video' : ''), { signal: cut.signal });
    if (r.status === 401) { showLogin(); return; }
    if (r.status === 501 && p) throw new CannotPlay();
    if (!r.ok) throw Error((await r.json()).error);
    $('#screen').classList.remove('idle'); $('#screen-note').hidden = true; $('#screen-bar').hidden = false; openSocket(); showControl();
    rate.times = []; ticking = setInterval(() => rate.show(), 500);
    const reader = r.body.getReader(); let chunks = [], have = 0;
    const take = async (n) => {   // the next n bytes
      while (have < n) { const { done, value } = await Promise.race([reader.read(), failed]); if (done) throw Error('The connection to the iPhone ended.'); chunks.push(value); have += value.length; }
      if (chunks[0].length >= n) { const a = chunks[0]; have -= n; if (a.length === n) chunks.shift(); else chunks[0] = a.subarray(n); return a.subarray(0, n); }
      const all = new Uint8Array(have); let at = 0; for (const c of chunks) { all.set(c, at); at += c.length; }
      chunks = [all.subarray(n)]; have -= n; return all.subarray(0, n);
    };
    for (;;) {
      const h = await take(4), n = new DataView(h.buffer, h.byteOffset, 4).getUint32(0);
      if (n > 2e7) throw Error("That wasn't a picture.");
      if (!n) continue;
      const d = await take(n);
      if (!p) { const image = await createImageBitmap(new Blob([d], { type: 'image/jpeg' })); paint(image, image.width, image.height); image.close(); continue; }
      const v = new DataView(d.buffer, d.byteOffset, d.length);
      if (d[0] === 1) p.config(v.getUint16(5), v.getUint16(7), d.slice(9)); else p.frame(v.getUint32(1), d[0] === 2, d.slice(5));
    }
  } finally { clearInterval(ticking); cut.abort(); p?.close(); }
}

async function watch() {
  const stop = screen.stop = new AbortController(); let problem;
  delete $('#screen-note p').dataset.error; screen.running = true; $('#watch').disabled = true;
  try {
    for (const [how, player] of ways()) {
      screen.how = how;
      try { await show(player, stop.signal); break; } catch (x) { if (stop.signal.aborted || !player || !(x instanceof CannotPlay || x.name === 'NotSupportedError')) throw x; }
    }
  } catch (x) { if (!stop.signal.aborted) problem = x instanceof TypeError ? "The iPhone isn't answering." : x.message; }
  finally { stop.abort(); screen.running = false; $('#watch').disabled = false; closeSocket(); screenIdle(problem); showControl(); }
}
$('#watch').addEventListener('click', watch); $('#stop').addEventListener('click', stopScreen);
$('#rotate').addEventListener('click', () => $('#screen').classList.toggle('turned'));

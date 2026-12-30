// OkasiKit's web dashboard. Everything from the phone is put on the page as text,
// never as HTML: device names on the hotspot come from strangers' devices.
'use strict';
const $ = (s, e = document) => e.querySelector(s), $$ = (s) => [...document.querySelectorAll(s)];
const el = (tag, props = {}, ...kids) => { const e = Object.assign(document.createElement(tag), props); e.append(...kids); return e; };
let state, hours = 24, history, timer, mark = null;

class LoggedOut extends Error {}
async function api(path, body, signal) {
  const r = await fetch('api/' + path, body ? { method: 'POST', body: JSON.stringify(body), signal } : { signal });
  if (r.status === 401 && path !== 'login') { showLogin(); throw new LoggedOut(); }
  const text = await r.text();
  if (!r.ok) { let m; try { m = JSON.parse(text).error; } catch {} throw Error(m || 'The iPhone answered with an error.'); }
  return r.headers.get('content-type').includes('json') ? JSON.parse(text) : text;
}

function ask(text, yes) {
  const d = $('#ask'); $('p', d).textContent = text; $('.main', d).textContent = yes; d.returnValue = 'no'; d.showModal();
  return new Promise((done) => d.addEventListener('close', () => done(d.returnValue === 'yes'), { once: true }));
}
$('#ask').addEventListener('click', (e) => { if (e.target.value) $('#ask').close(e.target.value); });

// ---- Logging in

function showLogin() { clearInterval(timer); stopScreen(); state = null; showControl(); $('#app').hidden = true; $('#login').hidden = false; $('#password').focus(); }
$('#login').addEventListener('submit', async (e) => {
  e.preventDefault();
  const button = $('#login button'); button.disabled = true; $('#login-error').textContent = '';
  try { await api('login', { password: $('#password').value }); $('#password').value = ''; await start(); }
  catch (x) { $('#login-error').textContent = x instanceof TypeError ? "The iPhone isn't answering." : x.message; }
  button.disabled = false;
});
$('#logout').addEventListener('click', async () => { try { await api('logout', {}); } catch {} showLogin(); });

// ---- Status

const bytes = (n) => n >= 1e9 ? (n / 1e9).toFixed(n < 1e10 ? 1 : 0) + ' GB' : n >= 1e6 ? (n / 1e6).toFixed(0) + ' MB' : Math.round(n / 1e3) + ' KB';
const period = (s) => s >= 86400 ? `${Math.floor(s / 86400)} d ${Math.floor(s % 86400 / 3600)} h` : `${Math.floor(s / 3600)} h ${Math.floor(s % 3600 / 60)} min`;
const when = (t, o) => new Date(t * 1000).toLocaleString([], o);

function showState() {
  const { device: d, battery: b, dns, hotspot: h } = state;
  document.title = `${d.name} · OkasiKit`;
  $('#device strong').textContent = d.name;
  $('#device span').textContent = `${d.model} · iOS ${d.ios} · up ${period(d.uptime)}`;
  $('#level').textContent = b.level + '%';
  const source = b.plugged ? `${b.wireless ? 'wireless' : 'cable'}${b.watts ? ` ${b.watts} W` : ''}` : '';
  const facts = [['Status', b.paused ? `Paused at limit, ${source}` : b.charging ? `Charging, ${source}` : b.plugged ? `Not charging, ${source}` : 'On battery'],
    ...(b.charging ? [['Into battery', b.power.toFixed(1) + ' W']] : []), ['Temperature', b.temperature.toFixed(1) + ' °C'],
    ...(b.design ? [['Maximum capacity', `${Math.round(100 * b.capacity / b.design)}% of new`]] : []), ['Charge cycles', b.cycles.toLocaleString()]];
  $('#facts').replaceChildren(...facts.map(([k, v]) => el('div', {}, el('dt', { textContent: k }), el('dd', { textContent: v }))));

  const used = d.total ? 1 - d.free / d.total : 0, fill = el('i'); fill.style.width = used * 100 + '%';
  $('#storage').replaceChildren(el('div', { className: 'bar' }, fill), el('p', { className: 'quiet', textContent: `${bytes(d.free)} free of ${bytes(d.total)}` }));

  const pick = $('#resolver');
  if (!pick.options.length) pick.append(...dns.providers.map((p) => new Option(`${p.name} — ${p.detail}`, p.id)));
  if (document.activeElement !== pick && !pick.dataset.choosing) { pick.value = dns.provider; $('#custom').hidden = dns.provider !== 'custom'; }
  if (document.activeElement !== $('#address') && !pick.dataset.choosing) $('#address').value = dns.custom;
  if (!pick.dataset.choosing) $('#dns-state').textContent = dns.provider === 'system' ? 'Using the DNS of whatever network the iPhone is on.' : !dns.checked ? 'Checking…' : dns.error ? dns.error + '.'
    : !dns.online ? 'No answer. The iPhone is offline, or this network blocks encrypted DNS.' : dns.adsBlocked ? 'Working. Ads are blocked.' : "Working. This resolver doesn't block ads.";

  const none = (t) => el('p', { className: 'quiet', textContent: t });
  $('#clients').replaceChildren(!h.known ? none('Turn on Device Controls in Personal Hotspot to see the devices on the hotspot.') : !h.on && !(h.controls && h.clients.length) ? none('Personal Hotspot is off.') : !h.clients.length ? none('No devices connected.')
    : h.controls ? controlled(h.clients) : el('table', {}, el('thead', {}, el('tr', {}, ...['Name', 'Kind', 'Address', 'MAC'].map((t) => el('th', { textContent: t })))),
      el('tbody', {}, ...h.clients.map((c) => el('tr', {}, ...[c.name || 'Unknown device', c.kind || '–', c.ip, c.mac].map((t) => el('td', { textContent: t })))))));
  showRelay();
  if (!screen.running) screenIdle();
  showControl();
}

// With Device Controls: what each device uses, and a button that cuts it off.
const reasons = { you: 'Blocked', limit: 'Data limit reached', new: 'Waiting to be allowed' };
function controlled(clients) {
  const row = (c) => {
    const b = el('button', { type: 'button', textContent: c.why ? 'Allow' : 'Block' });
    b.setAttribute('aria-label', `${b.textContent} ${c.name}`);
    b.addEventListener('click', async () => {
      if (!c.why && !await ask(`Cut ${c.name} off from the internet? If it's the device you're using now, you may not be able to undo this from here.`, 'Block')) return;
      b.disabled = true;
      try { await api('hotspot', { mac: c.mac, block: !c.why }); setTimeout(refresh, 1200); } catch (x) { b.disabled = false; if (!(x instanceof LoggedOut)) b.textContent = x.message; }
    });
    const now = c.why ? reasons[c.why] || 'Blocked' : `↓ ${bytes(c.down)}/s ↑ ${bytes(c.up)}/s`;
    return el('tr', {}, ...[c.name, c.kind || '–', c.ip || 'Not connected', now, `${bytes(c.day)} today, ${bytes(c.month)} this month`].map((t) => el('td', { textContent: t })), el('td', {}, b));
  };
  return el('table', {}, el('thead', {}, el('tr', {}, ...['Name', 'Kind', 'Address', 'Now', 'Used', ''].map((t) => el('th', { textContent: t })))), el('tbody', {}, ...clients.map(row)));
}

async function refresh() {
  try { state = await api('state'); $('#offline').hidden = true; showState(); }
  catch (x) { if (x instanceof LoggedOut) return; $('#offline').hidden = false; }
}

// ---- Battery charts: one measure each, with the same time axis and a shared cross-hair

const NS = 'http://www.w3.org/2000/svg';
const svg = (tag, a = {}, text) => { const e = document.createElementNS(NS, tag); for (const k in a) e.setAttribute(k, a[k]); if (text != null) e.textContent = text; return e; };
const CHARTS = [
  { title: 'Level', at: 1, color: 'level', fill: true, unit: (v) => Math.round(v) + '%', scale: () => [0, 100, 50] },
  { title: 'Temperature', at: 2, color: 'temp', unit: (v) => v.toFixed(1) + ' °C', scale: (lo, hi) => { lo = Math.floor(lo / 5) * 5; hi = Math.max(lo + 10, Math.ceil(hi / 5) * 5); return [lo, hi, hi - lo > 10 ? 10 : 5]; } },
  { title: 'Power', at: 3, color: 'power', fill: true, unit: (v) => Math.abs(v) < .05 ? '0 W' : `${Math.abs(v).toFixed(1)} W ${v > 0 ? 'in' : 'out'}`,
    scale: (lo, hi) => { lo = Math.min(0, lo); hi = Math.max(0, hi); const r = Math.max(2, hi - lo), s = r > 24 ? 10 : r > 10 ? 5 : r > 4 ? 2 : 1; return [Math.floor(lo / s) * s, Math.max(s, Math.ceil(hi / s) * s), s]; } },
  { title: 'Maximum capacity', at: 5, color: 'cap', all: true, unit: (v) => v.toFixed(1) + '%', scale: (lo, hi) => [Math.floor(lo / 5) * 5 - 5, Math.ceil(hi / 5) * 5 + 5, 5] },
];

function ticks(from, to) {
  const days = (to - from) / 86400, out = [], d = new Date(from * 1000);
  if (hours === 24) { d.setMinutes(0, 0, 0); d.setHours(Math.floor(d.getHours() / 6) * 6); for (; d / 1000 < to; d.setHours(d.getHours() + 6)) out.push([d / 1000, d.toLocaleTimeString([], { hour: 'numeric' })]); }
  else { d.setHours(0, 0, 0, 0); const step = days <= 8 ? 1 : Math.ceil(days / 6); for (; d / 1000 < to; d.setDate(d.getDate() + step)) out.push([d / 1000, d.toLocaleDateString([], days <= 8 ? { weekday: 'short' } : { day: 'numeric', month: 'short' })]); }
  return out.filter(([t]) => t >= from);
}

function drawCharts() {
  if (!history) return;
  const { from, to, gap, rows } = history, box = $('#charts'), W = Math.max(260, box.clientWidth), H = 118, right = 42, top = 8, bottom = 20, pw = W - right, ph = H - top - bottom;
  const X = (t) => (t - from) / (to - from) * pw;
  $('#chart-note').textContent = rows.length ? 'Shaded: on a charger.' : 'Nothing recorded for this period yet.';
  const near = mark == null || !rows.length ? null : rows.reduce((a, r) => Math.abs(r[0] - mark) < Math.abs(a[0] - mark) ? r : a);
  const seen = near && Math.abs(near[0] - mark) <= gap ? near : null;
  box.replaceChildren(...CHARTS.filter((c) => !c.all || (hours === 0 && rows.some((r) => r[5]))).map((c) => {
    const data = rows.filter((r) => (c.at !== 5 && c.at !== 2) || r[c.at]), vs = data.map((r) => r[c.at]);
    const [lo, hi, step] = c.scale(vs.length ? Math.min(...vs) : 0, vs.length ? Math.max(...vs) : 1), Y = (v) => top + (hi - Math.max(lo, Math.min(hi, v))) / (hi - lo) * ph;
    const s = svg('svg', { viewBox: `0 0 ${W} ${H}`, role: 'img', 'aria-label': data.length ? `${c.title}: now ${c.unit(vs.at(-1))}, lowest ${c.unit(Math.min(...vs))}, highest ${c.unit(Math.max(...vs))}` : c.title });
    for (let i = 0; i < rows.length; i++) if (rows[i][4]) { let j = i; while (j + 1 < rows.length && rows[j][4] && rows[j + 1][0] - rows[j][0] <= gap) j++; if (j > i) s.append(svg('rect', { class: 'plug', x: X(rows[i][0]), y: top, width: X(rows[j][0]) - X(rows[i][0]), height: ph })); i = j; }
    for (let v = lo; v <= hi + 1e-9; v += step) s.append(svg('line', { class: v === 0 && lo < 0 ? 'zero' : 'grid', x1: 0, x2: pw, y1: Y(v), y2: Y(v) }), svg('text', { x: pw + 6, y: Y(v) + 4 }, c.at === 2 ? v + '°' : c.at === 3 ? v + ' W' : v + '%'));
    let end = -99; for (const [t, name] of ticks(from, to)) { const x = X(t); if (x < end + 14 || x > pw - 8) continue; s.append(svg('text', { x: Math.max(0, x - 10), y: H - 5 }, name)); end = x + name.length * 6; }
    const runs = []; data.forEach((r, i) => { if (!i || r[0] - data[i - 1][0] > gap) runs.push([]); runs.at(-1).push([X(r[0]).toFixed(1), Y(r[c.at]).toFixed(1)]); });
    const color = `var(--${c.color})`;
    for (const r of runs) {
      const line = r.map((p) => p.join()).join('L');
      if (c.fill) s.append(svg('path', { d: `M${r[0][0]},${Y(Math.max(lo, 0))}L${line}L${r.at(-1)[0]},${Y(Math.max(lo, 0))}Z`, style: `fill:${color};opacity:.15` }));
      s.append(svg('path', { d: 'M' + line, style: `fill:none;stroke:${color};stroke-width:2;stroke-linejoin:round;stroke-linecap:round` }));
    }
    const dot = near ? seen && ((c.at !== 5 && c.at !== 2) || seen[c.at]) ? seen : null : data.at(-1);
    if (seen) s.append(svg('line', { class: 'cross', x1: X(seen[0]), x2: X(seen[0]), y1: top, y2: top + ph }));
    if (dot) s.append(svg('circle', { cx: X(dot[0]), cy: Y(dot[c.at]), r: 5, style: `fill:${color};stroke:var(--card);stroke-width:2` }));
    const text = near ? dot ? `${when(dot[0], hours === 24 ? { hour: 'numeric', minute: '2-digit' } : { day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit' })} · ${c.unit(dot[c.at])}` : 'No record' : !data.length ? '' : c.unit(Math.min(...vs)) === c.unit(Math.max(...vs)) ? c.unit(vs[0]) : `${c.unit(Math.min(...vs))} to ${c.unit(Math.max(...vs))}`;
    return el('div', { className: 'chart' }, el('p', {}, el('b', { textContent: c.title }), el('span', { textContent: text })), s);
  }));
}
const point = (e) => { const s = e.target.closest?.('svg'); if (!s || !history) return; const b = s.getBoundingClientRect(), pw = b.width - 42; mark = history.from + Math.min(1, Math.max(0, (e.clientX - b.left) / pw)) * (history.to - history.from); drawCharts(); };
$('#charts').addEventListener('pointermove', point); $('#charts').addEventListener('pointerdown', point);
$('#charts').addEventListener('pointerleave', () => { mark = null; drawCharts(); });
new ResizeObserver(() => drawCharts()).observe($('#battery'));

async function loadHistory() { const h = hours; try { const x = await api('history?hours=' + h); if (h === hours) { history = x; drawCharts(); } } catch {} }
$('.tabs').addEventListener('click', (e) => { if (!e.target.dataset.h) return; hours = +e.target.dataset.h; mark = null; $$('.tabs button').forEach((b) => b.setAttribute('aria-pressed', b === e.target)); loadHistory(); });

// ---- Private DNS and the phone

async function setDNS(id, custom) {
  $('#dns-state').textContent = 'Saving…';
  try { await api('set', { key: 'dns', value: id, custom }); delete $('#resolver').dataset.choosing; $('#dns-state').textContent = 'Checking…'; setTimeout(refresh, 3500); }
  catch (x) { if (!(x instanceof LoggedOut)) $('#dns-state').textContent = x.message; }
}
$('#resolver').addEventListener('change', (e) => {
  const own = e.target.value === 'custom'; $('#custom').hidden = !own;
  if (own && !$('#address').value) { e.target.dataset.choosing = 1; $('#dns-state').textContent = 'An https:// address (DNS over HTTPS), or a host name (DNS over TLS).'; $('#address').focus(); }
  else setDNS(e.target.value, $('#address').value);
});
$('#address').addEventListener('input', () => { $('#resolver').dataset.choosing = 1; });   // refreshing leaves it alone until it's saved
$('#custom').addEventListener('submit', (e) => { e.preventDefault(); setDNS('custom', $('#address').value.trim()); });

$('#clean').addEventListener('click', async (e) => {
  if (!await ask('Clear the caches, logs and leftovers chosen under Clean Up?', 'Clean up')) return;
  e.target.disabled = true; $('#phone-state').textContent = 'Cleaning…';
  try { const r = await api('do', { action: 'clean' }); $('#phone-state').textContent = `Freed ${bytes(r.bytes)} from ${r.items} items.`; refresh(); } catch (x) { $('#phone-state').textContent = x.message; }
  e.target.disabled = false;
});
$('#respring').addEventListener('click', async () => {
  if (!await ask('Restart SpringBoard? Open apps close, and the iPhone goes to its Lock Screen.', 'Respring')) return;
  try { await api('do', { action: 'respring' }); $('#phone-state').textContent = 'Respringing…'; } catch (x) { $('#phone-state').textContent = x.message; }
});

// ---- Private Relay

let relayBusy = false;
function showRelay() {
  const r = state.relay; if (!r || relayBusy) return;
  $('#relay-on').checked = r.on; $('#relay-lan').checked = r.lan; $('#relay-lan').disabled = !r.on;
  $('#relay-state').textContent = !r.on ? 'Off' : r.available == null ? 'Starting…' : r.available ? 'Ready' : "Not available. Is Private Relay on in the iPhone's iCloud settings?";
  $('#relay-password summary').textContent = r.password ? 'Change password' : 'Choose a password';
}
async function setRelay(body) {
  relayBusy = true; $('#relay-error').textContent = ''; let ok = false;
  try { await api('relay', body); ok = true; setTimeout(refresh, 3000); } catch (x) { if (!(x instanceof LoggedOut)) $('#relay-error').textContent = x instanceof TypeError ? 'Not saved.' : x.message; }
  relayBusy = false; await refresh(); return ok;
}
$('#relay-on').addEventListener('change', (e) => {
  if (!e.target.checked || state.relay.password) return setRelay({ on: e.target.checked });
  e.target.checked = false; $('#relay-password').open = true; $('#relay-new').focus(); $('#relay-error').textContent = 'Choose a password first. Sharing turns on when you save it.';
});
$('#relay-lan').addEventListener('change', (e) => setRelay({ lan: e.target.checked }));
$('#relay-password form').addEventListener('submit', async (e) => {
  e.preventDefault(); const b = $('button', e.target); b.disabled = true;
  if (await setRelay({ password: $('#relay-new').value, dashboard: $('#relay-dash').value, ...(state.relay.password ? {} : { on: true }) })) { e.target.reset(); $('#relay-password').open = false; }
  b.disabled = false;
});
async function loadGuide() {
  // The address this page was opened by is one that reaches the iPhone.
  const fill = (s) => s.replaceAll('{host}', location.hostname);
  const copy = (text) => {
    const b = el('button', { type: 'button', textContent: 'Copy' }), code = el('code', { textContent: text });
    b.setAttribute('aria-label', 'Copy ' + text);
    b.addEventListener('click', async () => {   // browsers only have a clipboard on encrypted pages
      try { await navigator.clipboard.writeText(text); } catch { getSelection().selectAllChildren(code); document.execCommand('copy'); getSelection().removeAllRanges(); }
      b.textContent = 'Copied'; setTimeout(() => { b.textContent = 'Copy'; }, 1500);
    });
    return el('div', { className: 'code' }, code, b);
  };
  $('#relay-guide').replaceChildren(...(await api('relay-guide')).flatMap((g) => [el('h3', { textContent: g.title }),
    ...(g.rows ? [el('dl', {}, ...g.rows.map(([k, v]) => el('div', {}, el('dt', { textContent: k }), el('dd', { textContent: fill(v) }))))] : []),
    ...g.text.split('\n\n').map((t) => el('p', { textContent: t })), ...(g.code || []).map((c) => copy(fill(c)))]));
}

// ---- Settings, as the phone's own pages describe them

async function save(item, value, row) {
  $('em', row)?.remove();
  if (item.key === 'tailscaleEnabled' && !value && !await ask("Turn Tailscale off? If that's how you're connected, this page stops working until you turn it on again on the iPhone.", 'Turn off')) return false;
  try { item.value = (await api('set', { key: item.key, value })).value; return true; }
  catch (x) { if (!(x instanceof LoggedOut)) row.children[0].append(el('em', { textContent: ' ' + (x instanceof TypeError ? 'Not saved.' : x.message) })); return false; }
}
function control(item) {
  const id = 'set-' + item.key, row = el('div', { className: 'item' }, el('label', { htmlFor: id, textContent: item.label }));
  if (item.type === 'switch') {
    const c = el('input', { type: 'checkbox', id, checked: !!item.value });
    c.addEventListener('change', async () => { if (!await save(item, c.checked, row)) c.checked = !!item.value; count(row); });
    row.append(c);
  } else if (item.type === 'choice') {
    const c = el('select', { id }); item.values.forEach((v, i) => c.append(new Option(item.titles[i], i))); c.value = item.values.indexOf(item.value);
    c.addEventListener('change', async () => { if (!await save(item, item.values[c.value], row)) c.value = item.values.indexOf(item.value); });
    row.append(c);
  } else {
    const whole = item.max > 1, text = (v) => whole ? v + '%' : Math.round(v * 100) + '%', o = el('output', { textContent: text(item.value) }), c = el('input', { type: 'range', id, min: item.min, max: item.max, step: whole ? 5 : .05 }); c.value = item.value;
    c.addEventListener('input', () => { o.textContent = text(+c.value); });
    c.addEventListener('change', async () => { await save(item, +c.value, row); c.value = item.value; o.textContent = text(item.value); });
    row.append(el('span', { className: 'row' }, c, o));
  }
  return row;
}
function count(row) { const d = row.closest('details'), all = [...d.querySelectorAll('input[type=checkbox]')]; $('summary span', d).textContent = all.length ? `${all.filter((c) => c.checked).length} of ${all.length} on` : ''; }
async function loadSettings() {
  const pages = await api('settings');
  $('#pages').replaceChildren(...pages.map((p) => el('details', {}, el('summary', { textContent: p.title }), ...p.items.map(control))));
  $$('#pages details').forEach((d) => { $('summary', d).append(el('span')); count(d); });
}

// ---- Logs

async function loadLog() {
  const pre = $('#log-text');
  try { pre.textContent = await api('log?name=' + encodeURIComponent($('#log').value)) || 'This log is empty.'; pre.scrollTop = pre.scrollHeight; } catch (x) { if (!(x instanceof LoggedOut)) pre.textContent = x.message; }
}
async function loadLogs() {
  const { logs, crashes } = await api('logs'), pick = $('#log');
  if (!pick.options.length) pick.append(...logs.map((n) => new Option(n)));
  $('#crashes').replaceChildren(crashes.length ? el('table', {}, el('tbody', {}, ...crashes.map((c) => el('tr', {}, el('td', { textContent: c.name }), el('td', { textContent: when(c.time, { dateStyle: 'medium', timeStyle: 'short' }) }))))) : el('p', { className: 'quiet', textContent: 'None.' }));
  await loadLog();
}
$('#log').addEventListener('change', loadLog); $('#reload').addEventListener('click', () => loadLogs().catch(() => {}));

// ----

async function start() {
  state = await api('state');
  $('#login').hidden = true; $('#app').hidden = false; $('#offline').hidden = true;
  showState(); loadHistory(); loadSettings().catch(() => {}); loadGuide().catch(() => {}); loadLogs().catch(() => {});
  clearInterval(timer); let n = 0;
  timer = setInterval(() => { if (document.hidden) return; refresh(); if (++n % 6 === 0) loadHistory(); }, 10000);
}
document.addEventListener('visibilitychange', () => { if (!document.hidden && !$('#app').hidden) refresh(); });
// Once the other two files are there too.
document.addEventListener('DOMContentLoaded', () => start().catch((x) => { if (!(x instanceof LoggedOut)) { showLogin(); $('#login-error').textContent = "The iPhone isn't answering."; } }));

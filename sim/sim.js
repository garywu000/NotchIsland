// NotchIsland simulator: a simulated MacBook Pro desktop whose island is driven by engine.js,
// a port of the app's own state machine. Sizes are macOS points on a 1512 x 982 screen.
import * as E from './engine.js';

const SW = 1512, SH = 982, NOTCH_W = 185, MB = 32;
const RM = matchMedia('(prefers-reduced-motion: reduce)');
const T = () => performance.now() / 1000;
const clamp = (v, a, b) => Math.min(b, Math.max(a, v));
const esc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));

// ───────── Glyphs (SF-Symbol-like, drawn here) ─────────
const P = {
  note: '<path d="M9 18V5l11-2v13"/><circle cx="6" cy="18" r="3"/><circle cx="17" cy="16" r="3"/>',
  play: '<path class="f" d="M7 4.5v15l12.5-7.5z"/>',
  pause: '<path class="f" d="M7 5h3.5v14H7zM13.5 5H17v14h-3.5z"/>',
  back: '<path class="f" d="M11.5 12 21 5.5v13zM2.5 12 12 5.5v13z"/>',
  fwd: '<path class="f" d="M12.5 12 3 5.5v13zM21.5 12 12 5.5v13z"/>',
  airplay: '<path d="M6.3 16.5a8 8 0 1 1 11.4 0M8.8 14a4.5 4.5 0 1 1 6.4 0"/><path class="f" d="M12 13.5l5 7H7z"/>',
  airpods: '<path d="M7.5 3.5a3.5 3.5 0 0 0-1 6.8V19a1.5 1.5 0 0 0 3 0V7a3.5 3.5 0 0 0-2-3.5zM16.5 3.5a3.5 3.5 0 0 1 1 6.8V19a1.5 1.5 0 0 1-3 0V7a3.5 3.5 0 0 1 2-3.5z"/>',
  trash: '<path d="M4 6.5h16M9.5 6.5V4.5h5v2M6 6.5l1 13.5h10l1-13.5M10 10v7M14 10v7"/>',
  notepage: '<rect x="5" y="3.5" width="14" height="17" rx="2.5"/><path d="M8.5 8.5h7M8.5 12h7M8.5 15.5h4"/>',
  speaker1: '<path class="f" d="M4 9.5h3.2L11.5 6v12l-4.3-3.5H4z"/><path d="M15 10a3 3 0 0 1 0 4"/>',
  speaker3: '<path class="f" d="M4 9.5h3.2L11.5 6v12l-4.3-3.5H4z"/><path d="M15 10a3 3 0 0 1 0 4M17.6 7.6a6.4 6.4 0 0 1 0 8.8M20 5.3a9.6 9.6 0 0 1 0 13.4"/>',
  timer: '<circle cx="12" cy="13.5" r="7.5"/><path d="M12 9.5v4l2.5 2M10 2.5h4"/>',
  mic: '<rect x="9" y="3" width="6" height="11" rx="3"/><path d="M5.5 11a6.5 6.5 0 0 0 13 0M12 17.5V21"/>',
  micslash: '<path d="M9 5.5a3 3 0 0 1 6 0V11M15 13.5A3 3 0 0 1 9 11V9M5.5 11a6.5 6.5 0 0 0 11 4.7M18.5 11a6.4 6.4 0 0 1-.4 2.2M12 17.5V21M3 3l18 18"/>',
  video: '<rect x="2.5" y="6.5" width="13" height="11" rx="2.5"/><path d="M15.5 10.5 21.5 7v10l-6-3.5z"/>',
  moon: '<path d="M20 14.5A8 8 0 0 1 9.5 4a8 8 0 1 0 10.5 10.5z"/>',
  cup: '<path d="M4 8h12v5a5 5 0 0 1-5 5H9a5 5 0 0 1-5-5zM16 9.5h1.5a2.5 2.5 0 0 1 0 5H16M3 21h15"/>',
  half: '<circle cx="12" cy="12" r="8.5"/><path class="f" d="M12 3.5a8.5 8.5 0 0 0 0 17z"/>',
  cal: '<rect x="3.5" y="5" width="17" height="15" rx="2.5"/><path d="M3.5 10h17M8 3v4M16 3v4"/>',
  sparkle: '<path class="f" d="M12 2.5c.6 4.6 2.9 6.9 7.5 7.5-4.6.6-6.9 2.9-7.5 7.5-.6-4.6-2.9-6.9-7.5-7.5 4.6-.6 6.9-2.9 7.5-7.5z"/>',
  terminal: '<rect x="2.5" y="4" width="19" height="16" rx="3"/><path d="M7 9.5l3 2.5-3 2.5M12.5 15h4.5"/>',
  check: '<path d="M5 12.5l4.5 4.5L19 7.5"/>',
  xmark: '<path d="M6 6l12 12M18 6 6 18"/>',
  thermo: '<path d="M10 14.5V5a2 2 0 0 1 4 0v9.5a4 4 0 1 1-4 0z"/><path d="M12 9v7"/>',
  chip: '<rect x="5" y="5" width="14" height="14" rx="2.5"/><path d="M9 2v3M15 2v3M9 19v3M15 19v3M2 9h3M2 15h3M19 9h3M19 15h3"/>',
  flame: '<path class="f" d="M12 2.5c1 3.5 5.5 5.5 5.5 11a5.5 5.5 0 0 1-11 0c0-2.6 1.3-4.2 2.5-5.3.2 1.8 1 2.8 2 3.3-.4-3.3.4-6.4 1-9z"/>',
  caps: '<path d="M12 4 4.5 12H8v5h8v-5h3.5z"/><path d="M8 20.5h8"/>',
  capsf: '<path class="f" d="M12 4 4.5 12H8v5h8v-5h3.5z"/><path d="M8 20.5h8"/>',
  spaces: '<rect x="2.5" y="7" width="14" height="11" rx="2"/><path d="M7 7V5a1.5 1.5 0 0 1 1.5-1.5H20A1.5 1.5 0 0 1 21.5 5v9A1.5 1.5 0 0 1 20 15.5h-3.5"/>',
  bolt: '<path class="f" d="M13 2 4.5 13.5H11L10 22l8.5-11.5H12z"/>',
  batt: '<rect x="2" y="7" width="17" height="10" rx="2.6"/><path d="M21.5 10.5v3"/>',
  plug: '<path d="M8 3v5M16 3v5M5.5 8h13v3a6.5 6.5 0 0 1-13 0zM12 17.5V21"/>',
  headphones: '<path d="M4 15v-3a8 8 0 0 1 16 0v3"/><rect x="3" y="14" width="4.5" height="7" rx="1.8"/><rect x="16.5" y="14" width="4.5" height="7" rx="1.8"/>',
  speaker: '<path class="f" d="M4 9.5h3.2L11.5 6v12l-4.3-3.5H4z"/><path d="M15 10a3 3 0 0 1 0 4M17.6 7.6a6.4 6.4 0 0 1 0 8.8"/>',
  speaker0: '<path class="f" d="M4 9.5h3.2L11.5 6v12l-4.3-3.5H4z"/><path d="M15.5 9.5l5 5M20.5 9.5l-5 5"/>',
  sun: '<circle cx="12" cy="12" r="3.6"/><path d="M12 3v2.4M12 18.6V21M3 12h2.4M18.6 12H21M5.6 5.6l1.7 1.7M16.7 16.7l1.7 1.7M5.6 18.4l1.7-1.7M16.7 7.3l1.7-1.7"/>',
  camera: '<path d="M3 8.5A2 2 0 0 1 5 6.5h2.5L9 4.5h6l1.5 2H19a2 2 0 0 1 2 2V18a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/><circle cx="12" cy="13" r="3.8"/>',
  notes: '<path d="M5 6h14M5 10h14M5 14h10M5 18h7"/>',
  doc: '<path d="M6 3h8l4 4v14H6z"/><path d="M14 3v4h4"/>',
  photo: '<rect x="3" y="5" width="18" height="14" rx="2.5"/><circle cx="8.5" cy="10" r="1.8"/><path d="M21 16l-5.5-5.5L6 19"/>',
  link: '<path d="M10 14a4 4 0 0 0 5.7 0l3-3a4 4 0 0 0-5.7-5.7l-1 1M14 10a4 4 0 0 0-5.7 0l-3 3a4 4 0 0 0 5.7 5.7l1-1"/>',
  tray: '<path d="M3 13h5l1.5 3h5L16 13h5v6H3zM12 3v9M8.5 8.5 12 12l3.5-3.5"/>',
  pin: '<path d="M9 3h6l-1 6 3 3v2H7v-2l3-3zM12 14v7"/>',
  search: '<circle cx="10.5" cy="10.5" r="6"/><path d="M15 15l5.5 5.5"/>',
  wifi: '<path d="M2 9a14 14 0 0 1 20 0M5.5 12.6a9 9 0 0 1 13 0M9 16a4 4 0 0 1 6 0"/><circle class="f" cx="12" cy="19" r="1.3"/>',
  bt: '<path d="M7 7l10 10-5 4V3l5 4L7 17"/>',
  lock: '<rect x="5" y="10.5" width="14" height="10" rx="2"/><path d="M8 10.5V7.5a4 4 0 0 1 8 0v3"/>',
  cloud: '<path d="M7 18h10.5a4.5 4.5 0 0 0 .5-9 6 6 0 0 0-11.5 1.5A3.8 3.8 0 0 0 7 18z"/>',
  globe: '<circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3c2.8 3 2.8 15 0 18M12 3c-2.8 3-2.8 15 0 18"/>',
  cc: '<rect x="3" y="5" width="18" height="6" rx="3"/><rect x="3" y="13" width="18" height="6" rx="3"/><circle class="f" cx="8" cy="8" r="1.6"/><circle class="f" cx="16" cy="16" r="1.6"/>',
  grid: '<rect x="4" y="4" width="6.5" height="6.5" rx="1.5"/><rect x="13.5" y="4" width="6.5" height="6.5" rx="1.5"/><rect x="4" y="13.5" width="6.5" height="6.5" rx="1.5"/><rect x="13.5" y="13.5" width="6.5" height="6.5" rx="1.5"/>',
  arrows: '<path d="M8 4v16M4 8l4-4 4 4M16 20V4M12 16l4 4 4-4"/>',
  chev: '<path d="M9 6l6 6-6 6"/>',
  shot: '<path d="M4 8V5.5A1.5 1.5 0 0 1 5.5 4H8M16 4h2.5A1.5 1.5 0 0 1 20 5.5V8M20 16v2.5a1.5 1.5 0 0 1-1.5 1.5H16M8 20H5.5A1.5 1.5 0 0 1 4 18.5V16"/><circle cx="12" cy="12" r="3"/>',
  kbd: '<rect x="2.5" y="6" width="19" height="12" rx="2.5"/><path d="M6 10h.01M10 10h.01M14 10h.01M18 10h.01M7 14h10"/>',
  hand: '<path d="M8 12V6.5a1.5 1.5 0 0 1 3 0V11V4.5a1.5 1.5 0 0 1 3 0V11V6a1.5 1.5 0 0 1 3 0v8a7 7 0 0 1-7 7h-.5a6 6 0 0 1-5-2.7L2.8 14.6a1.5 1.5 0 0 1 2.4-1.8L8 15.5"/>',
};
const g = (name, extra = '') =>
  `<svg class="g" viewBox="0 0 24 24" aria-hidden="true" ${extra}>${(P[name] || '').replace(/class="f"/g, 'fill="currentColor" stroke="none"')}</svg>`;
const ringSVG = (p, color, size = 21, stroke = 3, fill = false) => {
  const r = (size - stroke) / 2, c = 2 * Math.PI * r;
  return `<svg class="s-ring${fill ? ' fill-in' : ''}" viewBox="0 0 ${size} ${size}" style="width:${size}px;height:${size}px;color:${color};--c:${c.toFixed(2)};--off:${(c * (1 - p)).toFixed(2)}"><circle class="tr" cx="${size / 2}" cy="${size / 2}" r="${r}" style="stroke-width:${stroke}"/><circle class="va" cx="${size / 2}" cy="${size / 2}" r="${r}" style="stroke-width:${stroke};stroke-dasharray:${c.toFixed(2)};stroke-dashoffset:${(c * (1 - p)).toFixed(2)}"/></svg>`;
};
const CHECK = '<span class="chk"><svg viewBox="0 0 24 24"><path d="M5 12.5l4.5 4.5L19 7.5"/></svg></span>';
const mmss = (s) => { s = Math.max(0, Math.ceil(s)); const h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), x = s % 60; return h ? `${h}:${String(m).padStart(2, '0')}:${String(x).padStart(2, '0')}` : `${m}:${String(x).padStart(2, '0')}`; };
const elapsedLabel = (s) => s < 60 ? `${Math.floor(s)}s` : s < 3600 ? `${Math.floor(s / 60)}m` : `${Math.floor(s / 3600)}h ${String(Math.floor((s % 3600) / 60)).padStart(2, '0')}m`;
const clockText = () => new Date().toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' });
const dateText = () => new Date().toLocaleDateString([], { weekday: 'short', month: 'short', day: 'numeric' });

// ───────── Springs (SwiftUI-style response / damping) ─────────
class Spring {
  constructor(v) { this.v = v; this.t = v; this.vel = 0; this.resp = 0.3; this.damp = 0.85; }
  to(t, resp, damp) { this.t = t; this.resp = resp; this.damp = damp; }
  step(dt) {
    const k = (2 * Math.PI / this.resp) ** 2, c = 4 * Math.PI * this.damp / this.resp;
    for (let i = 0; i < 4; i++) { this.vel += (-k * (this.v - this.t) - c * this.vel) * dt / 4; this.v += this.vel * dt / 4; }
    if (Math.abs(this.v - this.t) < 0.05 && Math.abs(this.vel) < 0.05) { this.v = this.t; this.vel = 0; }
  }
  snap() { this.v = this.t; this.vel = 0; }
}

export function openSimulator({ onClose, returnFocus } = {}) {
  // Every timer and global listener belongs to this instance and dies with it.
  const ac = new AbortController(), sig = { signal: ac.signal };
  const timers = new Set();
  let closed = false;
  const frames = new Set();
  const frame = (fn) => { const id = requestAnimationFrame((t) => { frames.delete(id); if (!closed) fn(t); }); frames.add(id); return id; };
  const later = (fn, ms) => { const id = setTimeout(() => { timers.delete(id); if (!closed) fn(); }, ms); timers.add(id); return id; };
  // ───────── State (all sample data) ─────────
  const S = {
    music: { title: 'Daybreak', artist: 'Quiet Rooms', duration: 214, base: 61, since: null, playing: false, active: false },
    timer: null,            // { total, endsAt, paused, remaining, pausedAt, label }
    meeting: null,          // { id, title, start, end }
    agent: null,            // { id, name, project, state, started, finished }
    keepAwake: null,        // { endsAt }
    privacy: { mic: false, camera: false },
    focus: false, micMuted: false, dark: false, hideIcons: false,
    clipboard: [
      { text: 'Release notes, v0.9', kind: 'text', app: 'Notes', t: Date.now() - 9 * 60e3, pinned: true },
      { text: 'https://github.com/garywu000/NotchIsland', kind: 'link', app: 'Browser', t: Date.now() - 32 * 60e3 },
      { text: 'ssh build@staging-02', kind: 'text', app: 'Terminal', t: Date.now() - 2 * 3600e3 },
    ],
    shelf: [], screenshots: [{ id: 'sample://screenshot-0', t: Date.now() - 3600e3, kept: false }],
    battery: 82, charging: false, volume: 0.5, muted: false, brightness: 0.7, caps: false,
    clipQuery: '', clipSearch: false, appVol: [['Music', 0.82, false], ['Browser', 0.35, false], ['Video call', 0.64, false]],
    desktop: 1, desktops: 4, input: 0, copySeq: 0, rev: 0, timerPresets: false, newClip: false, newTile: false,
  };
  const INPUTS = [{ name: 'U.S.', short: 'A' }, { name: 'Pinyin – Simplified', short: '拼' }, { name: 'Romaji', short: 'あ' }];

  // ───────── DOM ─────────
  const root = document.createElement('div');
  root.className = 'sim';
  root.setAttribute('role', 'dialog');
  root.setAttribute('aria-modal', 'true');
  root.setAttribute('aria-label', 'NotchIsland simulator');
  root.innerHTML = `
    <div class="sim-top">
      <span class="sim-label"><b>Simulated Mac</b> · sample data · runs in your browser<span class="long"> · hover the notch to open the island</span></span>
      <div class="sim-top-actions">
        <a class="sim-btn primary" href="https://github.com/garywu000/NotchIsland/releases/latest/download/NotchIsland.dmg">Download for Mac</a>
        <button class="sim-btn" type="button" data-act="exit">Exit</button>
      </div>
    </div>
    <div class="sim-body">
      <div class="sim-stage">
        <div class="sim-device">
          <div class="sim-bezel">
            <div class="sim-screen" tabindex="-1">
              <div class="sim-wall"></div>
              <div class="sim-space">
                <div class="dicons">
                  <div class="dicon" data-file="Q4-deck.pdf"><div class="s-doc">PDF</div><span>Q4-deck.pdf</span></div>
                  <div class="dicon" data-file="hero.png"><div class="s-doc img"></div><span>hero.png</span></div>
                  <div class="dicon" data-file="assets.zip"><div class="s-doc" style="color:#555">ZIP</div><span>assets.zip</span></div>
                </div>
                <section class="win light" data-win="notes" style="left:150px;top:120px;width:520px;height:400px">
                  <div class="win-bar"><div class="lights"><i data-close></i><i></i><i></i></div><div class="t">Launch plan</div></div>
                  <div class="notes-body" contenteditable="plaintext-only" spellcheck="false"><h4>Launch plan</h4><p>Select any text in this note and press <mark>⌘C</mark>. The island confirms the copy, and it shows up in the <b>Clipboard</b> tab.</p><p>Ship the beta on Friday. Send the release notes to the team, then book the review for Monday at 10.</p><p>Ideas: drag a file from the desktop onto the notch to put it on the Shelf.</p></div>
                </section>
                <section class="win" data-win="term" style="left:720px;top:430px;width:560px;height:300px">
                  <div class="win-bar"><div class="lights"><i data-close></i><i></i><i></i></div><div class="t">notch-island — zsh</div></div>
                  <div class="term-body"><div><span class="p">~/notch-island</span> % <span class="c"># run a coding agent; the island tracks it</span></div><div class="term-out"></div><div><button type="button" data-act="agent">claude "fix the failing test"</button><button type="button" data-act="agent-input">needs approval</button></div></div>
                </section>
                <section class="win closed" data-win="music" style="left:430px;top:560px;width:420px;height:150px">
                  <div class="win-bar"><div class="lights"><i data-close></i><i></i><i></i></div><div class="t">Music</div></div>
                  <div class="music-body"><div class="s-art"></div><div><div class="mt">Daybreak</div><div class="ma">Quiet Rooms</div><div class="mc"><button type="button" data-act="prev">${g('back')}</button><button type="button" data-act="play" class="mplay">${g('play')}</button><button type="button" data-act="next">${g('fwd')}</button></div></div></div>
                </section>
              </div>
              <div class="sim-menubar">
                <div class="mb-l"><span style="width:13px;height:13px;border-radius:4px;background:rgba(255,255,255,.92);display:inline-block"></span><span class="app">Notes</span><span>File</span><span>Edit</span><span>Format</span><span>View</span><span>Window</span><span>Help</span></div>
                <div class="mb-r">
                  <span class="ico hidden-behind">${g('cloud')}</span><span class="ico hidden-behind">${g('lock')}</span>
                  <span class="ico">${g('bt')}</span><span class="pct"><span data-live="batt">82</span>%</span><span class="ico" data-live="batticon">${g('batt')}</span><span class="ico">${g('wifi')}</span><span class="ico">${g('search')}</span><span class="ico">${g('cc')}</span><span data-live="mbclock"></span>
                </div>
              </div>
              <div class="sim-veil"></div>
              <div class="sim-notch"></div>
              <div class="sim-island"><div class="shape"></div></div>
              <div class="sim-lens"></div><div class="sim-led"></div>
              <div class="dock">
                <div class="dk finder" data-app="finder"><svg viewBox="0 0 56 56" style="width:100%;height:100%"><path d="M28 6c-3 9-4 17-3 26h5" fill="none" stroke="#0b3a6e" stroke-width="2.2" stroke-linecap="round"/><rect x="15" y="18" width="3" height="7" rx="1.5" fill="#0b3a6e"/><rect x="38" y="18" width="3" height="7" rx="1.5" fill="#0b3a6e"/><path d="M14 37c8 6 20 6 28 0" fill="none" stroke="#0b3a6e" stroke-width="2.2" stroke-linecap="round"/></svg><span class="tip">Finder</span></div>
                <div class="dk notes running" data-app="notes">${g('notes')}<span class="tip">Notes</span></div>
                <div class="dk music" data-app="music">${g('note')}<span class="tip">Music</span></div>
                <div class="dk term running" data-app="term">${g('terminal')}<span class="tip">Terminal</span></div>
                <div class="dk cal" data-app="cal"><span data-live="dkmon">DEC</span><b data-live="dkday">1</b><span class="tip">Calendar</span></div>
                <div class="dk-sep"></div>
                <div class="dk trash" data-app="trash">${g('trash')}<span class="tip">Trash</span></div>
              </div>
              <div class="hint"></div>
              <div class="flash"></div>
            </div>
          </div>
          <div class="sim-chin"></div>
        </div>
      </div>
      <aside class="sim-drawer" aria-label="Scenarios">
        <h3>Make things happen</h3>
        <p class="lead">Everything here fires the same event the app reacts to on a real Mac. Or just use the desktop: hover the notch, copy text, drag a file onto it.</p>
        <div class="grp"><h4>Media and keys</h4><div class="bs">
          <button class="sb" data-act="play">${g('play')}Play music</button>
          <button class="sb" data-act="caps">${g('caps')}Caps Lock</button>
          <button class="sb" data-act="vol-">${g('speaker0')}Volume down<kbd>[</kbd></button>
          <button class="sb" data-act="vol+">${g('speaker')}Volume up<kbd>]</kbd></button>
          <button class="sb" data-act="bri-">${g('sun')}Dimmer<kbd>-</kbd></button>
          <button class="sb" data-act="bri+">${g('sun')}Brighter<kbd>=</kbd></button>
          <button class="sb" data-act="input">${g('kbd')}Input source</button>
          <button class="sb" data-act="space">${g('spaces')}Next desktop<kbd>⌥→</kbd></button>
        </div></div>
        <div class="grp"><h4>Power and devices</h4><div class="bs">
          <button class="sb" data-act="charge">${g('bolt')}Plug in charger</button>
          <button class="sb" data-act="lowbatt">${g('batt')}Low battery</button>
          <button class="sb" data-act="airpods">${g('headphones')}Connect AirPods</button>
          <button class="sb" data-act="shot">${g('shot')}Screenshot<kbd>⇧S</kbd></button>
        </div></div>
        <div class="grp"><h4>Your day</h4><div class="bs">
          <button class="sb" data-act="timer">${g('timer')}Timer, 1 min</button>
          <button class="sb" data-act="meeting">${g('cal')}Meeting in 12 min</button>
          <button class="sb" data-act="meeting-now">${g('cal')}Meeting starting</button>
          <button class="sb" data-act="call">${g('video')}Join a call</button>
          <button class="sb" data-act="agent">${g('sparkle')}Run an agent</button>
          <button class="sb" data-act="awake">${g('cup')}Keep awake</button>
        </div></div>
        <div class="grp"><h4>System health</h4><div class="bs">
          <button class="sb" data-act="hot">${g('thermo')}Mac running hot</button>
          <button class="sb" data-act="memory">${g('chip')}Low memory</button>
          <button class="sb wide" data-act="stuck">${g('flame')}An app gets stuck</button>
        </div></div>
        <div class="grp"><h4>Keyboard</h4><div class="keys-help">
          <kbd>⌥⌘N</kbd> or <kbd>I</kbd> open or close the island · <kbd>Esc</kbd> close it · <kbd>⌘C</kbd> copy · <kbd>Caps Lock</kbd> · <kbd>[</kbd> <kbd>]</kbd> volume · <kbd>-</kbd> <kbd>=</kbd> brightness · <kbd>⌥←</kbd> <kbd>⌥→</kbd> desktops · <kbd>⇧S</kbd> screenshot
        </div></div>
      </aside>
    </div>`;
  const pageY = scrollY;
  const background = [...document.body.children].filter((el) => el !== root && !el.inert && el.tagName !== 'SCRIPT');
  document.body.append(root);
  background.forEach((el) => { el.inert = true; });
  document.body.classList.add('sim-open');
  const $ = (s) => root.querySelector(s), $$ = (s) => [...root.querySelectorAll(s)];
  const screen = $('.sim-screen'), device = $('.sim-device'), stage = $('.sim-stage');
  const islandEl = $('.sim-island'), shape = islandEl.querySelector('.shape'), veil = $('.sim-veil');
  const hintEl = $('.hint');
  frame(() => root.classList.add('on'));

  // ───────── Fit the device to the stage ─────────
  let scale = 1;
  function fit() {
    const r = stage.getBoundingClientRect();
    const dw = (SW + 28) * 1.06, dh = SH + 32 + 22;
    scale = Math.min((r.width - 24) / dw, (r.height - 24) / dh, 1);
    device.style.transform = `scale(${scale}) translate(-50%, -50%)`;
  }
  fit();
  addEventListener('resize', fit, sig);

  // ───────── Engine ─────────
  const geometry = E.createGeometry({ screenWidth: SW, screenHeight: SH });
  const machine = E.createIslandMachine({ geometry, now: T() });
  const center = E.createActivityCenter();
  const dismissed = new Set();
  let primary = null;
  const toPoint = (e) => { const r = screen.getBoundingClientRect(); return { x: (e.clientX - r.left) / scale, y: (e.clientY - r.top) / scale }; };
  const send = (input) => machine.send(input, T());
  const transient = (event) => send({ type: 'transient', event });

  // Live activities, rebuilt from S and handed to the engine's ActivityCenter.
  function syncActivities() {
    const now = T();
    const m = S.music;
    if (m.active) center.update({ kind: 'nowPlaying', title: m.title, artist: m.artist, isPlaying: m.playing, duration: m.duration, elapsed: musicElapsed() }, now); else center.remove('nowPlaying');
    if (S.timer) center.update({ kind: 'timer', duration: S.timer.total, endDate: S.timer.paused ? now + S.timer.remaining : S.timer.endsAt, pausedRemaining: S.timer.paused ? S.timer.remaining : null, pausedAt: S.timer.pausedAt }, now); else center.remove('timer');
    if (S.meeting) center.update({ kind: 'upcomingEvent', id: S.meeting.id, title: S.meeting.title, start: S.meeting.start, end: S.meeting.end }, now); else center.remove('upcomingEvent');
    if (S.agent) center.update({ kind: 'agent', id: S.agent.id, name: S.agent.name, state: S.agent.state, startedAt: S.agent.started, finishedAt: S.agent.finished }, now); else center.remove('agent');
    if (S.keepAwake) center.update({ kind: 'external', id: 'keepAwake', title: 'Keep Awake', isInternal: true, state: 'running', endsAt: S.keepAwake.endsAt, updated: now }, now); else center.remove('external');
    const next = center.primary(now, { dismissedMeetings: dismissed, hideNowPlaying: S.focus }) || null;
    const priv = !next && (S.privacy.mic || S.privacy.camera);
    const live = !!next || priv;
    const style = next && next.kind === 'nowPlaying' ? { type: 'wings', leading: 44, trailing: 44 } : { type: 'wings', leading: 67.5, trailing: 67.5 };
    const changedKind = (primary && primary.kind) !== (next && next.kind) || (primary && next && primary.state !== next.state);
    primary = next; privacyOnly = priv;
    machine.setCompactStyle(style);
    if (live !== lastLive || changedKind) send({ type: 'activityChanged', isLive: live });
    lastLive = live;
  }
  let lastLive = false, privacyOnly = false;
  const musicElapsed = () => { const m = S.music; return Math.min(m.duration, m.base + (m.playing && m.since != null ? T() - m.since : 0)); };
  const timerRemaining = () => !S.timer ? 0 : S.timer.paused ? S.timer.remaining : Math.max(0, S.timer.endsAt - T());

  // ───────── Island rendering ─────────
  const sx = new Spring(SW / 2), sw = new Spring(NOTCH_W), sh = new Spring(MB), sr = new Spring(10), se = new Spring(0);
  let lastPres = 'idle', layer = null, layerKey = null;
  const presKey = (p) => p.type === 'transient' ? 'transient:' + p.kind : p.type === 'expanded' ? 'expanded' : p.type;

  function motionFor(from, to) {
    if (RM.matches) return [0.18, 1, 0.18, 1];
    if (to === 'transient:bluetooth' && from === 'compact') return [0.46, 0.8, 0.46, 0.8];
    if (from === 'transient:bluetooth' && to === 'compact') return [0.5, 0.86, 0.5, 0.86];
    if (to === 'transient:copied') return [0.36, 0.74, 0.36, 0.74];
    if (from === 'transient:copied') return [0.42, 0.88, 0.42, 0.88];
    if (to === 'expanded' && from !== 'expanded') return [0.33, 0.76, 0.38, 0.72];
    if (from === 'expanded' && to === 'compact') return [0.38, 0.72, 0.38, 0.72];
    if (from === 'expanded' && to === 'idle') return [0.28, 0.88, 0.34, 0.84];
    if (to === 'expanded') return [0.34, 0.82, 0.34, 0.82];
    return [0.25, 0.85, 0.25, 0.85];
  }

  let pulseFrom = 0;
  function frameFromSpec() {
    let s = machine.spec;
    const t = T();
    if (RM.matches && machine.stretch) s = { ...s, height: s.height - machine.stretch };
    if (!RM.matches && machine.presentation.type === 'idle' && t >= pulseFrom && t < pulseFrom + 0.6) s = { ...s, x: s.x - 8, width: s.width + 16, height: s.height + 7, earRadius: 8 };
    const key = presKey(machine.presentation);
    const [hr, hd, vr, vd] = motionFor(lastPres, key);
    sx.to(s.x + s.width / 2, hr, hd); sw.to(s.width, hr, hd); sh.to(s.height, vr, vd);
    sr.to(s.bottomRadius, hr, 1); se.to(s.earRadius, hr, 1);
    if (RM.matches) [sx, sw, sh, sr, se].forEach((sp) => sp.snap());
    lastPres = key;
  }

  function applyFrame(dt) {
    [sx, sw, sh, sr, se].forEach((sp) => sp.step(dt));
    const w = Math.max(NOTCH_W - 0.5, sw.v), h = Math.max(MB, sh.v);
    islandEl.style.left = (sx.v - w / 2) + 'px';
    islandEl.style.width = w + 'px';
    islandEl.style.height = h + 'px';
    islandEl.style.setProperty('--br', sr.v + 'px');
    islandEl.style.setProperty('--er', se.v + 'px');
    islandEl.style.setProperty('--rim', h > MB + 1 ? 1 : 0);
    const p = machine.presentation;
    islandEl.classList.toggle('shadow', p.type === 'expanded');
    root.classList.toggle('cam-on', S.privacy.camera || (p.type === 'expanded' && p.tab === 'mirror'));
    islandEl.classList.toggle('pinned', p.type === 'expanded' && p.mode === 'pinned');
    // Menu bar blur beside the island: full when open, lighter for pop-ups.
    const reach = p.type === 'expanded' ? 120 : p.type === 'transient' ? 48 : 0;
    veil.style.opacity = reach ? (p.type === 'expanded' ? 1 : 0.85) : 0;
    veil.style.left = (sx.v - w / 2 - reach) + 'px';
    veil.style.width = (w + 2 * reach) + 'px';
    veil.style.setProperty('--reach', reach + 'px');
  }

  function setLayer(key, html, extraClass = '') {
    if (key === layerKey) return layer;
    const old = layer;
    if (old) { const hadFocus = old.contains(document.activeElement); old.inert = true; old.classList.add('leave'); later(() => old.remove(), 160); if (hadFocus) screen.focus({ preventScroll: true }); }
    const el = document.createElement('div');
    el.className = 'isl-layer enter ' + extraClass;
    el.innerHTML = html;
    shape.append(el);
    frame(() => frame(() => el.classList.remove('enter')));
    layer = el; layerKey = key;
    return el;
  }

  const wings = (l, r, wing, h = MB, gap = NOTCH_W) =>
    `<div class="i-row" style="height:${h}px"><div class="i-wing" style="width:${wing}px;height:${h}px">${l}</div><div class="i-gap" style="width:${gap}px"></div><div class="i-wing" style="width:${wing}px;height:${h}px">${r}</div></div>`;
  const band = (w, h, inner, pad = 22) => `<div class="pop" style="width:${w}px;height:${h}px"><div style="height:${MB}px;flex:none"></div><div class="pop-band" style="flex:1;padding:0 ${pad}px 3px">${inner}</div></div>`;

  function compactHTML(a) {
    const s = machine.spec, wing = (s.width - NOTCH_W) / 2;
    if (!a) {   // privacy only
      return `<div class="i-row" style="height:${MB}px;width:${s.width}px;justify-content:flex-end;padding-right:7px">${privacyDots()}</div>`;
    }
    const acc = (S.privacy.mic || S.privacy.camera) ? privacyDots() : '';
    switch (a.kind) {
      case 'nowPlaying': return wings(`<span class="s-art" style="width:20px;height:20px"></span>`, `<span class="s-wave${S.music.playing ? '' : ' paused'}"><i></i><i></i><i></i><i></i></span>${acc}`, wing);
      case 'timer': return wings(`<span class="orange" style="font-size:14px">${g(S.timer && S.timer.paused ? 'pause' : 'timer')}</span>`, `<span class="t13 rounded num orange" data-live="timer">${mmss(timerRemaining())}</span>${acc}`, wing);
      case 'upcomingEvent': return wings(`<span style="width:8px;height:8px;border-radius:50%;background:#0a84ff"></span>`, `<span class="t12 rounded num" data-live="meetin">${meetingLabel()}</span>${acc}`, wing);
      case 'agent': {
        const st = S.agent ? S.agent.state : 'working';
        const right = st === 'needsInput' ? '<span style="width:12px;height:12px;border-radius:50%;background:rgba(255,159,10,.22);display:grid;place-items:center"><i style="width:7px;height:7px;border-radius:50%;background:#ff9f0a"></i></span>'
          : st === 'done' ? `<span class="green" style="font-size:15px">${g('check')}</span>` : `<span class="t13 rounded num" style="opacity:.92" data-live="agent">${elapsedLabel(T() - S.agent.started)}</span>`;
        return wings(`<span style="font-size:13.5px;color:${st === 'needsInput' ? '#ff9f0a' : 'rgba(255,255,255,.92)'}">${g('sparkle')}</span>`, right + acc, wing);
      }
      case 'external': return wings(`<span style="font-size:13.5px;opacity:.92">${g('cup')}</span>`, `<span class="t13 num" style="opacity:.92" data-live="awake">${awakeLabel()}</span>${acc}`, wing);
      default: return '';
    }
  }
  const privacyDots = () => `<span class="pdots" style="margin-left:6px">${S.privacy.camera ? '<i class="cam"></i>' : ''}${S.privacy.mic ? `<i class="mic${S.micMuted ? ' muted' : ''}"></i>` : ''}</span>`;
  const meetingLabel = () => { if (!S.meeting) return ''; const d = S.meeting.start - T(); return d <= 60 ? 'Now' : `in ${Math.ceil(d / 60)}m`; };
  const awakeLabel = () => { if (!S.keepAwake) return ''; const r = Math.max(0, S.keepAwake.endsAt - T()); return r >= 3600 ? `${Math.floor(r / 3600)}:${String(Math.floor((r % 3600) / 60)).padStart(2, '0')}` : `${Math.ceil(r / 60)}m`; };

  function popHTML(ev, s) {
    const W = s.width, H = s.height;
    switch (ev.kind) {
      case 'volume': {
        const sym = ev.muted || ev.level <= 0.001 ? 'speaker0' : ev.level < 0.34 ? 'speaker1' : ev.level < 0.67 ? 'speaker' : 'speaker3';
        return band(W, H, `<span data-live="volsym" style="font-size:19px">${g(sym)}</span><div class="lvl"><b data-live="lvl" style="width:${ev.muted ? 0 : ev.level * 100}%"></b></div>`);
      }
      case 'brightness': return band(W, H, `<span data-live="brisun" style="font-size:17px;transition:transform .25s;transform:rotate(${ev.level * 45}deg) scale(${0.88 + ev.level * 0.16})">${g('sun')}</span><div class="lvl"><b data-live="lvl" style="width:${ev.level * 100}%"></b></div>`);
      case 'charging': return band(W, H, ev.isCharging
        ? `<span class="green" style="font-size:17px">${g('bolt')}</span><span class="t13" style="flex:1">Charging</span><span class="t13 rounded green">${ev.percent}%</span>`
        : `<span style="font-size:16px">${g('batt')}</span><span class="t13" style="flex:1">On Battery</span><span class="t13 rounded" style="opacity:.75">${ev.percent}%</span>`);
      case 'fullyCharged': return band(W, H, `<span class="green" style="font-size:16px">${g('bolt')}</span><span class="t13" style="flex:1">Fully Charged</span><span class="t13 rounded green">100%</span>`);
      case 'lowBattery': return band(W, H, `<span class="red" style="font-size:16px">${g('batt')}</span><span class="t13" style="flex:1">Low Battery</span><span class="t13 rounded red">${ev.percent}%</span>`);
      case 'notice': return band(W, H, `<span style="font-size:15px;opacity:.85">${g(ev.symbol || 'tray')}</span><span class="t13">${esc(ev.title)}</span>`);
      case 'inputSource': return band(W, H, `<span class="keycap">${esc(ev.shortName)}</span>`);
      case 'capsLock': return band(W, H, `<span style="font-size:15px;opacity:.9">${g(ev.on ? 'capsf' : 'caps')}</span><span class="t13" style="flex:1">Caps Lock ${ev.on ? 'On' : 'Off'}</span><span style="width:6px;height:6px;border-radius:50%;background:${ev.on ? '#30d158' : 'rgba(255,255,255,.18)'}"></span>`);
      case 'spaceSwitch': return band(W, H, `<span style="font-size:14px;opacity:.85">${g('spaces')}</span><span class="t13" style="flex:1">Desktop ${ev.index}</span><span style="display:flex;gap:3.5px">${Array.from({ length: ev.count }, (_, i) => `<i style="width:5px;height:5px;border-radius:50%;background:rgba(255,255,255,${i + 1 === ev.index ? 0.95 : 0.25})"></i>`).join('')}</span>`);
      case 'timerFinished': return band(W, H, `<span class="orange" style="font-size:17px;animation:simpulse .7s ease-in-out infinite alternate">${g('timer')}</span><span class="t13">Timer Done</span><span class="dim rounded" style="font-size:12px;flex:1">${esc(ev.label || '')}</span><button class="xbtn" data-act="dismiss">${g('xmark')}</button>`);
      case 'bluetoothConnected': return wings(`<span class="swing" style="font-size:21px">${g(ev.symbol === 'airpods.pro' ? 'airpods' : 'headphones')}</span>`, `<span style="position:relative;display:grid;place-items:center">${ringSVG((ev.batteryPercent ?? 0) / 100, '#30d158', 21, 3, true)}<span class="rounded" style="position:absolute;font-size:8px;font-weight:600">${ev.batteryPercent ?? ''}</span></span>`, (W - NOTCH_W) / 2, H);
      case 'copied': return wings(CHECK, '<span class="t13" style="font-size:12.5px">Copied</span>', (W - NOTCH_W) / 2, H);
      case 'screenshotTaken': return `<div class="pop" style="width:${W}px;height:${H}px"><div style="height:${MB}px;flex:none"></div><div class="pop-band" style="flex:1;padding:0 16px 10px;gap:12px"><div class="shot-thumb"></div><div style="flex:1;min-width:0"><div class="t13">Screenshot</div><div class="dim" style="font-size:11px;font-weight:500">Drag anywhere · Click to mark up</div></div><button class="pill" data-act="keep" data-shot="${esc(ev.url)}" style="height:22px">${g('pin')}${isKept(ev.url) ? 'Kept' : 'Keep'}</button></div></div>`;
      case 'meetingStarting': return band(W, H, `<span style="width:8px;height:8px;border-radius:50%;background:#0a84ff;flex:none"></span><span class="t12" style="font-size:12.5px;flex:1">${esc(ev.event.title)} <span class="dim rounded" style="font-weight:500;font-size:11.5px" data-live="meetpop">${meetingCountdown()}</span></span><button class="pill join" data-act="join">Join</button><button class="xbtn" data-act="dismiss">${g('xmark')}</button>`, 18);
      case 'agentFinished': case 'activityFinished': return band(W, H, `<span class="badge28" style="width:24px;height:24px;background:rgba(255,255,255,.1);font-size:12px">${g('sparkle')}</span><div style="flex:1"><div class="t13">notch-island</div><div class="dim" style="font-size:11px">Claude · Done · ${elapsedLabel((S.agent?.finished || T()) - (S.agent?.started || T()))}</div></div><span class="green" style="font-size:16px">${g('check')}</span>`);
      case 'captureStarted': {
        const both = S.privacy.mic && S.privacy.camera;
        return band(W, H, `<span class="badge28" style="background:rgba(48,209,88,.18)"><span class="green">${g(S.privacy.camera ? 'video' : 'mic')}</span></span><div style="flex:1;min-width:0"><div class="t13">Video call</div><div style="font-size:11.5px;font-weight:500">${S.privacy.mic ? '<span class="orange">Microphone</span>' : ''}${both ? ' · ' : ''}${S.privacy.camera ? `<span class="green">${both ? 'Camera (likely)' : 'Camera (likely Video call)'}</span>` : ''}</div></div>${S.privacy.mic ? `<button class="pill orange${S.micMuted ? ' solid' : ''}" data-act="mute">${S.micMuted ? 'Muted' : 'Mute'}</button>` : ''}`, 18);
      }
      case 'systemAlert': return alertHTML(ev.alert, W, H);
      default: return band(W, H, `<span class="t13">${esc(ev.kind)}</span>`);
    }
  }
  const meetingCountdown = () => { if (!S.meeting) return ''; const d = S.meeting.start - T(); return d <= 45 ? 'now' : `in ${Math.ceil(d / 60)} min`; };
  function alertHTML(a, W, H) {
    let badge, title, sub, actions;
    if (a.kind === 'thermal') { badge = `<span class="badge28" style="background:rgba(255,159,10,.2)"><span class="orange">${g('thermo')}</span></span>`; title = 'Your Mac is running hot'; sub = 'RenderBot is using the most power'; actions = '<button class="pill" data-act="details">Details</button>'; }
    else if (a.kind === 'memory') { badge = `<span class="badge28" style="background:rgba(255,214,10,.2)"><span class="yellow">${g('chip')}</span></span>`; title = 'Memory is running low'; sub = 'RenderBot is using the most'; actions = '<button class="pill" data-act="details">Details</button><button class="pill quit" data-act="quit">Quit</button><span style="width:1px;height:18px;background:rgba(255,255,255,.14);flex:none"></span>'; }
    else { badge = `<span class="badge28" style="background:linear-gradient(135deg,#7d5cff,#3a7bff);position:relative">${g('grid')}<span style="position:absolute;right:-3px;bottom:-3px;width:15px;height:15px;border-radius:50%;background:#000;display:grid;place-items:center;font-size:9.5px" class="orange">${g('flame')}</span></span>`; title = 'RenderBot is using high CPU'; sub = '142% CPU for over 2 min'; actions = '<button class="pill" data-act="show">Show</button><button class="pill quit" data-act="quit">Quit</button><span style="width:1px;height:18px;background:rgba(255,255,255,.14);flex:none"></span>'; }
    return band(W, H, `${badge}<div style="flex:1;min-width:0"><div class="t13">${title}</div><div class="dim" style="font-size:11.5px;font-weight:500">${sub}</div></div>${actions}<button class="xbtn" data-act="dismiss">${g('xmark')}</button>`, 18);
  }

  function bannerHTML(ev) {
    const short = {
      volume: () => `${g(ev.muted ? 'speaker0' : 'speaker')}<div class="lvl"><b data-live="lvl" style="width:${(ev.muted ? 0 : ev.level || 0) * 100}%"></b></div>`,
      brightness: () => `${g('sun')}<div class="lvl"><b data-live="lvl" style="width:${(ev.level || 0) * 100}%"></b></div>`,
      charging: () => `<span class="green">${g('bolt')}</span><span style="flex:1">${ev.isCharging ? 'Charging' : 'On Battery'}</span><span class="rounded">${ev.percent}%</span>`,
      lowBattery: () => `<span class="red">${g('batt')}</span><span style="flex:1">Low Battery</span><span class="rounded red">${ev.percent}%</span>`,
      notice: () => `${g(ev.symbol || 'tray')}<span>${esc(ev.title)}</span>`,
      inputSource: () => `<span class="keycap" style="height:18px">${esc(ev.shortName)}</span><span>${esc(ev.name)}</span>`,
      spaceSwitch: () => `${g('spaces')}<span style="flex:1">Desktop ${ev.index}</span><span class="dim num">${ev.index} / ${ev.count}</span>`,
      timerFinished: () => `<span class="orange">${g('timer')}</span><span style="flex:1">Timer Done</span><button class="xbtn" data-act="dismiss" style="width:20px;height:20px">${g('xmark')}</button>`,
      screenshotTaken: () => `<span class="shot-thumb" style="width:24px;height:15px;border-radius:3px"></span><span style="flex:1">Screenshot</span><button class="pill" data-act="keep" data-shot="${esc(ev.url)}" style="height:20px">${isKept(ev.url) ? 'Kept' : 'Keep'}</button>`,
      captureStarted: () => `<span class="green">${g('video')}</span><span style="flex:1">Video call · ${ev.start?.mic ? 'Microphone' : ''}${ev.start?.mic && ev.start?.camera ? ' · ' : ''}${ev.start?.camera ? 'Camera (likely)' : ''}</span>${ev.start?.mic ? `<button class="pill orange" data-act="mute" style="height:20px">${S.micMuted ? 'Muted' : 'Mute'}</button>` : ''}`,
      agentFinished: () => `<span class="green">${g('check')}</span><span style="flex:1">notch-island · Done</span>`,
      copied: () => `${CHECK}<span>Copied</span>`,
      capsLock: () => `${g(ev.on ? 'capsf' : 'caps')}<span>Caps Lock ${ev.on ? 'On' : 'Off'}</span>`,
      systemAlert: () => `<span class="orange">${g(ev.alert.kind === 'thermal' ? 'thermo' : ev.alert.kind === 'memory' ? 'chip' : 'flame')}</span><span style="flex:1">${ev.alert.kind === 'thermal' ? 'Mac running hot · RenderBot' : ev.alert.kind === 'memory' ? 'Low memory · RenderBot' : 'RenderBot · 142% CPU'}</span><button class="pill" data-act="${ev.alert.kind === 'stuckApp' ? 'show' : 'details'}" style="height:20px">${ev.alert.kind === 'stuckApp' ? 'Show' : 'Details'}</button>${ev.alert.kind === 'thermal' ? '' : '<button class="pill quit" data-act="quit" style="height:20px">Quit</button>'}<button class="xbtn" data-act="dismiss" style="width:20px;height:20px">${g('xmark')}</button>`,
      meetingStarting: () => `<span style="width:8px;height:8px;border-radius:50%;background:#0a84ff"></span><span style="flex:1">${esc(ev.event.title)}</span><button class="pill join" data-act="join">Join</button>`,
    }[ev.kind];
    return short ? short() : `<span>${esc(E.transientKindOf(ev))}</span>`;
  }

  // AirPods while open: the device takes over the date/time header, like the app.
  const wingsBT = (ev) => wings(`<span class="swing" style="font-size:21px">${g(ev.symbol === 'airpods.pro' ? 'airpods' : 'headphones')}</span>`, `<span style="position:relative;display:grid;place-items:center">${ringSVG((ev.batteryPercent ?? 0) / 100, '#30d158', 21, 3, true)}<span class="rounded" style="position:absolute;font-size:8px;font-weight:600">${ev.batteryPercent ?? ''}</span></span>`, 60, MB);
  const isKept = (id) => !!S.screenshots.find((x) => x.id === id && x.kept);

  // Expanded island
  function expandedHTML(tab, pinned) {
    const ev = machine.currentTransient;
    const showBanner = ev && E.transientKindOf(ev) !== 'bluetooth';
    const bt = ev && ev.kind === 'bluetoothConnected' ? ev : null;
    const tabs = E.VISIBLE_TABS.map((t) => `<button class="tab${t === tab ? ' on' : ''}" data-tab="${t}">${{ now: 'Now', clipboard: 'Clipboard', shelf: 'Shelf', menuBar: 'Menu Bar' }[t]}</button>`).join('');
    const lead = `${tab === 'now' || tab === 'mirror' ? `<button class="ubtn${tab === 'mirror' ? ' on' : ''}" data-act="mirror" title="Mirror (⌥⌘M)">${g('camera')}</button>` : ''}<button class="ubtn${tab === 'notes' ? ' on' : ''}${S.meeting && S.privacy.camera ? ' orange' : ''}" data-act="notesTab" title="Camera Notes">${g('notepage')}</button>`;
    const trail = `<button class="ubtn${tab === 'audio' ? ' on' : ''}" data-act="audioTab" title="App Volume">${g('speaker')}</button>${tab === 'now' && !S.timer ? `<button class="ubtn${S.timerPresets ? ' orange' : ''}" data-act="presets" title="Start a timer">${g('timer')}</button>` : ''}`;
    return `<div class="ex">
      ${bt ? `<div class="ex-head bt">${wingsBT(bt)}</div>` : `<div class="ex-head"><span>${dateText()}</span><span style="flex:none;width:${NOTCH_W}px;height:32px;cursor:pointer" data-act="collapse"></span><span data-live="exclock">${clockText()}</span></div>`}
      <div class="ex-tabs"><div class="util" ${showBanner ? 'style="opacity:0" inert' : ''}>${lead}</div><div class="tabs" ${showBanner ? 'style="opacity:0" inert' : ''}>${tabs}</div><div class="util" ${showBanner ? 'style="opacity:0" inert' : ''}>${trail}</div>${showBanner ? `<div class="ex-banner" data-banner>${bannerHTML(ev)}</div>` : ''}</div>
      <div class="ex-body" data-measure>${['mirror', 'notes', 'audio'].includes(tab) ? utilHTML(tab) : tabHTML(tab)}</div>
      <div class="ex-grab" data-act="collapse"><i></i></div>
    </div>`;
  }

  function tabHTML(tab) {
    if (tab === 'now') {
      const parts = [];
      if (S.privacy.mic || S.privacy.camera) parts.push(`<div class="priv-row"><div class="priv-lines">${S.privacy.mic ? `<span><span class="orange" style="font-size:11px">${g(S.micMuted ? 'micslash' : 'mic')}</span>Video call · Microphone</span>` : ''}${S.privacy.camera ? `<span><span class="green" style="font-size:10.5px">${g('video')}</span>Camera on (likely Video call)</span>` : ''}</div>${S.privacy.mic ? `<button class="pill orange${S.micMuted ? ' solid' : ''}" data-act="mute" style="height:22px">${g(S.micMuted ? 'mic' : 'micslash')}${S.micMuted ? 'Unmute' : 'Mute'}</button>` : ''}</div>`);
      if (S.meeting && Math.abs(T() - S.meeting.start) < 300) parts.push(meetingRow());
      const m = S.music, el = musicElapsed();
      const otherLines = (S.privacy.mic || S.privacy.camera ? 1 : 0) + (S.timer ? 1 : 0) + (S.meeting ? 1 : 0) + (S.agent ? 1 : 0) + (S.keepAwake ? 1 : 0);
      const scrub = (cls) => `<div class="np-scrub ${cls}"><span data-live="npel" style="min-width:28px">${mmss(el)}</span><div class="np-track" data-act="scrub"><b data-live="npbar" style="width:${el / m.duration * 100}%"></b></div><span data-live="nprem">-${mmss(m.duration - el)}</span></div>`;
      if (!m.active) parts.push(`<div class="np-empty"><span class="ph">${g('note')}</span><div><div style="font-size:14px;font-weight:600">Nothing Playing</div><div class="dim" style="font-size:12px">Play something in any app to control it here.</div></div></div>`);
      else if (otherLines >= 2) parts.push(`<div class="np condensed"><div class="np-head"><span class="s-art"></span><div style="flex:1;min-width:0"><div class="np-title">${m.title}</div><div class="np-artist">${m.artist}</div></div><div class="np-mini"><button data-act="prev">${g('back')}</button><button class="pp" data-act="play">${g(m.playing ? 'pause' : 'play')}</button><button data-act="next">${g('fwd')}</button><button data-act="route">${g('airplay')}</button></div></div>${scrub('small')}</div>`);
      else parts.push(`<div class="np"><div class="np-head"><span class="s-art"></span><div style="flex:1;min-width:0"><div class="np-title">${m.title}</div><div class="np-artist">${m.artist}</div></div><span class="s-wave${m.playing ? '' : ' paused'}" style="height:16px;margin-top:-8px"><i></i><i></i><i></i><i></i></span></div>
        ${scrub('')}
        <div class="np-ctrl"><button data-act="prev">${g('back')}</button><button class="pp" data-act="play">${g(m.playing ? 'pause' : 'play')}</button><button data-act="next">${g('fwd')}</button><button class="route" data-act="route" title="Audio output">${g('airplay')}</button></div></div>`);
      if (S.timer) parts.push(`<div class="card16 row42"><span style="position:relative;display:grid;place-items:center;flex:none">${ringSVG(timerRemaining() / S.timer.total, '#ff9f0a', 26, 2)}<span class="orange" style="position:absolute;font-size:${S.timer.paused ? 9.5 : 10.5}px">${g(S.timer.paused ? 'pause' : 'timer')}</span></span><span style="font-size:14px;font-weight:600;opacity:.9">Timer</span><span class="timer-big rounded" data-live="timerbig">${mmss(timerRemaining())}</span><button class="circ26" style="background:${S.timer.paused ? '#ff9f0a' : 'rgba(255,159,10,.22)'};color:${S.timer.paused ? '#000' : '#ff9f0a'}" data-act="timer-pause">${g(S.timer.paused ? 'play' : 'pause')}</button><button class="circ26" style="background:rgba(255,255,255,.16)" data-act="timer-cancel">${g('xmark')}</button></div>`);
      else if (S.timerPresets) parts.push(`<div class="card16 row42" style="height:40px"><span class="orange" style="font-size:13.5px">${g('timer')}</span><span style="font-size:13px;font-weight:500;opacity:.78">Timer</span><div class="presets"><button data-act="timer" data-min="1">1 min</button><button data-act="timer" data-min="5">5 min</button><button data-act="timer" data-min="10">10 min</button><button data-act="timer" data-min="25">25 min</button></div></div>`);
      if (S.meeting && Math.abs(T() - S.meeting.start) >= 300) parts.push(meetingRow());
      if (S.agent) parts.push(`<div class="card16 agents"><div class="agent-row"><span class="b22">${g('sparkle')}</span><div style="flex:1;min-width:0"><div style="font-size:13px;font-weight:600">notch-island</div><div style="font-size:12px;color:${S.agent.state === 'needsInput' ? 'rgba(255,159,10,.9)' : 'rgba(255,255,255,.5)'}">${S.agent.state === 'needsInput' ? 'Waiting for you' : 'Claude'}</div></div>${S.agent.state === 'needsInput' ? '<button class="pill orange" data-act="respond">Respond</button>' : S.agent.state === 'done' ? `<span class="dim" style="font-size:12px">${elapsedLabel(S.agent.finished - S.agent.started)}</span><span class="green" style="font-size:14px">${g('check')}</span>` : `<span class="dim num" style="font-size:12px" data-live="agent">${elapsedLabel(T() - S.agent.started)}</span>`}</div></div>`);
      parts.push(`<div class="qc">
        <button data-act="focus" class="${S.focus ? 'on' : ''}"><span class="c">${g('moon')}</span>Focus</button>
        <button data-act="awake" class="${S.keepAwake ? 'on awake' : ''}"><span class="c">${g('cup')}</span><span data-live="awakecap">${S.keepAwake ? awakeLabel() + ' left' : 'Keep Awake'}</span></button>
        <button data-act="mute" class="mic ${S.micMuted ? 'on' : ''}"><span class="c" style="position:relative">${S.privacy.mic && !S.micMuted ? '<i style="position:absolute;right:1px;top:1px;width:7px;height:7px;border-radius:50%;background:#ff9f0a;box-shadow:0 0 3px #ff9f0a"></i>' : ''}${g(S.micMuted ? 'micslash' : 'mic')}</span>${S.micMuted ? 'Mic Muted' : 'Mute Mic'}</button>
        <button data-act="dark" class="${S.dark ? 'on' : ''}"><span class="c">${g('half')}</span>Dark Mode</button></div>`);
      parts.push(`<div class="card16 s-stats" data-live-stats>${statsHTML()}</div>`);
      return parts.join('');
    }
    if (tab === 'clipboard') {
      const q = S.clipQuery.trim().toLowerCase();
      const list = S.clipboard.map((c, i) => ({ c, i })).filter(({ c }) => !q || c.text.toLowerCase().includes(q));
      const row = ({ c, i }, n) => `<div class="s-clip${i === 0 && S.newClip ? ' new' : ''}" data-act="paste" data-i="${i}"><span class="ic">${g(c.kind === 'link' ? 'link' : 'notes')}</span><span class="tx">${esc(c.text)}</span>${n < 9 ? `<span class="kb">⌘${n + 1}</span>` : ''}<button class="pinb${c.pinned ? ' on' : ''}" data-act="pin-clip" data-i="${i}" title="${c.pinned ? 'Unpin' : 'Pin'}">${g('pin')}</button><span class="tm">${ago(c.t)}</span><span class="src" style="background:${c.app === 'Terminal' ? '#1c1c1e' : c.app === 'Browser' ? 'linear-gradient(135deg,#4aa8ff,#2b6bd8)' : 'linear-gradient(#ffe066 0 30%,#fffdf3 30%)'}"></span></div>`;
      const pinned = list.filter((x) => x.c.pinned), recent = list.filter((x) => !x.c.pinned);
      const body = (pinned.length ? `<div class="grp-h">${g('pin')} Pinned</div>${pinned.map(row).join('')}${recent.length ? '<div class="grp-h">Recent</div>' : ''}` : '') + recent.map((x, n) => row(x, n + pinned.length)).join('');
      return `<div class="sec-h">Clipboard <span class="n">${S.clipboard.length}</span><span class="sp"></span>${S.clipSearch ? `<input class="clip-q" data-clipq placeholder="Search Clipboard" value="${esc(S.clipQuery)}">` : ''}<button class="hb" data-act="clear-clip">Clear</button><button class="hb srch" data-act="clip-search">${g('search')}Search</button></div><div class="clips">${body || `<div class="empty" style="height:92px">${q ? `No matches for “${esc(S.clipQuery)}”` : 'Clipboard history is empty'}</div>`}</div>`;
    }
    if (tab === 'shelf') {
      const shots = S.screenshots.map((s) => `<div class="shot-thumb" style="width:84px;height:52px">${s.kept ? '<span style="position:absolute;left:4px;top:4px;z-index:1;font-size:8.5px;padding:1px 5px;border-radius:6px;background:rgba(0,0,0,.76)">Kept</span>' : ''}</div>`).join('');
      const tiles = S.shelf.map((f, i) => `<div class="tile${i === S.shelf.length - 1 && S.newTile ? ' new' : ''}"><div class="th${f.endsWith('.png') ? ' img' : ''}">${f.endsWith('.png') ? '' : f.split('.').pop().toUpperCase()}</div><span>${esc(f.length > 11 ? f.slice(0, 10) + '…' : f)}</span></div>`).join('');
      return `<div class="sec-h">Screenshots <span class="n">${S.screenshots.length}</span><span class="sp"></span><span class="n">Tidy: 7 days</span></div><div class="shots">${shots}</div>
        <div class="sec-h">Shelf <span class="n">${S.shelf.length}</span><span class="sp"></span>${S.shelf.length ? '<button class="hb" data-act="clear-shelf">Clear</button>' : ''}</div>
        ${S.shelf.length ? `<div class="tiles">${tiles}</div>` : `<div class="empty" style="height:84px"><span style="font-size:18px">${g('tray')}</span>Drop files, images or text on the notch</div>`}`;
    }
    const items = [['cloud', 'Sync'], ['lock', 'VPN'], ['bt', 'Bluetooth'], ['moon', 'Focus'], ['kbd', 'Input'], ['globe', 'Weather']];
    return `<div class="sec-h">2 hidden · 4 tucked<span class="sp"></span><span class="n">Tuck</span></div><div class="grid6">${items.map(([i, l]) => `<div class="mbi" data-act="tray"><span class="sq">${g(i)}</span>${l}</div>`).join('')}</div>`;
  }
  function utilHTML(which) {
    if (which === 'mirror') return `<div style="height:196px;border-radius:20px;box-shadow:inset 0 0 0 1px rgba(255,255,255,.12);background:radial-gradient(60% 70% at 50% 60%,#3a3f52,#14161e);display:grid;place-items:center;position:relative"><span style="position:absolute;left:12px;top:10px;font-size:11px;font-weight:600;padding:3px 8px;border-radius:9px;background:rgba(0,0,0,.46)">Mirror</span><span style="text-align:center;font-size:12px;color:rgba(255,255,255,.6)">${g('camera', 'style="font-size:22px"')}<br>In the app: your live camera,<br>never recorded.</span></div>`;
    if (which === 'notes') return `<div class="sec-h" style="font-size:14px;color:#fff">${g('notes')} Launch talking points<span class="sp"></span><span class="n">1 min read</span></div><div style="height:150px;overflow:hidden;font-size:17px;line-height:1.5;mask-image:linear-gradient(transparent,#000 12%,#000 88%,transparent);-webkit-mask-image:linear-gradient(transparent,#000 12%,#000 88%,transparent)"><div style="animation:simscroll 18s linear infinite"><p style="margin:0;padding:16px 0">Thanks for joining, everyone. Three updates today. First, the beta ships Friday. Second, the numbers from last week. Third, what we need from you before launch.</p><p style="margin:0;padding:16px 0">Thanks for joining, everyone. Three updates today. First, the beta ships Friday. Second, the numbers from last week. Third, what we need from you before launch.</p></div></div>`;
    return `<div class="sec-h" style="font-size:14px;color:#fff">App Volume<span class="sp"></span><button class="hb" data-act="reset-vol">Reset All</button></div>${S.appVol.map(([n, v, muted], i) => `<div style="display:flex;align-items:center;gap:10px;height:42px"><span class="badge28" style="width:24px;height:24px;background:rgba(255,255,255,.1);font-size:12px">${g(n === 'Music' ? 'note' : n === 'Browser' ? 'globe' : 'video')}</span><span style="width:96px;font-size:12px;font-weight:500">${n}</span><i style="width:5px;height:5px;border-radius:50%;background:${(n === 'Music' && S.music.playing) || (n === 'Video call' && S.privacy.mic) ? '#30d158' : '#636366'}"></i><input type="range" min="0" max="100" value="${Math.round(v * 100)}" data-vol="${i}" style="flex:1;accent-color:#fff" ${muted ? 'disabled' : ''}><span class="num dim" data-volpct="${i}" style="font-size:11px;width:30px">${muted ? 'Muted' : Math.round(v * 100) + '%'}</span><button class="xbtn" data-act="mute-app" data-i="${i}" title="${muted ? 'Unmute' : 'Mute'}">${g(muted ? 'speaker0' : 'speaker')}</button></div>`).join('')}`;
  }
  const meetingRow = () => `<div class="card16 row44"><span style="width:3px;height:24px;border-radius:2px;background:#0a84ff"></span><div style="flex:1"><div style="font-size:14px;font-weight:600">${esc(S.meeting.title)}</div><div class="dim rounded num" style="font-size:12px">${new Date(Date.now() + (S.meeting.start - T()) * 1000).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' })} – ${new Date(Date.now() + (S.meeting.end - T()) * 1000).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' })}</div></div><button class="pill" data-act="join" style="color:#30d158;background:rgba(48,209,88,.24)">Join</button></div>`;
  const ago = (t) => { const s = (Date.now() - t) / 1000; return s < 60 ? 'now' : s < 3600 ? `${Math.floor(s / 60)}m` : `${Math.floor(s / 3600)}h`; };
  let cpu = 0.24, mem = 0.61;
  function statsHTML() {
    const ring = (p, c) => { const r = 11, cc = 2 * Math.PI * r; return `<svg class="r" viewBox="0 0 24 24"><circle class="tr" cx="12" cy="12" r="${r}"/><circle class="va" cx="12" cy="12" r="${r}" style="stroke:${c};stroke-dasharray:${cc.toFixed(1)};stroke-dashoffset:${(cc * (1 - p)).toFixed(1)}"/></svg>`; };
    return `<div class="s-stat">${ring(cpu, '#fff')}<div><b>${Math.round(cpu * 100)}%</b><small>CPU</small></div></div>
      <div class="s-stat">${ring(mem, '#fff')}<div><b>${Math.round(mem * 100)}%</b><small>Memory</small></div></div>
      <div class="s-stat"><span style="width:24px;height:24px;border-radius:50%;background:rgba(255,255,255,.1);display:grid;place-items:center;font-size:10px;opacity:.8">${g('arrows')}</span><div><b>↓ 2.4 MB/s</b><small>↑ 180 KB/s</small></div></div>
      <div class="s-stat"><span style="position:relative;display:grid;place-items:center">${ring(S.battery / 100, S.charging ? '#30d158' : S.battery <= 20 ? '#ff453a' : '#fff')}${S.charging ? `<span style="position:absolute;font-size:9px">${g('bolt')}</span>` : ''}</span><div><b>${S.battery}%</b><small>${S.charging ? 'Charging' : '3h 20m'}</small></div></div>`;
  }

  function dropHTML(s) {
    return `<div class="drop" style="width:${s.width}px;height:${s.height}px"><div style="height:${MB}px;flex:none"></div><div class="drop-in accept"><span class="gl">${g('tray')}</span>Drop to add</div></div>`;
  }

  // Which content to show for the current presentation
  function contentKeyAndHTML() {
    const p = machine.presentation, s = machine.spec, ev = machine.currentTransient;
    if (p.type === 'expanded' && E.VISIBLE_TABS.includes(p.tab)) lastVisibleTab = p.tab;
    switch (p.type) {
      case 'idle': case 'anticipation': return ['empty', ''];
      case 'compact': {
        const k = primary ? `${primary.kind}:${S.agent?.state || ''}:${S.timer?.paused || ''}:${S.music.playing}:${S.privacy.mic}${S.privacy.camera}${S.micMuted}` : `priv:${S.privacy.mic}${S.privacy.camera}${S.micMuted}`;
        return ['c:' + k + ':' + s.width, compactHTML(primary)];
      }
      case 'transient': return ['t:' + transientKey(ev) + ':' + S.micMuted, popHTML(ev, s)];
      case 'dropTarget': return ['drop', dropHTML(s)];
      case 'expanded': return ['x:' + p.tab + ':' + S.rev + ':' + (ev ? transientKey(ev) : ''), expandedHTML(p.tab, p.mode === 'pinned')];
      default: return ['empty', ''];
    }
  }
  const bump = () => { S.rev++; };
  // Volume and brightness keep one key so repeated presses move the bar instead of re-rendering.
  const transientKey = (ev) => ev.kind === 'volume' || ev.kind === 'brightness' ? ev.kind : JSON.stringify(ev) + (ev.kind === 'screenshotTaken' ? ':' + isKept(ev.url) : '');

  function render() {
    const [key, html] = contentKeyAndHTML();
    const el = setLayer(key, html, machine.presentation.type === 'expanded' ? 'ex' : '');
    if (machine.presentation.type === 'expanded') {
      const body = el.querySelector('[data-measure]');
      if (body) { machine.setExpandedHeight(body.offsetHeight); body.classList.toggle('overflows', body.scrollHeight > body.clientHeight + 1); }
    }
  }

  // Live values updated in place (no re-render, so animations keep running)
  function liveUpdate() {
    const set = (sel, v) => { if (!layer) return; const n = layer.querySelector(`[data-live="${sel}"]`); if (n && n.textContent !== v) n.textContent = v; };
    set('timer', mmss(timerRemaining())); set('timerbig', mmss(timerRemaining()));
    set('meetin', meetingLabel()); set('meetpop', meetingCountdown());
    if (S.agent && S.agent.state === 'working') set('agent', elapsedLabel(T() - S.agent.started));
    set('awake', awakeLabel()); if (S.keepAwake) set('awakecap', awakeLabel() + ' left');
    set('exclock', clockText());
    const ev = machine.currentTransient;
    if (ev && (ev.kind === 'volume' || ev.kind === 'brightness') && layer) {
      const b = layer.querySelector('[data-live="lvl"]'); if (b) b.style.width = ((ev.muted ? 0 : ev.level) * 100) + '%';
      const vs = layer.querySelector('[data-live="volsym"]');
      if (vs) { const sym = ev.muted || ev.level <= 0.001 ? 'speaker0' : ev.level < 0.34 ? 'speaker1' : ev.level < 0.67 ? 'speaker' : 'speaker3'; if (vs.dataset.sym !== sym) { vs.dataset.sym = sym; vs.innerHTML = g(sym); } }
      const bs = layer.querySelector('[data-live="brisun"]'); if (bs) bs.style.transform = `rotate(${ev.level * 45}deg) scale(${0.88 + ev.level * 0.16})`;
    }
    const el = musicElapsed();
    set('npel', mmss(el)); set('nprem', '-' + mmss(S.music.duration - el));
    const bar = layer && layer.querySelector('[data-live="npbar"]'); if (bar) bar.style.width = (el / S.music.duration * 100) + '%';
    const mbc = $('[data-live="mbclock"]'); const ct = new Date().toLocaleDateString([], { weekday: 'short', month: 'short', day: 'numeric' }).replace(/,/g, '') + '  ' + clockText();
    const bi = $('[data-live="batticon"]'); const bk = S.battery + ':' + S.charging; if (bi.dataset.k !== bk) { bi.dataset.k = bk; bi.innerHTML = `<svg class="g" viewBox="0 0 30 16" style="width:1.75em"><rect x="1" y="2" width="24" height="12" rx="3.5" fill="none" stroke="currentColor" stroke-width="1.4" opacity=".55"/><rect x="3" y="4" width="${(20 * S.battery / 100).toFixed(1)}" height="8" rx="1.8" fill="${S.battery <= 20 && !S.charging ? '#ff453a' : 'currentColor'}" stroke="none"/><path d="M27 6.5v3" stroke="currentColor" stroke-width="2" stroke-linecap="round" opacity=".55"/>${S.charging ? '<path d="M14 3 9 9h4l-1 4 5-6h-4z" fill="#fff" stroke="#000" stroke-width=".6"/>' : ''}</svg>`; $('[data-live="batt"]').textContent = S.battery; }
    if (mbc.textContent !== ct) mbc.textContent = ct;
  }

  // ───────── Main loop ─────────
  let last = performance.now(), raf = 0, lastSync = 0, statsT = 0;
  function loop(nowMs) {
    const dt = Math.min(0.05, (nowMs - last) / 1000); last = nowMs;
    const now = T();
    if (now - lastSync > 0.25) { lastSync = now; tickModel(now); syncActivities(); }
    machine.advance(now);
    render(); frameFromSpec(); applyFrame(dt); liveUpdate();
    if (now - statsT > 1.5) { statsT = now; cpu = clamp(cpu + (Math.random() - 0.5) * 0.12, 0.08, 0.6); mem = clamp(mem + (Math.random() - 0.5) * 0.01, 0.58, 0.64); const st = layer && layer.querySelector('[data-live-stats]'); if (st) st.innerHTML = statsHTML(); }
    raf = frame(loop);
  }

  // Time-driven model changes: timer end, meeting start, music end, keep awake end
  function tickModel(now) {
    if (S.timer && !S.timer.paused && now >= S.timer.endsAt) { S.timer = null; bump(); transient({ kind: 'timerFinished', label: '1 min' }); }
    if (S.meeting && now >= S.meeting.end) { S.meeting = null; bump(); }
    if (S.meeting && !S.meeting.popped && S.meeting.start - now <= 120) { S.meeting.popped = true; transient({ kind: 'meetingStarting', event: { id: S.meeting.id, title: S.meeting.title, start: S.meeting.start, end: S.meeting.end } }); }
    if (S.keepAwake && now >= S.keepAwake.endsAt) { S.keepAwake = null; bump(); }
    if (S.music.playing && musicElapsed() >= S.music.duration) { S.music.base = 0; S.music.since = now; }
    if (S.agent && S.agent.state === 'done' && now - S.agent.finished > 8) { S.agent = null; bump(); }
  }

  // ───────── Actions ─────────
  function hint(html, ms = 2600) { hintEl.innerHTML = html; hintEl.classList.add('on'); clearTimeout(hint.t); hint.t = later(() => hintEl.classList.remove('on'), ms); }
  function togglePlay() {
    const m = S.music;
    if (m.playing) { m.base = musicElapsed(); m.since = null; m.playing = false; } else { m.since = T(); m.playing = true; m.active = true; }
    $('.mplay').innerHTML = g(m.playing ? 'pause' : 'play');
    $$('[data-act="play"].sb').forEach((b) => { b.innerHTML = `${g(m.playing ? 'pause' : 'play')}${m.playing ? 'Pause music' : 'Play music'}`; });
    bump(); syncActivities();
  }
  function level(kind, delta) {
    if (kind === 'volume') { S.muted = false; S.volume = clamp(S.volume + delta, 0, 1); transient({ kind: 'volume', level: S.volume, muted: S.muted }); }
    else { S.brightness = clamp(S.brightness + delta, 0, 1); transient({ kind: 'brightness', level: S.brightness }); screen.style.filter = `brightness(${0.55 + S.brightness * 0.45})`; }
  }
  function startAgent(needsInput = false) {
    const out = $('.term-out');
    if (needsInput && S.agent && S.agent.state === 'working') { S.agent.state = 'needsInput'; bump(); syncActivities(); out.insertAdjacentHTML('beforeend', '<div class="c">Claude wants to run: npm test — approve?</div>'); return; }
    S.agent = { id: 'a' + Date.now(), name: 'Claude', project: 'notch-island', state: needsInput ? 'needsInput' : 'working', started: T(), finished: null };
    out.innerHTML = '<div>Reading the failing test…</div>';
    bump(); syncActivities();
    if (needsInput) return;
    const id = S.agent.id;
    later(() => { if (S.agent?.id === id && S.agent.state === 'working') out.insertAdjacentHTML('beforeend', '<div>Patched src/layout.ts · running tests…</div>'); }, 2500);
    later(() => { if (S.agent?.id !== id || S.agent.state !== 'working') return; S.agent.state = 'done'; S.agent.finished = T(); out.insertAdjacentHTML('beforeend', '<div style="color:#30d158">✓ 42 tests passed</div>'); bump(); syncActivities(); transient({ kind: 'agentFinished', session: { id, name: 'Claude', project: 'notch-island', state: 'done' } }); }, 6500);
  }
  function addClip(text, kind = 'text') {
    const pins = S.clipboard.filter((c) => c.pinned), rest = S.clipboard.filter((c) => !c.pinned);
    S.clipboard = [{ text: text.slice(0, 120), kind, app: 'Notes', t: Date.now() }, ...pins, ...rest].sort((a, b) => (b.pinned ? 1 : 0) - (a.pinned ? 1 : 0)); S.newClip = true; bump();
    S.copySeq++; transient({ kind: 'copied', sequence: S.copySeq });
  }
  function screenshot() {
    const f = $('.flash'); f.classList.remove('go'); void f.offsetWidth; f.classList.add('go');
    const id = 'sample://screenshot-' + Date.now();
    S.screenshots.unshift({ id, t: Date.now(), kept: false }); bump();
    transient({ kind: 'screenshotTaken', url: id });
  }
  function switchDesktop(dir) {
    const next = clamp(S.desktop + dir, 1, S.desktops);
    if (next === S.desktop) return;
    S.desktop = next;
    $('.sim-space').style.transform = `translateX(${-(S.desktop - 1) * 0}px)`;
    const sp = $('.sim-space');
    sp.style.transition = 'none'; sp.style.transform = `translateX(${dir * 40}px)`; sp.style.opacity = '0.4';
    frame(() => { sp.style.transition = ''; sp.style.transform = ''; sp.style.opacity = ''; });
    transient({ kind: 'spaceSwitch', index: S.desktop, count: S.desktops, label: null });
  }

  const actions = {
    exit: () => close(),
    play: togglePlay, prev: () => { S.music.base = 0; S.music.since = S.music.playing ? T() : null; bump(); }, next: () => { S.music.base = 0; S.music.since = S.music.playing ? T() : null; bump(); },
    'vol-': () => level('volume', -1 / 16), 'vol+': () => level('volume', 1 / 16), 'bri-': () => level('brightness', -1 / 16), 'bri+': () => level('brightness', 1 / 16),
    caps: () => { S.caps = !S.caps; transient({ kind: 'capsLock', on: S.caps }); },
    input: () => { S.input = (S.input + 1) % INPUTS.length; transient({ kind: 'inputSource', name: INPUTS[S.input].name, shortName: INPUTS[S.input].short }); },
    space: () => switchDesktop(S.desktop === S.desktops ? -(S.desktops - 1) : 1),
    charge: () => {
      S.charging = !S.charging;
      $$('[data-act="charge"]').forEach((b) => { b.innerHTML = `${g(S.charging ? 'plug' : 'bolt')}${S.charging ? 'Unplug charger' : 'Plug in charger'}`; });
      transient({ kind: 'charging', isCharging: S.charging, percent: S.battery }); bump();
    },
    lowbatt: () => { S.charging = false; S.battery = 10; $('[data-live="batt"]').textContent = '10'; transient({ kind: 'lowBattery', percent: 10 }); bump(); },
    airpods: () => transient({ kind: 'bluetoothConnected', name: 'AirPods Pro', symbol: 'airpods.pro', batteryPercent: 85 }),
    shot: screenshot,
    timer: (el) => { const min = +(el?.dataset.min || 1); S.timer = { total: min * 60, endsAt: T() + min * 60, paused: false, remaining: min * 60, pausedAt: null }; S.timerPresets = false; bump(); syncActivities(); if (!el?.dataset.min) hint('Timer started. It takes the island over music while it runs.'); },
    'timer-pause': () => { const t = S.timer; if (!t) return; if (t.paused) { t.endsAt = T() + t.remaining; t.paused = false; t.pausedAt = null; } else { t.remaining = timerRemaining(); t.paused = true; t.pausedAt = T(); } bump(); syncActivities(); },
    'timer-cancel': () => { S.timer = null; bump(); syncActivities(); },
    presets: () => { S.timerPresets = !S.timerPresets; bump(); },
    meeting: () => { const s = T() + 12 * 60; S.meeting = { id: 'm' + Date.now(), title: 'Design review', start: s, end: s + 1800, popped: false }; bump(); syncActivities(); hint('Meetings show in the island from an hour before. Music still wins until 10 minutes out.'); },
    'meeting-now': () => { const s = T() + 90; S.meeting = { id: 'm' + Date.now(), title: 'Design review', start: s, end: s + 1800, popped: false }; bump(); syncActivities(); },
    join: () => { dismissTransient(); S.privacy = { mic: true, camera: true }; $$('[data-act="call"]').forEach((b) => { b.innerHTML = `${g('video')}End call`; }); bump(); syncActivities(); transient({ kind: 'captureStarted', start: { mic: true, camera: true } }); hint('In the app, Join opens the call link. Here it starts a sample call.'); },
    call: () => { S.privacy = { mic: !S.privacy.mic, camera: !S.privacy.camera }; bump(); syncActivities(); if (S.privacy.mic) transient({ kind: 'captureStarted', start: { mic: true, camera: true } }); $$('[data-act="call"]').forEach((b) => { b.innerHTML = `${g('video')}${S.privacy.mic ? 'End call' : 'Join a call'}`; }); },
    mute: () => { S.micMuted = !S.micMuted; bump(); syncActivities(); },
    agent: () => startAgent(false), 'agent-input': () => startAgent(true), respond: () => { if (S.agent) { S.agent.state = 'working'; S.agent.started = T() - 20; } bump(); syncActivities(); const id = S.agent?.id; later(() => { if (S.agent?.id !== id) return; S.agent.state = 'done'; S.agent.finished = T(); bump(); syncActivities(); transient({ kind: 'agentFinished', session: { id, state: 'done' } }); }, 3000); },
    awake: () => { S.keepAwake = S.keepAwake ? null : { endsAt: T() + 3600 }; bump(); syncActivities(); },
    focus: () => { S.focus = !S.focus; bump(); syncActivities(); if (S.focus) hint('Focus on: Now Playing steps out of the closed island.'); },
    dark: () => { S.dark = !S.dark; root.classList.toggle('dark-mode', S.dark); bump(); },
    hot: () => transient({ kind: 'systemAlert', alert: { kind: 'thermal', level: 'serious', top: { name: 'RenderBot', pid: 4242 } } }),
    memory: () => transient({ kind: 'systemAlert', alert: { kind: 'memory', pressure: 'warning', top: { name: 'RenderBot', pid: 4242 } } }),
    stuck: () => transient({ kind: 'systemAlert', alert: { kind: 'stuckApp', app: { pid: 4242, name: 'RenderBot' }, percent: 142 } }),
    details: () => { dismissTransient(); hint('In the app, Details opens Activity Monitor.'); },
    show: () => { dismissTransient(); hint('In the app, Show brings RenderBot to the front.'); },
    quit: () => { send({ type: 'discardQueuedStuckAlerts', pid: 4242 }); dismissTransient(); hint('RenderBot quit normally. NotchIsland never force-quits.'); },
    keep: (el) => { const id = el?.dataset.shot || machine.currentTransient?.url; const shot = S.screenshots.find((x) => x.id === id); if (shot) shot.kept = true; bump(); hint('Kept screenshots skip the weekly tidy-up.'); },
    dismiss: () => dismissTransient(),
    collapse: () => send({ type: 'collapseTapped' }),
    mirror: () => utilTab('mirror'), notesTab: () => utilTab('notes'), audioTab: () => utilTab('audio'),
    paste: (el, e) => { if (e?.target.closest('[data-act="pin-clip"]')) return; const c = S.clipboard[+el.dataset.i]; if (!c) return; const nb = $('.notes-body'); nb.insertAdjacentHTML('beforeend', `<p>${esc(c.text)}</p>`); send({ type: 'collapseTapped' }); hint('Pasted into the front app.'); },
    'clear-clip': () => { S.clipboard = S.clipboard.filter((c) => c.pinned); bump(); },
    'pin-clip': (el, e) => { e.stopPropagation(); const c = S.clipboard[+el.dataset.i]; if (c) c.pinned = !c.pinned; bump(); },
    'clip-search': () => { S.clipSearch = !S.clipSearch; if (!S.clipSearch) S.clipQuery = ''; bump(); later(() => layer?.querySelector('[data-clipq]')?.focus(), 60); },
    route: () => hint('In the app, this lists your audio outputs: speakers, AirPods, displays and AirPlay devices.'),
    'reset-vol': () => { S.appVol.forEach((r) => { r[1] = 1; r[2] = false; }); bump(); },
    'mute-app': (el) => { const r = S.appVol[+el.dataset.i]; if (r) r[2] = !r[2]; bump(); }, 'clear-shelf': () => { S.shelf = []; bump(); },
    tray: () => { send({ type: 'collapseTapped' }); hint('In the app, this opens that icon’s real menu.'); },
    scrub: (el, e) => { const r = el.getBoundingClientRect(); S.music.base = clamp((e.clientX - r.left) / r.width, 0, 1) * S.music.duration; S.music.since = S.music.playing ? T() : null; },
  };
  function dismissTransient() { send({ type: 'escape' }); }
  // The utility buttons are engine tabs too; pressing the active one goes back to the last regular tab.
  let lastVisibleTab = 'now';
  function utilTab(name) {
    const cur = machine.presentation.tab;
    send({ type: 'selectTab', tab: cur === name ? lastVisibleTab : name });
  }

  // ───────── Input wiring ─────────
  let inIsland = false;
  screen.addEventListener('pointermove', (e) => {
    if (dragging) return;
    const p = toPoint(e);
    send({ type: 'pointerMoved', x: p.x, y: p.y, buttonsDown: e.buttons > 0 });
  });
  screen.addEventListener('pointerleave', () => send({ type: 'pointerMoved', x: -2000, y: -2000, buttonsDown: false }));
  islandEl.addEventListener('pointerenter', () => { inIsland = true; if (machine.presentation.type === 'transient') send({ type: 'transientHover', hovered: true }); });
  islandEl.addEventListener('pointerleave', () => { inIsland = false; if (machine.currentTransient) send({ type: 'transientHover', hovered: false }); });
  islandEl.addEventListener('pointerover', (e) => { if (machine.presentation.type === 'expanded' && e.target.closest('[data-banner]')) send({ type: 'transientHover', hovered: true }); });
  islandEl.addEventListener('pointerout', (e) => { if (machine.presentation.type === 'expanded' && e.target.closest('[data-banner]') && !e.relatedTarget?.closest?.('[data-banner]')) send({ type: 'transientHover', hovered: false }); });

  let swallowClick = false;
  root.addEventListener('click', (e) => {
    if (swallowClick) { swallowClick = false; e.stopPropagation(); return; }
    const actEl = e.target.closest('[data-act]');
    const tabEl = e.target.closest('[data-tab]');
    const insideIsland = islandEl.contains(e.target);
    const p = toPoint(e);
    if (insideIsland) {
      const pres = machine.presentation;
      if (pres.type === 'expanded') {
        if (actEl?.dataset.act !== 'collapse') send({ type: 'backgroundTapped' });
        if (tabEl) send({ type: 'selectTab', tab: tabEl.dataset.tab });
      } else if (pres.type === 'transient' && pres.kind === 'volume') { send({ type: 'togglePinned' }); send({ type: 'selectTab', tab: 'audio' }); }
      else if (pres.type !== 'transient' || !actEl) send({ type: 'click', x: p.x, y: p.y });
    } else if (screen.contains(e.target)) {
      send({ type: 'click', x: p.x, y: p.y });
    }
    if (actEl && actions[actEl.dataset.act]) { actions[actEl.dataset.act](actEl, e); }
  });

  // Dock and windows
  const wins = Object.fromEntries($$('.win').map((w) => [w.dataset.win, w]));
  const front = (w) => { $$('.win').forEach((x) => x.classList.toggle('front', x === w)); const name = { notes: 'Notes', term: 'Terminal', music: 'Music' }[w.dataset.win]; $('.mb-l .app').textContent = name; };
  $$('.dk').forEach((d) => d.addEventListener('click', () => {
    const app = d.dataset.app;
    if (wins[app]) { wins[app].classList.remove('closed'); front(wins[app]); d.classList.add('running'); if (app === 'music' && !S.music.playing) togglePlay(); }
    else if (app === 'cal') actions.meeting();
    else hint(app === 'finder' ? 'Files on the desktop can be dragged onto the notch.' : 'Nothing in the Trash.');
  }));
  // Dock magnification
  const dock = $('.dock');
  dock.addEventListener('pointermove', (e) => {
    if (RM.matches) return;
    const x = toPoint(e).x;
    $$('.dk').forEach((d) => { const r = d.getBoundingClientRect(); const c = (r.left + r.width / 2 - screen.getBoundingClientRect().left) / scale; const k = Math.max(0, 1 - Math.abs(x - c) / 150); const sz = 56 + 26 * k * k; d.style.width = d.style.height = sz + 'px'; });
  });
  dock.addEventListener('pointerleave', () => $$('.dk').forEach((d) => { d.style.width = d.style.height = ''; }));
  $$('.win').forEach((w) => {
    w.addEventListener('pointerdown', () => front(w));
    w.querySelector('[data-close]').addEventListener('click', (e) => { e.stopPropagation(); w.classList.add('closed'); if (w.dataset.win === 'music' && S.music.playing) togglePlay(); });
    const bar = w.querySelector('.win-bar');
    let moving = null;
    bar.addEventListener('pointerdown', (e) => {
      if (e.target.closest('.lights') || moving) return;
      bar.setPointerCapture?.(e.pointerId);
      moving = { id: e.pointerId, start: toPoint(e), l: parseFloat(w.style.left), t: parseFloat(w.style.top) };
    });
    bar.addEventListener('pointermove', (ev) => {
      if (!moving || ev.pointerId !== moving.id) return;
      const p = toPoint(ev); w.style.left = (moving.l + p.x - moving.start.x) + 'px'; w.style.top = Math.max(MB, moving.t + p.y - moving.start.y) + 'px';
    });
    const endMove = (ev) => { if (moving && ev.pointerId === moving.id) moving = null; };
    ['pointerup', 'pointercancel', 'lostpointercapture'].forEach((t) => bar.addEventListener(t, endMove));
  });
  front(wins.notes);
  // Live inputs inside the island: App Volume sliders and Clipboard search.
  root.addEventListener('input', (e) => {
    const v = e.target.closest('[data-vol]');
    if (v) { const r = S.appVol[+v.dataset.vol]; r[1] = v.value / 100; const pct = layer?.querySelector(`[data-volpct="${v.dataset.vol}"]`); if (pct) pct.textContent = v.value + '%'; }
    if (e.target.matches('[data-clipq]')) {
      S.clipQuery = e.target.value;
      const q = S.clipQuery.trim().toLowerCase();
      layer?.querySelectorAll('.s-clip').forEach((row) => { row.style.display = !q || row.querySelector('.tx').textContent.toLowerCase().includes(q) ? '' : 'none'; });
    }
  });
  // Plain text only: nothing pasted or dropped can load remote content.
  const notesBody = $('.notes-body');
  notesBody.addEventListener('paste', (e) => {
    e.preventDefault();
    const text = e.clipboardData?.getData('text/plain') || '';
    const sel = getSelection();
    if (!sel.rangeCount) return;
    const range = sel.getRangeAt(0); range.deleteContents(); range.insertNode(document.createTextNode(text)); range.collapse(false);
  });
  notesBody.addEventListener('drop', (e) => e.preventDefault());
  notesBody.addEventListener('dragover', (e) => e.preventDefault());

  // Drag desktop files onto the notch → Shelf
  let dragging = null;
  const nearNotch = (p) => p.x >= 0 && p.x <= SW && p.y >= 0 && p.y < 190 && Math.abs(p.x - SW / 2) < 260;
  $$('.dicon').forEach((icon) => icon.addEventListener('pointerdown', (e) => {
    if (dragging || closed) return;   // one drag at a time
    e.preventDefault();
    icon.setPointerCapture?.(e.pointerId);
    const ghost = icon.cloneNode(true); ghost.classList.add('dragging'); document.body.append(ghost);
    const drag = dragging = { id: e.pointerId, name: icon.dataset.file, ghost, near: false };
    const move = (ev) => {
      if (ev.pointerId !== drag.id) return;
      ghost.style.left = (ev.clientX - 24) + 'px'; ghost.style.top = (ev.clientY - 30) + 'px';
      const near = nearNotch(toPoint(ev));
      if (near !== drag.near) { drag.near = near; send({ type: near ? 'fileDragApproached' : 'fileDragExited' }); }
    };
    const finish = (ev, dropped) => {
      if (ev.pointerId !== drag.id) return;
      icon.removeEventListener('pointermove', move); icon.removeEventListener('pointerup', onUp);
      icon.removeEventListener('pointercancel', onCancel); icon.removeEventListener('lostpointercapture', onCancel);
      ghost.remove();
      const rp = toPoint(ev), sp = machine.spec;
      const onTarget = dropped && machine.presentation.type === 'dropTarget' && rp.x >= sp.x - 12 && rp.x <= sp.x + sp.width + 12 && rp.y >= 0 && rp.y <= sp.height + 12;
      swallowClick = true; later(() => { swallowClick = false; }, 0);
      if (onTarget) { S.shelf.push(drag.name); S.newTile = true; bump(); send({ type: 'filesDropped' }); transient({ kind: 'notice', title: 'Added to Shelf', symbol: 'tray' }); }
      else if (drag.near) send({ type: 'fileDragExited' });
      if (dragging === drag) dragging = null;
    };
    const onUp = (ev) => finish(ev, true), onCancel = (ev) => finish(ev, false);
    move(e);
    icon.addEventListener('pointermove', move, sig); icon.addEventListener('pointerup', onUp, sig);
    icon.addEventListener('pointercancel', onCancel, sig); icon.addEventListener('lostpointercapture', onCancel, sig);
  }));

  // Scroll gestures on the island (two-finger swipes)
  let wheelEnd = 0, wheeling = false;
  islandEl.addEventListener('wheel', (e) => {
    const body = e.target.closest('.ex-body');
    if (body && Math.abs(e.deltaY) >= Math.abs(e.deltaX) && body.scrollHeight > body.clientHeight + 1) return;   // the body scrolls itself
    e.preventDefault();
    send({ type: 'scroll', dx: -e.deltaX, dy: -e.deltaY, phase: wheeling ? 'changed' : 'began' });
    wheeling = true; clearTimeout(wheelEnd);
    wheelEnd = later(() => { wheeling = false; send({ type: 'scroll', dx: 0, dy: 0, phase: 'ended' }); }, 140);
  }, { passive: false });

  // Keyboard
  const typing = (e) => e.target.isContentEditable || /INPUT|TEXTAREA/.test(e.target.tagName);
  function onKey(e) {
    if (e.key === 'CapsLock' || e.getModifierState?.('CapsLock') !== S.caps) {
      const on = !!e.getModifierState?.('CapsLock');
      if (on !== S.caps) { S.caps = on; transient({ kind: 'capsLock', on }); }
    }
    if (e.type !== 'keydown' || e.isComposing || e.keyCode === 229) return;
    const code = e.code;
    if (e.key === 'Escape') {
      e.preventDefault();
      const p = machine.presentation;
      if (e.shiftKey) return close();
      if (typing(e)) { e.target.blur(); screen.focus({ preventScroll: true }); return; }
      if (p.type === 'expanded' || (p.type === 'transient' && E.TRANSIENT_KINDS[p.kind]?.acceptsClicks)) send({ type: 'escape' });
      else close();
      return;
    }
    if (e.altKey && e.metaKey && code === 'KeyN') { e.preventDefault(); send({ type: 'togglePinned' }); return; }
    if (e.altKey && e.metaKey && code === 'KeyM') { e.preventDefault(); if (!machine.isExpanded) send({ type: 'togglePinned' }); send({ type: 'selectTab', tab: 'mirror' }); return; }
    if (e.altKey && !typing(e) && (code === 'ArrowRight' || code === 'ArrowLeft')) { e.preventDefault(); switchDesktop(code === 'ArrowRight' ? 1 : -1); return; }
    if (typing(e) || e.metaKey || e.ctrlKey) return;
    const map = { BracketLeft: 'vol-', BracketRight: 'vol+', Minus: 'bri-', Equal: 'bri+' };
    if (map[code]) { e.preventDefault(); actions[map[code]](); }
    else if (code === 'KeyI') { e.preventDefault(); send({ type: 'togglePinned' }); }
    else if (code === 'KeyS' && e.shiftKey) { e.preventDefault(); screenshot(); }
  }
  addEventListener('keydown', onKey, { capture: true, signal: ac.signal }); addEventListener('keyup', onKey, { capture: true, signal: ac.signal });
  function onCopy() {
    const sel = String(getSelection() || '').trim();
    if (!sel) return;
    const node = getSelection().anchorNode;
    if (node && root.contains(node)) addClip(sel);
  }
  document.addEventListener('copy', onCopy, sig);

  // Focus management
  const prevFocus = document.activeElement;
  $('[data-act="exit"]').focus({ preventScroll: true });
  function trap(e) {
    if (e.key !== 'Tab') return;
    const f = $$('button, a[href], [contenteditable], input').filter((x) => x.offsetParent !== null && !x.closest('[inert]'));
    if (!f.length) return;
    const first = f[0], lastEl = f[f.length - 1];
    const inside = root.contains(document.activeElement);
    if (!inside) { e.preventDefault(); first.focus(); }
    else if (e.shiftKey && document.activeElement === first) { e.preventDefault(); lastEl.focus(); }
    else if (!e.shiftKey && document.activeElement === lastEl) { e.preventDefault(); first.focus(); }
  }
  addEventListener('keydown', trap, sig);

  function close() {
    if (closed) return;
    closed = true;
    cancelAnimationFrame(raf);
    frames.forEach(cancelAnimationFrame); frames.clear();
    ac.abort();
    timers.forEach(clearTimeout); timers.clear();
    clearTimeout(wheelEnd);
    if (dragging) { dragging.ghost.remove(); dragging = null; }
    root.inert = true;
    background.forEach((el) => { el.inert = false; });
    root.classList.remove('on');
    document.body.classList.remove('sim-open');
    setTimeout(() => root.remove(), 300);
    scrollTo({ top: pageY, behavior: 'instant' });
    const target = returnFocus || prevFocus;
    if (target && target.focus) target.focus({ preventScroll: true });
    onClose && onClose();
  }

  // Go
  $('[data-live="dkmon"]').textContent = new Date().toLocaleDateString([], { month: 'short' }).toUpperCase();
  $('[data-live="dkday"]').textContent = new Date().getDate();
  syncActivities();
  render(); frameFromSpec(); [sx, sw, sh, sr, se].forEach((s) => s.snap()); applyFrame(0);
  pulseFrom = T() + 0.4;
  raf = frame(loop);
  later(() => hint('Hover the notch to open the island. Press <kbd>⌥⌘N</kbd> to pin it.', 4200), 600);
  return { close };
}

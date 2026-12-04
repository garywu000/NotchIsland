// NotchIsland product page. No dependencies.
// The islands move on real springs (SwiftUI-style response / damping), so a new state can interrupt one mid-flight.
(() => {
  'use strict';
  const RM = matchMedia('(prefers-reduced-motion: reduce)');
  const $ = (s, r = document) => r.querySelector(s);
  const $$ = (s, r = document) => [...r.querySelectorAll(s)];
  const clamp = (v, a, b) => Math.min(b, Math.max(a, v));

  // ───────── Springs ─────────
  class Spring {
    constructor(v) { this.v = v; this.t = v; this.vel = 0; }
    step(dt, response, damping) {
      const k = (2 * Math.PI / response) ** 2, c = 4 * Math.PI * damping / response;
      this.vel += (-k * (this.v - this.t) - c * this.vel) * dt;
      this.v += this.vel * dt;
      if (Math.abs(this.v - this.t) < 0.05 && Math.abs(this.vel) < 0.05) { this.v = this.t; this.vel = 0; return true; }
      return false;
    }
    snap() { this.v = this.t; this.vel = 0; }
  }
  const running = new Set();
  let raf = 0, last = 0;
  function loop(now) {
    const dt = last ? Math.min(0.034, (now - last) / 1000) : 1 / 60;
    last = now;
    for (const island of running) {
      // Four sub-steps keep stiff springs stable at 60 Hz.
      let done = false;
      for (let i = 0; i < 4; i++) done = island.step(dt / 4);
      island.apply();
      if (done) running.delete(island);
    }
    raf = running.size ? requestAnimationFrame(loop) : (last = 0, 0);
  }
  const kick = (island) => { running.add(island); if (!raf) raf = requestAnimationFrame(loop); };

  // ───────── Island ─────────
  class Island {
    constructor(el) {
      this.el = el;
      el.insertAdjacentHTML('afterbegin', '<div class="shape"></div>');
      this.shape = el.firstElementChild;
      this.w = new Spring(0); this.h = new Spring(0); this.r = new Spring(0);
      this.key = null; this.layer = null; this.resp = 0.42; this.damp = 0.8;
    }
    set(s) {
      if (s.key === this.key && !s.replay) return this.layer;
      const first = this.key === null;
      this.resp = s.resp ?? 0.42; this.damp = s.damp ?? 0.78;
      this.w.t = s.w; this.h.t = s.h; this.r.t = s.r ?? 12;
      if (first || RM.matches) { this.w.snap(); this.h.snap(); this.r.snap(); }
      const old = this.layer;
      if (old) { old.inert = true; old.classList.add('leave'); setTimeout(() => old.remove(), 220); }
      const layer = document.createElement('div');
      layer.className = 'layer' + (first ? '' : ' enter');
      layer.style.width = s.w + 'px';
      layer.style.height = s.h + 'px';
      layer.innerHTML = s.html || '';
      this.shape.append(layer);
      if (!first) requestAnimationFrame(() => requestAnimationFrame(() => layer.classList.remove('enter')));
      this.layer = layer; this.key = s.key;
      this.apply(); kick(this);
      return layer;
    }
    step(dt) {
      const a = this.w.step(dt, this.resp, this.damp);
      const b = this.h.step(dt, this.resp * 1.08, this.damp);   // height trails width a touch, like the app
      const c = this.r.step(dt, this.resp, 1);
      return a && b && c;
    }
    apply() {
      this.el.style.width = Math.max(0, this.w.v) + 'px';
      this.el.style.height = Math.max(0, this.h.v) + 'px';
      this.el.style.setProperty('--r', Math.max(0, this.r.v) + 'px');
    }
  }

  // ───────── Glyphs ─────────
  const svg = (body, cls = 'glyph', style = '') => `<svg class="${cls}" viewBox="0 0 24 24" style="${style}" aria-hidden="true">${body}</svg>`;
  const G = {
    headphones: svg('<path d="M4 15v-3a8 8 0 0 1 16 0v3"/><rect x="3" y="14" width="4.5" height="7" rx="1.8"/><rect x="16.5" y="14" width="4.5" height="7" rx="1.8"/>', 'glyph', 'color:#fff'),
    speaker: svg('<path d="M4 9.5h3.2L11.5 6v12l-4.3-3.5H4z" fill="#fff" stroke="none"/><path d="M15 10a3 3 0 0 1 0 4M17.6 7.6a6.4 6.4 0 0 1 0 8.8"/>', 'glyph', 'color:#fff'),
    sun: svg('<circle cx="12" cy="12" r="3.6" fill="#fff" stroke="none"/><path d="M12 3v2.4M12 18.6V21M3 12h2.4M18.6 12H21M5.6 5.6l1.7 1.7M16.7 16.7l1.7 1.7M5.6 18.4l1.7-1.7M16.7 7.3l1.7-1.7"/>', 'glyph', 'color:#fff'),
    timer: svg('<circle cx="12" cy="13" r="7.5"/><path d="M12 9v4l2.5 2M10 2.5h4"/>', 'glyph', 'color:var(--orange)'),
    agent: svg('<path d="M12 3v5M12 16v5M3 12h5M16 12h5M5.6 5.6l3.5 3.5M14.9 14.9l3.5 3.5M5.6 18.4l3.5-3.5M14.9 9.1l3.5-3.5"/>', 'glyph spin'),
    caps: svg('<path d="M12 4 4.5 12H8v5h8v-5h3.5z"/><path d="M8 20h8"/>', 'glyph', 'color:#fff'),
    logo: '<svg class="logo" viewBox="0 0 24 24" aria-hidden="true"><rect x="2" y="4" width="20" height="16" rx="5" fill="none" stroke="#fff" stroke-width="1.8"/><path d="M8 4h8v2.4a2.2 2.2 0 0 1-2.2 2.2h-3.6A2.2 2.2 0 0 1 8 6.4z" fill="#fff"/></svg>',
    check: '<span class="check"><svg viewBox="0 0 24 24"><path d="M5 12.5l4.5 4.5L19 7.5"/></svg></span>',
    ring: (p) => `<svg class="ring" viewBox="0 0 24 24" aria-hidden="true"><circle class="track" cx="12" cy="12" r="8"/><circle class="val" cx="12" cy="12" r="8" style="--off:${(50.3 * (1 - p)).toFixed(1)}"/></svg>`,
    wave: '<span class="wave"><i></i><i></i><i></i><i></i></span>',
  };

  // ───────── Notch-island states (shared by the hero and the story) ─────────
  const N = 180, B = 32;   // notch size in points, like a 14" MacBook Pro
  const wings = (l, r, wing, h = B) =>
    `<div class="row" style="height:${h}px"><div class="wing" style="width:${wing}px">${l}</div><div class="pad" style="width:${N}px"></div><div class="wing" style="width:${wing}px">${r}</div></div>`;
  const drop = (inner, h = 34, pad = 18) =>
    `<div class="pad" style="height:${B}px"></div><div class="row" style="height:${h}px;padding:0 ${pad}px 4px;gap:10px">${inner}</div>`;
  const today = () => new Date().toLocaleDateString([], { weekday: 'short', day: 'numeric', month: 'short' });
  const clock = () => new Date().toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' });

  const S = {
    idle: () => ({ key: 'idle', w: N, h: B, r: 10, html: '' }),
    music: () => ({ key: 'music', w: N + 84, h: B, r: 12, html: wings('<span class="art"></span>', G.wave, 42) }),
    player: () => ({
      key: 'player', w: 440, h: 178, r: 32, resp: 0.36, damp: 0.74,
      html: `<div class="row" style="height:${B}px;padding:0 26px;justify-content:space-between"><span class="sub" style="color:rgba(255,255,255,.8)">${today()}</span><span class="sub" style="color:rgba(255,255,255,.8);font-variant-numeric:tabular-nums">${clock()}</span></div>`
        + `<div class="player" style="padding:8px 24px 0;display:flex;gap:14px;align-items:center">
             <span class="art lg"></span>
             <div style="flex:1;min-width:0;text-align:left"><div class="txt" style="font-size:14.5px">Daybreak</div>
               <div class="sub">Quiet Rooms</div><div class="scrub" style="margin-top:12px"><b></b></div></div></div>
           <div class="ctrl" style="margin-top:14px">
             <svg viewBox="0 0 24 24"><path d="M6 6h2v12H6zM9.5 12 18 6v12z"/></svg>
             <svg viewBox="0 0 24 24" style="width:24px;height:24px"><path d="M7 5h3.5v14H7zM13.5 5H17v14h-3.5z"/></svg>
             <svg viewBox="0 0 24 24"><path d="M16 6h2v12h-2zM14.5 12 6 18V6z"/></svg>
             <svg viewBox="0 0 24 24" class="airplay"><path d="M5 17H4a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2h16a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2h-1" fill="none" stroke="#fff" stroke-width="1.8"/><path d="M12 14l5 6H7z"/></svg></div>`,
    }),
    volume: (v) => ({ key: 'volume', w: 224, h: B + 34, r: 22, html: drop(G.speaker + `<div class="bar"><b style="--v:${v}%"></b></div>`) }),
    brightness: (v) => ({ key: 'brightness', w: 224, h: B + 34, r: 22, html: drop(G.sun + `<div class="bar"><b style="--v:${v}%"></b></div>`) }),
    airpods: () => ({ key: 'airpods', w: N + 120, h: B + 6, r: 14, resp: 0.46, damp: 0.8, html: wings(G.headphones, G.ring(0.85), 60, B + 6) }),
    copied: () => ({ key: 'copied' + Date.now(), w: N + 114, h: B + 6, r: 14, resp: 0.36, damp: 0.74, html: wings(G.check, '<span class="txt">Copied</span>', 57, B + 6) }),
    meeting: () => ({
      key: 'meeting', w: 360, h: B + 40, r: 22,
      html: drop(`<span style="width:4px;height:28px;border-radius:2px;background:var(--blue);flex:none"></span>
        <div style="flex:1;text-align:left;min-width:0"><div class="txt">Design review</div><div class="sub">in 12 min · Video call</div></div>
        <span class="pillbtn">Join</span>`, 40),
    }),
    agent: () => ({ key: 'agent', w: N + 96, h: B, r: 12, html: wings(G.agent, '<span class="txt mono" style="color:var(--orange)">12m</span>', 48) }),
    agentDone: () => ({
      key: 'agentDone', w: 300, h: B + 34, r: 22,
      html: drop(G.check + '<div style="flex:1;text-align:left"><span class="txt">Tests passed</span></div><span class="sub">Codex · 3m</span>'),
    }),
    timer: () => ({ key: 'timer', w: N + 100, h: B, r: 12, html: wings(G.timer, '<span class="txt mono t" style="color:var(--orange)">5:00</span>', 50) }),
  };

  // ───────── Hero: the lid opens, then the island wakes ─────────
  const laptop = $('#laptop');
  const hero = new Island($('#hero-island'));
  hero.set(S.idle());
  const chips = $$('.chips button');
  // Timers remove themselves when they fire, so a long visit never piles them up.
  const timerSet = () => {
    const ids = new Set();
    return {
      later(fn, ms) { const id = setTimeout(() => { ids.delete(id); fn(); }, ms); ids.add(id); },
      clear() { ids.forEach(clearTimeout); ids.clear(); },
    };
  };
  const heroT = timerSet();
  const later = heroT.later, clearDemo = heroT.clear;
  let demoIndex = 0, heroHover = false, heroStarted = false, heroVisible = true;
  const demos = ['music', 'airpods', 'meeting', 'agent', 'timer', 'copied'];
  const auto = () => !RM.matches && heroVisible && !document.hidden;

  function layoutHero() {
    const w = laptop.querySelector('.screen').clientWidth;
    const s = clamp(w * 0.15 / N, 0.3, 1.25);
    hero.el.style.setProperty('--s', s);
    laptop.style.setProperty('--mbh', (B * s) + 'px');
  }
  function playDemo(name, user = false) {
    clearDemo();
    demoIndex = demos.indexOf(name);
    chips.forEach((c) => c.classList.toggle('on', c.dataset.demo === name));
    if (name === 'agent') {
      // Reduced Motion: one state per demo, no follow-up change.
      if (RM.matches) hero.set(S.agentDone()); else { hero.set(S.agent()); later(() => hero.set(S.agentDone()), 1900); }
    }
    else if (name === 'timer') {
      const layer = hero.set(S.timer());
      let t = 300;
      const tick = () => { t--; const el = layer.querySelector('.t'); if (el) el.textContent = `${Math.floor(t / 60)}:${String(t % 60).padStart(2, '0')}`; if (t > 296) later(tick, 1000); };
      later(tick, 1000);
    } else hero.set(S[name]());
    // Auto-advance (not with Reduced Motion, off-screen or in a background tab); a chip click holds longer.
    const advance = () => { if (!auto()) return; if (heroHover) later(advance, 2000); else playDemo(demos[(demoIndex + 1) % demos.length]); };
    later(advance, user ? 6000 : 3400);
  }
  new IntersectionObserver(([e]) => {
    const was = heroVisible; heroVisible = e.isIntersecting;
    if (was !== heroVisible) resyncHero();   // leaving clears pending steps; coming back replays the demo
  }).observe(laptop);
  chips.forEach((c) => c.addEventListener('click', () => playDemo(c.dataset.demo, true)));
  // Hover the island: it springs open into the full player, then tucks back.
  hero.el.addEventListener('pointerenter', () => { if (!heroStarted) return; heroHover = true; clearDemo(); hero.set(S.player()); });
  hero.el.addEventListener('pointerleave', () => { if (!heroStarted || !heroHover) return; heroHover = false; playDemo('music'); });
  hero.el.style.pointerEvents = 'auto';

  const mbClock = $('#mb-clock');
  const stripClock = $('#strip-clock');
  const tickClock = () => { mbClock.textContent = `${new Date().toLocaleDateString([], { weekday: 'short' })} ${clock()}`; stripClock.textContent = clock(); };
  // Ticks only while the tab is active and one of the two clocks is on screen.
  tickClock(); setInterval(() => { if (!document.hidden && (heroVisible || storyVisible)) tickClock(); }, 20000);

  layoutHero();
  addEventListener('resize', layoutHero);
  requestAnimationFrame(() => setTimeout(() => laptop.classList.add('open'), RM.matches ? 0 : 250));
  setTimeout(() => { heroStarted = true; playDemo('music'); }, RM.matches ? 200 : 1900);

  // ───────── Story: pinned stage, the island morphs as you scroll ─────────
  const story = $('#story');
  const storyIsland = new Island($('#story-island'));
  storyIsland.set(S.idle());
  const steps = $$('.step');
  const pills = $$('.story-progress button');
  pills.forEach((b, i) => b.addEventListener('click', () => {
    const total = story.offsetHeight - innerHeight;
    scrollTo({ top: story.offsetTop + total * (i + 0.5) / pills.length, behavior: RM.matches ? 'auto' : 'smooth' });
  }));
  let step = -1, storyVisible = false;
  const storyT = timerSet();
  const sLater = storyT.later;

  function layoutStory() {
    const w = $('.strip').clientWidth;
    const ss = clamp((w - 56) / 470, 0.54, 1.3);
    storyIsland.el.style.setProperty('--s', ss);
    $('.strip').style.setProperty('--ss', ss);
  }
  function showStep(i) {
    if (i === step) return;
    step = i;
    storyT.clear();
    steps.forEach((el, j) => el.classList.toggle('on', j === i));
    $('.strip').classList.toggle('expanded', i === 2);
    pills.forEach((b, j) => { b.classList.toggle('on', j === i); b.setAttribute('aria-current', j === i ? 'step' : 'false'); });
    const loops = !RM.matches && storyVisible && !document.hidden;
    switch (i) {
      case 0: storyIsland.set(S.idle()); break;
      case 1: storyIsland.set(S.music()); break;
      case 2:
        if (!loops) { storyIsland.set(S.player()); break; }
        storyIsland.set(S.music()); sLater(() => storyIsland.set(S.player()), 380); break;
      case 3: {
        if (!loops) { storyIsland.set(S.volume(70)); break; }
        // Volume climbs in place, then brightness, then AirPods bloom sideways, on repeat.
        const run = () => {
          let v = 30;
          const layer = storyIsland.set({ ...S.volume(v), replay: true });
          const up = () => { v += 12; const b = layer.querySelector('.bar b'); if (b) b.style.setProperty('--v', v + '%'); if (v < 90) sLater(up, 260); };
          sLater(up, 400);
          sLater(() => storyIsland.set(S.brightness(70)), 2300);
          sLater(() => storyIsland.set(S.airpods()), 3700);
          sLater(run, 6200);
        };
        run(); break;
      }
      case 4: storyIsland.set(S.meeting()); break;
      case 5: {
        if (!loops) { storyIsland.set(S.agentDone()); break; }
        const run = () => { storyIsland.set(S.agent()); sLater(() => storyIsland.set(S.agentDone()), 2200); sLater(run, 4600); };
        run(); break;
      }
    }
  }
  function onScrollStory() {
    const rect = story.getBoundingClientRect();
    const total = story.offsetHeight - innerHeight;
    const p = clamp(-rect.top / total, 0, 1);
    showStep(Math.min(steps.length - 1, Math.floor(p * steps.length * 0.999)));
  }
  layoutStory();
  // Loops run only while the stage is on screen; coming back re-derives the step from the scroll position.
  const resyncStory = () => { step = -1; onScrollStory(); };
  addEventListener('resize', () => { layoutStory(); resyncStory(); });
  new IntersectionObserver(([e]) => {
    storyVisible = e.isIntersecting;
    if (storyVisible) { tickClock(); resyncStory(); } else storyT.clear();
  }).observe($('.story-stage'));

  // Hero: nothing runs while the laptop is off screen or the tab is hidden.
  const heroActive = () => heroVisible && !document.hidden;
  const resyncHero = () => {
    clearDemo();
    if (heroStarted && !heroHover && heroActive()) playDemo(demos[demoIndex]);
  };
  // Reduced Motion switched on: drop pending transitions and land every island where it is going.
  const islands = [];
  const restartLoops = () => {
    if (RM.matches) islands.forEach((i) => { i.w.snap(); i.h.snap(); i.r.snap(); i.apply(); });
    resyncStory(); resyncHero();
  };
  document.addEventListener('visibilitychange', restartLoops);
  RM.addEventListener?.('change', restartLoops);

  // ───────── The page's own island ─────────
  // The nav holds a trigger button and, when open, a separate menu of links (not links inside a button).
  const pageEl = $('#page-island');
  const page = new Island(pageEl);
  islands.push(hero, storyIsland, page);
  // First in the nav, so Tab goes trigger → menu links.
  pageEl.insertAdjacentHTML('afterbegin', '<button class="pi-trigger" type="button" aria-expanded="false" aria-controls="pi-menu" aria-label="Open the NotchIsland menu"></button>');
  const trigger = pageEl.firstElementChild;
  const measure = (() => {
    const ctx = document.createElement('canvas').getContext('2d');
    return (t) => { ctx.font = '600 13px -apple-system, BlinkMacSystemFont, system-ui, sans-serif'; return Math.ceil(ctx.measureText(t).width); };
  })();
  const sectionLabel = { top: 'NotchIsland', story: 'Overview', features: 'Tools', all: 'Everything', try: 'Simulator', get: 'Install' };
  let label = 'NotchIsland', menuOpen = false, popTimer = 0, scrollP = 0;
  const P = {
    idle: () => ({
      key: 'idle:' + label, w: 14 + 18 + 10 + measure(label) + 14 + 20 + 9, h: 36, r: 18, resp: 0.4, damp: 0.82,
      html: `<div class="row pi-idle">${G.logo}<span class="pi-label">${label}</span>
        <svg class="pi-ring" viewBox="0 0 24 24" aria-hidden="true"><circle class="track" cx="12" cy="12" r="8"/><circle class="val" cx="12" cy="12" r="8" style="stroke-dashoffset:${50.3 * (1 - scrollP)}"/></svg></div>`,
    }),
    menu: () => ({
      key: 'menu', w: Math.min(316, innerWidth - 24), h: 104, r: 22, resp: 0.34, damp: 0.76,
      html: `<div class="pi-menu" id="pi-menu" style="display:flex;flex-direction:column">
        <div class="links"><a href="#story">Overview</a><a href="#features">Tools</a><a href="#try">Try it</a></div>
        <a class="dl" href="https://github.com/garywu000/NotchIsland/releases/latest/download/NotchIsland.dmg">Download for Mac</a></div>`,
    }),
    copied: () => ({ key: 'copied' + Date.now(), w: 132, h: 36, r: 18, resp: 0.34, damp: 0.7, html: `<div class="row pi-pop">${G.check}<span class="txt">Copied</span></div>` }),
    caps: (on) => ({
      key: 'caps' + on, w: 196, h: 36, r: 18,
      html: `<div class="row pi-pop">${G.caps}<span class="txt">Caps Lock ${on ? 'On' : 'Off'}</span><span style="width:6px;height:6px;border-radius:50%;background:${on ? 'var(--green)' : '#48484a'}"></span></div>`,
    }),
    level: (kind, v) => ({
      key: kind, w: 236, h: 36, r: 18,
      html: `<div class="row pi-pop" style="gap:12px">${kind === 'volume' ? G.speaker : G.sun}<div class="bar"><b style="--v:${v}%"></b></div></div>`,
    }),
    welcome: () => ({ key: 'welcome' + Date.now(), w: 176, h: 36, r: 18, resp: 0.38, damp: 0.7, html: `<div class="row pi-pop">${G.logo}<span class="txt">Welcome back</span></div>` }),
  };
  const idle = () => { if (!menuOpen) page.set(P.idle()); };
  function pop(state, ms = 1500) {
    if (menuOpen || simOpen()) return null;
    clearTimeout(popTimer);
    const layer = page.set(state);
    popTimer = setTimeout(idle, ms);
    return layer;
  }
  function setMenu(open) {
    if (open && simOpen()) return;
    if (open === menuOpen) return;
    menuOpen = open;
    pageEl.classList.toggle('open', open);
    trigger.setAttribute('aria-expanded', String(open));
    trigger.setAttribute('aria-label', open ? 'Close the NotchIsland menu' : 'Open the NotchIsland menu');
    // Focus inside the closing menu goes back to the trigger, not to a link that is about to go away.
    if (!open && pageEl.contains(document.activeElement) && document.activeElement !== trigger) trigger.focus();
    clearTimeout(popTimer);
    page.set(open ? P.menu() : P.idle());
  }
  page.set(P.idle());

  let hoverTimer = 0, lastPointer = 'mouse';
  pageEl.addEventListener('pointerdown', (e) => { lastPointer = e.pointerType; });
  pageEl.addEventListener('pointerenter', (e) => { if (e.pointerType === 'mouse') { clearTimeout(hoverTimer); hoverTimer = setTimeout(() => setMenu(true), 120); } });
  pageEl.addEventListener('pointerleave', (e) => { if (e.pointerType === 'mouse') { clearTimeout(hoverTimer); hoverTimer = setTimeout(() => setMenu(false), 260); } });
  pageEl.addEventListener('click', (e) => {
    if (e.target.closest('a')) { clearTimeout(hoverTimer); setMenu(false); return; }
    // Keyboard (Enter/Space on the button) and taps toggle; a mouse already opened it on hover.
    if (e.target === trigger && (e.detail === 0 || lastPointer !== 'mouse')) { clearTimeout(hoverTimer); setMenu(!menuOpen); }
    lastPointer = 'mouse';
  });
  pageEl.addEventListener('keydown', (e) => {
    if (e.key !== 'Escape') return;
    clearTimeout(hoverTimer);   // a hover that was about to open the menu must not open it after Escape
    if (menuOpen) { setMenu(false); trigger.focus(); }
  });
  document.addEventListener('pointerdown', (e) => { if (menuOpen && !pageEl.contains(e.target)) setMenu(false); });

  // Real events on this page → pop-ups in its island.
  const simOpen = () => document.body.classList.contains('sim-open');
  document.addEventListener('copy', () => { if (!simOpen() && String(getSelection() || '').trim()) pop(P.copied(), 1300); });
  let caps = null;
  const capsCheck = (e) => {
    if (simOpen() || e.key !== 'CapsLock' || typeof e.getModifierState !== 'function') return;
    const on = e.getModifierState('CapsLock');
    if (on !== caps) { caps = on; pop(P.caps(on), 1300); }
  };
  addEventListener('keydown', capsCheck); addEventListener('keyup', capsCheck);
  let hiddenAt = 0, welcomeTimer = 0;
  document.addEventListener('visibilitychange', () => {
    if (document.hidden) hiddenAt = Date.now();
    else if (hiddenAt && Date.now() - hiddenAt > 1500 && !simOpen()) welcomeTimer = setTimeout(() => { if (!simOpen()) pop(P.welcome(), 1800); }, 350);
    if (simOpen()) hiddenAt = 0;
  });

  // Copy buttons: copy the install command, confirm in the island and on the button.
  async function writeClipboard(text) {
    try { await navigator.clipboard.writeText(text); return true; } catch { /* fall back below */ }
    const ta = document.createElement('textarea');
    ta.value = text; ta.setAttribute('readonly', ''); ta.style.cssText = 'position:fixed;opacity:0;top:0;left:0';
    document.body.append(ta); ta.select();
    let ok = false;
    try { ok = document.execCommand('copy'); } catch { ok = false; }
    ta.remove();
    return ok;
  }
  // Feedback belongs to the control that was used; a retry clears that control's old feedback first.
  const feedback = new WeakMap();
  async function copyFrom(btn) {
    const lab = btn.querySelector('.copy-label'), code = btn.querySelector('code');
    clearTimeout(feedback.get(btn));
    btn.classList.remove('copied');
    if (await writeClipboard(btn.dataset.copy)) {
      pop(P.copied(), 1300);
      btn.classList.add('copied'); lab.textContent = 'Copied';
      feedback.set(btn, setTimeout(() => { btn.classList.remove('copied'); lab.textContent = 'Copy'; }, 1600));
      return true;
    }
    // No clipboard access: show the whole command, selected, so the visitor's own copy works (and the island confirms).
    code.textContent = btn.dataset.copy; code.classList.add('full'); btn.classList.add('manual');
    lab.textContent = 'Press \u2318C';
    const range = document.createRange(); range.selectNodeContents(code);
    const sel = getSelection(); sel.removeAllRanges(); sel.addRange(range);
    return false;
  }
  $$('.cmd[data-copy]').forEach((field) => field.querySelector('.copy-label').addEventListener('click', () => copyFrom(field)));

  // Keycaps in "Try it".
  const levels = { volume: 50, brightness: 60 };
  let virtualCaps = false;
  $$('.key').forEach((key) => key.addEventListener('click', async () => {
    const k = key.dataset.key;
    if (k === 'copy') {
      // Copies the install command; if the browser blocks it, the island says so right where the visitor is looking.
      const ok = await writeClipboard(key.closest('[data-copy]')?.dataset.copy || $('[data-copy]').dataset.copy);
      if (ok) pop(P.copied(), 1300);
      else pop({ key: 'blocked' + Date.now(), w: 268, h: 36, r: 18, html: '<div class="row pi-pop"><span class="txt">Clipboard blocked \u00b7 use the command below</span></div>' }, 2600);
      return;
    }
    if (k === 'caps') { virtualCaps = !virtualCaps; key.classList.toggle('on', virtualCaps); pop(P.caps(virtualCaps), 1300); return; }
    const kind = k.startsWith('vol') ? 'volume' : 'brightness';
    levels[kind] = clamp(levels[kind] + (k.endsWith('up') ? 12.5 : -12.5), 0, 100);
    if (!menuOpen && page.key === kind) {
      page.layer.querySelector('.bar b').style.setProperty('--v', levels[kind] + '%');
      clearTimeout(popTimer); popTimer = setTimeout(idle, 1400);
    } else pop(P.level(kind, levels[kind]), 1400);
  }));

  // Section label and scroll ring in the idle pill.
  const sections = $$('main > section');
  function onScrollPage() {
    const max = document.documentElement.scrollHeight - innerHeight;
    scrollP = max > 0 ? clamp(scrollY / max, 0, 1) : 0;
    let current = sections[0];
    for (const s of sections) if (s.getBoundingClientRect().top <= innerHeight * 0.4) current = s;
    const next = sectionLabel[current.id] || 'NotchIsland';
    if (next !== label) { label = next; if (!menuOpen && page.key.startsWith('idle')) page.set(P.idle()); }
    const ring = page.layer && page.layer.querySelector('.pi-ring .val');
    if (ring) ring.style.strokeDashoffset = 50.3 * (1 - scrollP);
  }

  let ticking = false;
  addEventListener('scroll', () => {
    if (ticking) return;
    ticking = true;
    requestAnimationFrame(() => { ticking = false; onScrollStory(); onScrollPage(); });
  }, { passive: true });
  onScrollStory(); onScrollPage();

  // ───────── Small things ─────────
  // Reveal on scroll.
  const io = new IntersectionObserver((entries) => entries.forEach((e) => { if (e.isIntersecting) { e.target.classList.add('in'); io.unobserve(e.target); } }), { threshold: 0.12 });
  $$('.reveal').forEach((el) => io.observe(el));

  // System stats card: the app's ring strip (sample values, only while visible).
  const C17 = 2 * Math.PI * 17;
  const setRing = (id, p) => { const el = $('#' + id); if (el) el.style.strokeDashoffset = (C17 * (1 - p)).toFixed(1); };
  let cpu = 0.24, mem = 0.61, down = 2.4;
  const statsTick = () => {
    cpu = clamp(cpu + (Math.random() - 0.5) * 0.14, 0.08, 0.62); mem = clamp(mem + (Math.random() - 0.5) * 0.008, 0.59, 0.63);
    down = clamp(down + (Math.random() - 0.5) * 0.8, 0.4, 6);
    setRing('rg-cpu', cpu); setRing('rg-mem', mem); setRing('rg-bat', 0.82);
    $('#st-cpu').textContent = Math.round(cpu * 100) + '%'; $('#st-mem').textContent = Math.round(mem * 100) + '%';
    $('#st-net').textContent = '↓ ' + down.toFixed(1) + ' MB/s';
  };
  let statsTimer = 0, statsVisible = false;
  const runStats = () => {
    clearInterval(statsTimer); statsTimer = 0;
    if (statsVisible) statsTick();
    if (statsVisible && !RM.matches && !document.hidden) statsTimer = setInterval(statsTick, 1600);
  };
  new IntersectionObserver(([e]) => { statsVisible = e.isIntersecting; runStats(); }).observe($('.stats'));
  RM.addEventListener?.('change', runStats);
  document.addEventListener('visibilitychange', runStats);

  // The simulator loads only when someone asks for it.
  let simLoading = false, cssReady = null;
  const loadCSS = () => cssReady ||= new Promise((resolve, reject) => {
    const link = document.createElement('link');
    link.rel = 'stylesheet'; link.href = 'sim/sim.css';
    link.onload = () => resolve();
    link.onerror = () => { link.remove(); cssReady = null; reject(new Error('css')); };   // retryable
    document.head.append(link);
  });
  let launchSeq = 0;
  async function launchSimulator(e, origin) {
    if (simLoading || simOpen()) return;
    const launcher = e?.currentTarget instanceof HTMLElement ? e.currentTarget : null;
    const viaHash = !launcher;
    const seq = ++launchSeq;
    // Where to return on close: the entry the visitor came from.
    const back = origin || (viaHash ? location.pathname + location.search : location.href.replace(/#simulator$/, ''));
    simLoading = true;
    try {
      const [{ openSimulator }] = await Promise.all([import('./sim/sim.js'), loadCSS()]);
      if (seq !== launchSeq || (viaHash && location.hash !== '#simulator')) return;   // navigation moved on while loading
      // Quiet the page island first: no menu, no pending pop-ups underneath the dialog.
      clearTimeout(hoverTimer); clearTimeout(popTimer); clearTimeout(welcomeTimer); hiddenAt = 0; setMenu(false); page.set(P.idle());
      if (location.hash !== '#simulator') history.pushState({ sim: true }, '', location.pathname + location.search + '#simulator');
      simHandle = openSimulator({
        returnFocus: launcher || $('[data-launch]'),
        onClose: () => {
          simHandle = null;
          if (location.hash !== '#simulator') return;
          if (history.state?.sim) history.back(); else history.replaceState(null, '', back);
        },
      });
      $$('.sim-error').forEach((n) => n.remove());
    } catch {
      $$('.sim-error').forEach((n) => n.remove());
      const anchor = launcher || $('.sim-card .cta-row');
      anchor.insertAdjacentHTML('afterend', '<p class="fine sim-error" role="alert">The simulator couldn’t load. Check your connection, then <button type="button" class="link-btn" data-retry>try again</button>.</p>');
      $('[data-retry]')?.addEventListener('click', () => launchSimulator(null, back));
      if (viaHash) { history.replaceState(null, '', back); $('#try').scrollIntoView(); }
    } finally { simLoading = false; }
  }
  let simHandle = null;
  $$('[data-launch]').forEach((b) => b.addEventListener('click', (e) => launchSimulator(e)));
  // Deep link and back/forward: #simulator opens it, leaving the hash closes it.
  addEventListener('hashchange', (e) => {
    if (location.hash === '#simulator') launchSimulator(null, e.oldURL && !/#simulator$/.test(e.oldURL) ? e.oldURL : undefined);
    else { launchSeq++; if (simHandle) simHandle.close(); }
  });
  addEventListener('popstate', () => { if (location.hash !== '#simulator') { launchSeq++; if (simHandle) simHandle.close(); } });
  if (location.hash === '#simulator') launchSimulator();
})();

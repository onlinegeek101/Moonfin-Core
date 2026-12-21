// Web player controls (osd.html) over a simulated native player.
//
// The page runs with a stand-in window.roxyHost that behaves like the app's
// bridge: it keeps a playback clock, answers play/pause/seek, and sends
// 'player' state four times a second. Measures what the controls add on
// top of the native picture: key-to-paint lag, dropped frames while the
// progress bar animates, main-thread blocking, and memory.
//
//   node osd-bench.cjs [--cpu 1,4,6] [--out results/osd.json]
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');

const args = process.argv.slice(2);
const opt = (k, d) => { const i = args.indexOf(k); return i >= 0 ? args[i + 1] : d; };
const BASE = opt('--base', 'http://127.0.0.1:8096');
const CPUS = opt('--cpu', '1,4,6').split(',').map(Number);
const OUT = opt('--out', path.join(__dirname, 'results', 'osd.json'));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const q = (a, p) => { a = a.filter((x) => x != null).sort((x, y) => x - y); return a.length ? a[Math.min(a.length - 1, Math.floor(p * a.length))] : null; };

const HOST = (cfg) => {
  const state = { itemId: cfg.itemId, positionMs: 600000, durationMs: 6000000, bufferedMs: 660000, playing: true, buffering: false, audioStreamIndex: 1, subtitleStreamIndex: -1 };
  let at = performance.now();
  const now = () => { if (state.playing) { state.positionMs += performance.now() - at; } at = performance.now(); return state; };
  const emit = () => window.dispatchEvent(new CustomEvent('roxyhost', { detail: { type: 'player', ...now() } }));
  window.__osd = { commands: [] };
  const host = {
    version: 2, serverUrl: cfg.base, accessToken: cfg.token, userId: cfg.userId, deviceId: 'bench', platform: 'androidtv', onBack: null,
    post(m) {
      if (m.type === 'player') {
        window.__osd.commands.push(m);
        now();
        if (m.cmd === 'toggle') state.playing = !state.playing;
        if (m.cmd === 'seek') state.positionMs = m.value;
        if (m.cmd === 'audio') state.audioStreamIndex = m.value;
        if (m.cmd === 'subtitle') state.subtitleStreamIndex = m.value;
        setTimeout(emit, 30); // the app answers within a frame or two
      }
      if (m.type === 'ready') emit();
      return Promise.resolve(true);
    },
  };
  Object.defineProperty(window, 'roxyHost', { value: host });
  setInterval(emit, 250);
  // Measurement hooks.
  window.__b = { events: [], frames: [], loaf: [] };
  new PerformanceObserver((l) => { for (const e of l.getEntries()) if (e.name === 'keydown') window.__b.events.push(e.duration); }).observe({ type: 'event', durationThreshold: 16, buffered: true });
  try { new PerformanceObserver((l) => { for (const e of l.getEntries()) window.__b.loaf.push(e.blockingDuration); }).observe({ type: 'long-animation-frame', buffered: true }); } catch {}
  let last = 0;
  const tick = (t) => { if (last) window.__b.frames.push(t - last); last = t; requestAnimationFrame(tick); };
  requestAnimationFrame(tick);
};

(async () => {
  const login = await (await fetch(`${BASE}/Users/AuthenticateByName`, { method: 'POST', headers: { 'Content-Type': 'application/json', Authorization: 'MediaBrowser Client="bench", Device="bench", DeviceId="bench", Version="1"' }, body: JSON.stringify({ Username: 'tj', Pw: 'pw' }) })).json();
  const items = await (await fetch(`${BASE}/Users/${login.User.Id}/Items?Recursive=true&IncludeItemTypes=Episode&Limit=1`, { headers: { Authorization: `MediaBrowser Token="${login.AccessToken}"` } })).json();
  const cfg = { base: BASE, token: login.AccessToken, userId: login.User.Id, itemId: items.Items[0].Id };
  const browser = await chromium.launch();
  const results = [];
  for (const cpu of CPUS) {
    const ctx = await browser.newContext({ viewport: { width: 1920, height: 1080 } });
    await ctx.addInitScript(HOST, cfg);
    const page = await ctx.newPage();
    const cdp = await ctx.newCDPSession(page);
    await cdp.send('Performance.enable');
    if (cpu > 1) await cdp.send('Emulation.setCPUThrottlingRate', { rate: cpu });
    const t0 = Date.now();
    await page.goto(`${BASE}/roxy/osd.html`);
    await page.waitForFunction(() => document.querySelector('.osd .title')?.textContent);
    const loadMs = Date.now() - t0;
    await sleep(800);
    await page.evaluate(() => { window.__b.events = []; window.__b.frames = []; window.__b.loaf = []; });
    // Viewer session: browse buttons, open/close a picker, scrub, hide/show.
    const keys = ['ArrowRight', 'ArrowRight', 'ArrowRight', 'Enter', 'ArrowDown', 'ArrowUp', 'Escape', 'ArrowLeft', 'ArrowLeft', 'ArrowLeft', 'Enter', 'Enter',
      'ArrowDown', 'ArrowRight', 'ArrowRight', 'ArrowRight', 'ArrowLeft', 'ArrowUp', 'ArrowRight', 'ArrowLeft'];
    for (const k of keys) { await page.keyboard.press(k); await sleep(450); }
    // Then just watch with the controls up for 5 s (progress bar animating).
    await page.keyboard.press('ArrowUp');
    await sleep(5000);
    const b = await page.evaluate(() => window.__b);
    const m = await cdp.send('Performance.getMetrics');
    const g = (n) => m.metrics.find((x) => x.name === n)?.value;
    const frames = b.frames.filter((x) => x < 1000);
    const dropped = frames.reduce((a, f) => a + Math.max(0, Math.round(f / 16.667) - 1), 0);
    const cmds = await page.evaluate(() => window.__osd.commands.map((c) => c.cmd));
    if (cpu === CPUS[0]) {
      await page.addStyleTag({ content: 'html{background:#3a5a7a !important}' });
      await page.keyboard.press('ArrowUp');
      await sleep(300);
      await page.screenshot({ path: path.join(path.dirname(OUT), 'osd.png') });
    }
    const r = {
      cpu, loadMs, keyP50: q(b.events, 0.5) ?? '<16', keyP95: q(b.events, 0.95) ?? '<16', slowKeys: b.events.length,
      frames: frames.length, droppedFrames: dropped, dropRate: +(dropped / (frames.length + dropped)).toFixed(3),
      longestFrameMs: Math.round(Math.max(...frames)), blockingMs: Math.round(b.loaf.reduce((a, x) => a + x, 0)),
      heapMB: +(g('JSHeapUsedSize') / 1048576).toFixed(1), nodes: g('Nodes'), commands: cmds,
    };
    results.push(r);
    console.log(JSON.stringify(r));
    await ctx.close();
  }
  await browser.close();
  fs.mkdirSync(path.dirname(OUT), { recursive: true });
  fs.writeFileSync(OUT, JSON.stringify(results, null, 1));
})();

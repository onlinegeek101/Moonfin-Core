// Perf bench for Roxy web vs Moonfin web against the mock Jellyfin server.
//
//   node bench.cjs [--client roxy|moonfin|both] [--cpu 1,4,6] [--runs 3]
//                  [--net lan|remote] [--out results/x.json]
//
// Each run starts from a copy of a signed-in profile (setup-profiles.cjs),
// so it measures a returning user. "cold" clears the HTTP cache first,
// "warm" keeps it, like opening the app again the next day.
//
// Measured with the same method for both clients:
//  - startup: time to first paint, time until the screen stops changing
//    (screencast frames), bytes and requests, JS heap, long tasks.
//  - remote input: Event Timing duration of each key press (input to the
//    next paint), and long animation frames while moving.
// Roxy only (needs its in-page hooks): search, detail, video start and seek.
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');

const args = process.argv.slice(2);
const opt = (k, d) => { const i = args.indexOf(k); return i >= 0 ? args[i + 1] : d; };
const BASE = opt('--base', 'http://127.0.0.1:8096');
const CLIENTS = opt('--client', 'both') === 'both' ? ['roxy', 'moonfin'] : [opt('--client')];
const CPUS = opt('--cpu', '1,4,6').split(',').map(Number);
const RUNS = +opt('--runs', 3);
const NET = opt('--net', 'lan');
const PROFILES = opt('--profiles', '/tmp/claude-0/profiles');
const OUT = opt('--out', path.join(__dirname, 'results', `bench-${NET}.json`));
const ONLY = opt('--only', 'startup,input,roxy-extras').split(',');
const URLS = { roxy: `${BASE}/roxy/?tv=1${process.env.NOSW ? '&nosw' : ''}`, moonfin: `${BASE}/moonfin/` };
const NETS = {
  lan: null,
  // Away from home over Tailscale on a decent connection.
  remote: { offline: false, latency: 45, downloadThroughput: (25e6 / 8), uploadThroughput: (10e6 / 8) },
};

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const q = (a, p) => { if (!a.length) return null; const s = [...a].sort((x, y) => x - y); return s[Math.min(s.length - 1, Math.floor(p * s.length))]; };
const med = (a) => q(a, 0.5);
const r1 = (x) => (x == null ? null : Math.round(x));

// Collected in the page for both clients.
const INIT = () => {
  window.__bench = { events: [], loaf: [], longtasks: [] };
  try {
    new PerformanceObserver((l) => { for (const e of l.getEntries()) if (e.name.startsWith('key')) window.__bench.events.push({ name: e.name, start: e.startTime, dur: e.duration, proc: e.processingEnd - e.processingStart }); })
      .observe({ type: 'event', durationThreshold: 16, buffered: true });
  } catch {}
  try { new PerformanceObserver((l) => { for (const e of l.getEntries()) window.__bench.loaf.push({ start: e.startTime, dur: e.duration, block: e.blockingDuration }); }).observe({ type: 'long-animation-frame', buffered: true }); } catch {}
  try { new PerformanceObserver((l) => { for (const e of l.getEntries()) window.__bench.longtasks.push({ start: e.startTime, dur: e.duration }); }).observe({ type: 'longtask', buffered: true }); } catch {}
};

async function launch(client, cpu, cold) {
  const dir = `/tmp/claude-0/run-profile-${client}`;
  fs.rmSync(dir, { recursive: true, force: true });
  fs.cpSync(`${PROFILES}/${client}`, dir, { recursive: true });
  // A first visit: no HTTP cache, no compiled-code cache, no service worker.
  if (cold) for (const d of ['Cache', 'Code Cache', 'Service Worker', 'GPUCache']) fs.rmSync(path.join(dir, 'Default', d), { recursive: true, force: true });
  const ctx = await chromium.launchPersistentContext(dir, { channel: process.env.PW_CHANNEL || undefined, viewport: { width: 1920, height: 1080 }, args: ['--autoplay-policy=no-user-gesture-required',
    // Keep one renderer across navigations: a process swap detaches the CDP
    // session (and would drop its CPU throttling).
    '--disable-features=ProactivelySwapBrowsingInstance,BackForwardCache,RenderDocument'] });
  await ctx.addInitScript(INIT);
  const page = await ctx.newPage();
  for (const p of ctx.pages()) if (p !== page) await p.close().catch(() => {});
  // Land on the server's origin first, so the real navigation stays in the
  // same renderer and the CDP session below is not detached by a process swap.
  await page.goto(`${BASE}/System/Ping`);
  const cdp = await ctx.newCDPSession(page);
  await cdp.send('Network.enable');
  await cdp.send('Performance.enable');
  if (cold) await cdp.send('Network.clearBrowserCache');
  if (NETS[NET]) await cdp.send('Network.emulateNetworkConditions', NETS[NET]);
  if (cpu > 1) await cdp.send('Emulation.setCPUThrottlingRate', { rate: cpu });
  if (process.env.BENCH_DEBUG) {
    page.on('crash', () => console.error('DBG crash'));
    page.on('close', () => console.error('DBG close'));
    page.on('framenavigated', (f) => f === page.mainFrame() && console.error('DBG nav', f.url()));
    cdp.on('Inspector.detached', (e) => console.error('DBG detached', JSON.stringify(e)));
    cdp.on('Inspector.targetCrashed', () => console.error('DBG targetCrashed'));
  }
  const net = { bytes: 0, requests: 0, api: 0 };
  cdp.on('Network.loadingFinished', (e) => { net.bytes += e.encodedDataLength; net.requests++; });
  cdp.on('Network.requestWillBeSent', (e) => { if (!/\/(roxy|moonfin)\//.test(e.request.url) && !/Images/.test(e.request.url)) net.api++; });
  return { ctx, page, cdp, net };
}

/** Watches screencast frames; the screen is "settled" once nothing changes for [quiet] ms. */
async function settle(cdp, t0, { quiet = 2500, max = 45000 } = {}) {
  const frames = [];
  const h = (f) => { frames.push(Date.now() - t0); cdp.send('Page.screencastFrameAck', { sessionId: f.sessionId }).catch(() => {}); };
  cdp.on('Page.screencastFrame', h);
  await cdp.send('Page.startScreencast', { format: 'jpeg', quality: 20, maxWidth: 320, maxHeight: 180, everyNthFrame: 1 });
  const start = Date.now();
  while (Date.now() - start < max) {
    await sleep(200);
    const last = frames.at(-1);
    if (last != null && Date.now() - t0 - last > quiet && frames.length > 2) break;
  }
  await cdp.send('Page.stopScreencast');
  cdp.off('Page.screencastFrame', h);
  return { firstFrame: frames[0] ?? null, settled: frames.at(-1) ?? null, frames: frames.length };
}

async function heap(cdp) {
  const m = await cdp.send('Performance.getMetrics');
  const g = (n) => m.metrics.find((x) => x.name === n)?.value;
  return { heapMB: +(g('JSHeapUsedSize') / 1048576).toFixed(1), nodes: g('Nodes') };
}

async function startup(client, cpu, cold) {
  const { ctx, page, cdp, net } = await launch(client, cpu, cold);
  await fetch(`${BASE}/__mock/tally?reset`);
  const t0 = Date.now();
  let s;
  try {
    await page.goto(URLS[client], { waitUntil: 'commit' });
    s = await settle(cdp, t0);
  } catch (e) { await ctx.close().catch(() => {}); throw e; }
  const paint = await page.evaluate(() => {
    const fcp = performance.getEntriesByName('first-contentful-paint')[0]?.startTime ?? null;
    const marks = window.__roxyPerf?.marks ?? {};
    const lt = window.__bench.longtasks;
    return { fcp, marks, longTasks: lt.length, longTaskMs: lt.reduce((a, b) => a + b.dur, 0) };
  });
  const mem = await heap(cdp);
  // Bytes as the server sent them: the page can't see what its service
  // worker fetched.
  const sent = await (await fetch(`${BASE}/__mock/tally?reset`)).json();
  // Leave the page signed in and settled for the input test.
  return { ctx, page, cdp, result: { client, cpu, cold, ...s, fcp: r1(paint.fcp), homeInteractive: r1(paint.marks['home-interactive']), longTasks: paint.longTasks, longTaskMs: r1(paint.longTaskMs), kb: Math.round(sent.bytes / 1024), imageKb: Math.round(sent.imageBytes / 1024), requests: sent.requests, apiCalls: sent.api, ...mem } };
}

async function input(client, page, cdp) {
  // Moonfin needs a first key to move focus into its content.
  await page.evaluate(() => { window.__bench.events.length = 0; window.__bench.loaf.length = 0; });
  const keys = [...Array(4).fill('ArrowDown'), ...Array(16).fill('ArrowRight'), ...Array(4).fill('ArrowDown'), ...Array(8).fill('ArrowLeft'), ...Array(6).fill('ArrowUp')];
  for (const k of keys) { await page.keyboard.press(k); await sleep(180); }
  await sleep(1200);
  const r = await page.evaluate(() => window.__bench);
  const down = r.events.filter((e) => e.name === 'keydown').map((e) => e.dur);
  const loafMs = r.loaf.reduce((a, b) => a + b.dur, 0);
  const mem = await heap(cdp);
  return { presses: keys.length, measured: down.length, keyP50: r1(med(down)), keyP95: r1(q(down, 0.95)), keyMax: r1(Math.max(0, ...down)), slowFrames: r.loaf.length, slowFrameMs: r1(loafMs), blockingMs: r1(r.loaf.reduce((a, b) => a + (b.block ?? 0), 0)), heapAfterMB: mem.heapMB, nodesAfter: mem.nodes };
}

async function roxyExtras(page) {
  const out = {};
  // Detail: open the focused card, time to its buttons.
  await page.keyboard.press('Escape').catch(() => {});
  out.detailMs = await page.evaluate(async () => {
    const card = document.querySelector('.view:not([hidden]) .card');
    const t = performance.now();
    card.click();
    for (let i = 0; i < 200; i++) { await new Promise((r) => setTimeout(r, 10)); if (document.querySelector('.detail .actions .btn')) break; }
    await new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)));
    return Math.round(performance.now() - t);
  });
  await page.goBack(); await sleep(400);
  // Search: type a term a key at a time, like a remote keyboard.
  await page.evaluate(() => [...document.querySelectorAll('.topbar .btn')].find((b) => b.textContent === 'Search').click());
  await page.waitForSelector('.search input');
  const times = await page.evaluate(async () => {
    const input = document.querySelector('.search input');
    const res = [];
    for (const ch of 'golden') {
      const t = performance.now();
      const got = new Promise((r) => {
        const h = (e) => { if (e.detail.final) { window.removeEventListener('roxy:search-rendered', h); r(e.detail); } };
        window.addEventListener('roxy:search-rendered', h);
        setTimeout(() => r(null), 5000);
      });
      input.value += ch;
      input.dispatchEvent(new Event('input'));
      const d = await got;
      await new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)));
      res.push({ term: input.value, ms: Math.round(performance.now() - t), n: d?.n });
    }
    return res;
  });
  out.searchPerKeyMs = times.map((x) => x.ms);
  out.searchResults = times.at(-1)?.n;
  await page.goBack(); await sleep(300);
  // Video: direct play then the server transcode path, start and seek.
  for (const mode of ['direct', 'transcode']) {
    if (mode === 'transcode') {
      await page.goto(page.url().split('?')[0] + '?tv=1&transcode', { waitUntil: 'load' });
      await page.waitForSelector('.card');
      await fetch(`${BASE}/__mock/reset`);
    }
    // Start from a movie's detail page, like a viewer would.
    await page.evaluate(() => document.querySelector('.view:not([hidden]) .row:nth-of-type(3) .card, .view:not([hidden]) .card').click());
    await page.waitForSelector('.detail .actions .btn');
    const start = await page.evaluate(async () => {
      const got = new Promise((res) => { const h = (e) => { window.removeEventListener('roxy:play-started', h); res(e.detail); }; window.addEventListener('roxy:play-started', h); setTimeout(() => res(null), 20000); });
      document.querySelector('.detail .actions .btn').click();
      return got;
    });
    await sleep(1500);
    const seeks = [];
    for (const target of [300, 120, 480]) {
      const s = await page.evaluate(async (t) => {
        const v = document.querySelector('.player video');
        const before = performance.now();
        v.currentTime = t;
        await new Promise((res) => v.addEventListener('seeked', res, { once: true }));
        if (v.readyState < 3) await new Promise((res) => { v.addEventListener('canplay', res, { once: true }); setTimeout(res, 20000); });
        return Math.round(performance.now() - before);
      }, target);
      seeks.push(s);
      await sleep(800);
    }
    out[mode] = { startMs: start ? Math.round(start.ms) : null, seekMs: seeks };
    await page.keyboard.press('Escape');
    await sleep(500);
  }
  return out;
}

(async () => {
  fs.mkdirSync(path.dirname(OUT), { recursive: true });
  const results = [];
  for (const cpu of CPUS) {
    for (const client of CLIENTS) {
      for (const cold of [true, false]) {
        for (let run = 0; run < RUNS; run++) {
          let got;
          for (let attempt = 0; ; attempt++) {
            try { got = await startup(client, cpu, cold); break; } catch (e) {
              console.error(`retry ${client} cpu${cpu} cold=${cold} run${run}: ${String(e).split('\n')[0]}`);
              if (attempt >= 2) throw e;
              await sleep(2000);
            }
          }
          const { ctx, page, cdp, result } = got;
          if (!cold && run === 0 && ONLY.includes('input')) Object.assign(result, { input: await input(client, page, cdp) });
          if (client === 'roxy' && !cold && run === 0 && ONLY.includes('roxy-extras')) {
            try { result.extras = await roxyExtras(page); } catch (e) { result.extras = { error: String(e).slice(0, 200) }; }
          }
          await ctx.close();
          results.push({ net: NET, run, ...result });
          console.log(JSON.stringify(results.at(-1)));
          fs.writeFileSync(OUT, JSON.stringify(results, null, 1));
        }
      }
    }
  }
})();

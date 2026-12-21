// server-ui: Roxy PWA offline shell. The app itself (code, fonts, icons,
// CanvasKit) comes from cache when the network is gone, so with Tailscale off
// Roxy still opens and shows its own "can't reach the server" state instead
// of the browser's error page. Media-server (/jf) and UI-server (/ui) calls
// are never cached: they fail fast and the app handles that.
const CACHE = 'roxy-shell-v3';
const API = /\/(jf|ui)(\/|$)/;
// Only app files are cached: a path ending in "/" or a file extension. Server
// probes the app makes against this origin (/System/Info/Public and friends)
// must never answer from cache, or offline would look like a live server.
const isShell = (url) => url.origin === location.origin && !API.test(url.pathname) &&
  (url.pathname.endsWith('/') || /\.[a-z0-9]+$/i.test(url.pathname));
// The database worker and its wasm are loaded from inside a worker, so the
// page never sees them: precache them with the core files.
const PRECACHE = ['./', 'flutter_bootstrap.js', 'main.dart.js', 'manifest.json', 'config.json',
  'drift_worker.js', 'sqlite3.wasm', 'canvaskit/canvaskit.js', 'canvaskit/canvaskit.wasm',
  'canvaskit/chromium/canvaskit.js', 'canvaskit/chromium/canvaskit.wasm',
  'assets/FontManifest.json', 'assets/AssetManifest.bin.json'];
// Fresh code when online, cached code when not.
const FRESH_FIRST = /(\/|index\.html|flutter_bootstrap\.js|main\.dart\.js|version\.json|manifest\.json|config\.json)$/;

self.addEventListener('install', (e) => {
  self.skipWaiting();
  e.waitUntil(caches.open(CACHE).then((c) => Promise.all(PRECACHE.map((u) => c.add(u).catch(() => {})))));
});

self.addEventListener('activate', (e) => {
  e.waitUntil((async () => {
    for (const k of await caches.keys()) if (k !== CACHE) await caches.delete(k);
    await self.clients.claim();
  })());
});

function timeout(ms) { return new Promise((_, rej) => setTimeout(() => rej(new Error('timeout')), ms)); }

async function freshFirst(req, event) {
  const cache = await caches.open(CACHE);
  // The download keeps going and lands in the cache even when the timeout
  // answers first from the old copy, so a slow link (a TV box pulling the
  // multi-megabyte main.dart.js) gets the new build on the next open
  // instead of staying on the old one forever.
  let saved = Promise.resolve();
  const network = fetch(req).then((res) => {
    if (res.ok) saved = cache.put(req, res.clone()).catch(() => {});
    return res;
  });
  if (event) event.waitUntil(network.then(() => saved, () => {}));
  try {
    return await Promise.race([network, timeout(3000)]);
  } catch (_) {
    const hit = await cache.match(req, { ignoreSearch: true }) ||
      (req.mode === 'navigate' ? await cache.match('./') : undefined);
    if (hit) return hit;
    throw _;
  }
}

async function cacheFirst(req) {
  const cache = await caches.open(CACHE);
  const hit = await cache.match(req);
  const update = fetch(req).then((res) => { if (res.ok) cache.put(req, res.clone()); return res; });
  if (hit) { update.catch(() => {}); return hit; }
  return update;
}

// The page sends the files it loaded (the first visit loads before this
// worker controls it), so the whole app is cached, not just what came after.
self.addEventListener('message', (e) => {
  const urls = e.data && e.data.roxyCache;
  if (!Array.isArray(urls)) return;
  e.waitUntil((async () => {
    const cache = await caches.open(CACHE);
    for (const u of urls) {
      try {
        const url = new URL(u, location.href);
        if (!isShell(url)) continue;
        if (await cache.match(url.href)) continue;
        const res = await fetch(url.href);
        if (res.ok) await cache.put(url.href, res);
      } catch (_) {}
    }
  })());
});

self.addEventListener('fetch', (e) => {
  const req = e.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);
  if (!isShell(url)) return;
  e.respondWith(req.mode === 'navigate' || FRESH_FIRST.test(url.pathname) ? freshFirst(req, e) : cacheFirst(req));
});

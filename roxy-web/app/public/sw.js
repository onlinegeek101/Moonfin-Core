// App shell. The page (HTML) is network-first with a short timeout, so a new
// build is picked up at once and the page never points at scripts that are
// no longer on the server; offline or on a slow link it falls back to the
// cached copy. Hashed build files (assets/) never change, so they are
// cache-first. Artwork: cache first, trimmed.
const SHELL = 'roxy-shell-v2';
const ART = 'roxy-art-v1';
const ART_MAX = 600;
const PAGE_TIMEOUT_MS = 1500;

self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (e) => e.waitUntil((async () => {
  for (const k of await caches.keys()) if (k.startsWith('roxy-shell-') && k !== SHELL) await caches.delete(k);
  await self.clients.claim();
})()));

async function trim(cache) {
  const keys = await cache.keys();
  for (let i = 0; i < keys.length - ART_MAX; i++) await cache.delete(keys[i]);
}

async function cacheFirst(cacheName, req, after) {
  const c = await caches.open(cacheName);
  const hit = await c.match(req);
  if (hit) return hit;
  const res = await fetch(req);
  if (res.ok) { c.put(req, res.clone()); after?.(c); }
  return res;
}

async function networkFirst(req, key) {
  const c = await caches.open(SHELL);
  const net = fetch(req).then((res) => { if (res.ok) c.put(key, res.clone()); return res; });
  const timeout = new Promise((r) => setTimeout(r, PAGE_TIMEOUT_MS, null));
  try {
    const first = await Promise.race([net, timeout]);
    if (first) return first;
  } catch {}
  return (await c.match(key)) ?? net;
}

self.addEventListener('fetch', (e) => {
  const req = e.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);
  if (/\/Images\/(Primary|Backdrop|Thumb|Logo)/i.test(url.pathname)) {
    e.respondWith(cacheFirst(ART, req, trim));
    return;
  }
  const scope = new URL(self.registration.scope);
  if (url.origin !== scope.origin || !url.pathname.startsWith(scope.pathname)) return;
  if (url.pathname.includes('/assets/')) {
    e.respondWith(cacheFirst(SHELL, req));
  } else if (req.mode === 'navigate' || url.pathname.endsWith('.html') || url.pathname.endsWith('/')) {
    // One cache entry per page, whatever the query string.
    e.respondWith(networkFirst(req, url.origin + url.pathname));
  }
  // layout.json and everything else: straight to the network.
});

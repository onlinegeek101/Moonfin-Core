// App shell: stale-while-revalidate, so the app starts from cache instantly
// and picks up a new build on the next load. Artwork: cache first, trimmed.
const SHELL = 'roxy-shell-v1';
const ART = 'roxy-art-v1';
const ART_MAX = 600;

self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (e) => e.waitUntil(self.clients.claim()));

async function trim(cache) {
  const keys = await cache.keys();
  for (let i = 0; i < keys.length - ART_MAX; i++) await cache.delete(keys[i]);
}

self.addEventListener('fetch', (e) => {
  const req = e.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);
  if (/\/Images\/(Primary|Backdrop|Thumb|Logo)/i.test(url.pathname)) {
    e.respondWith(caches.open(ART).then(async (c) => {
      const hit = await c.match(req);
      if (hit) return hit;
      const res = await fetch(req);
      if (res.ok) { c.put(req, res.clone()); trim(c); }
      return res;
    }));
    return;
  }
  const scope = new URL(self.registration.scope);
  if (url.origin === scope.origin && url.pathname.startsWith(scope.pathname) && !url.pathname.endsWith('layout.json')) {
    e.respondWith(caches.open(SHELL).then(async (c) => {
      const hit = await c.match(req, { ignoreSearch: url.pathname.endsWith('/') });
      const net = fetch(req).then((res) => { if (res.ok) c.put(req, res.clone()); return res; });
      return hit ?? net;
    }));
  }
});

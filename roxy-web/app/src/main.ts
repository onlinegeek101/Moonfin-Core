import './styles.css';
import './tvfit';
import { Api, type Session } from './api';
import { host, onHostEvent } from './host';
import { FocusEngine, isTv, keyOf, type Key } from './nav';
import { mark } from './perf';
import { loginView } from './views/login';
import { homeView } from './views/home';

mark('roxy-js');

export interface View {
  el: HTMLElement;
  engine?: FocusEngine;
  /** Return true when the view used the key. */
  onKey?: (key: Key, e: KeyboardEvent) => boolean;
  onShow?: () => void;
  onHide?: () => void;
  destroy?: () => void;
  keep?: boolean;
}

export interface Layout {
  theme?: { accent?: string; background?: string; cardRadius?: number; posterHeight?: number; focusScale?: number; focusRing?: number };
  hero?: { source: string; library?: string; count?: number };
  rows: { type: string; title?: string; library?: string; shape?: string; params?: Record<string, string> }[];
}

export const app = {
  api: null as Api | null,
  layout: { rows: [] } as Layout,
  stack: [] as View[],
  posterH: 300,
};

const root = document.getElementById('app')!;
if (isTv) document.body.classList.add('tv');

export function push(view: View, replace = false) {
  const top = app.stack.at(-1);
  if (replace && top) {
    app.stack.pop();
    top.onHide?.();
    top.el.remove();
    top.destroy?.();
  } else if (top) {
    top.onHide?.();
    top.el.hidden = true;
  }
  app.stack.push(view);
  if (!view.el.isConnected) root.appendChild(view.el);
  document.getElementById('boot')?.remove();
  view.el.hidden = false;
  view.onShow?.();
  if (!replace) history.pushState({ depth: app.stack.length }, '');
}

/** Returns false when there is nothing to go back to. */
export function pop(fromHistory = false): boolean {
  if (app.stack.length <= 1) return false;
  const top = app.stack.pop()!;
  top.onHide?.();
  top.el.remove();
  top.destroy?.();
  const under = app.stack.at(-1)!;
  under.el.hidden = false;
  under.onShow?.();
  if (!fromHistory) history.back();
  return true;
}

window.addEventListener('popstate', () => {
  // Browser or phone Back: drop views until the stack matches history.
  const depth = (history.state?.depth as number | undefined) ?? 1;
  while (app.stack.length > Math.max(1, depth)) if (!pop(true)) break;
});

document.addEventListener('keydown', (e) => {
  const key = keyOf(e);
  if (!key) return;
  const view = app.stack.at(-1);
  if (!view) return;
  const t = e.target as HTMLElement;
  const typing = t?.tagName === 'INPUT' && !['up', 'down', 'back'].includes(key);
  if (typing) return;
  if (view.onKey?.(key, e)) { e.preventDefault(); return; }
  if (key === 'back') {
    if (pop()) e.preventDefault();
    return;
  }
  if (view.engine?.move(key)) e.preventDefault();
});

if (host) {
  host.onBack = () => pop();
  onHostEvent((d) => {
    if (d?.type === 'playbackEnded' || d?.type === 'resumed') {
      app.api?.invalidate('/Items/Resume');
      app.api?.invalidate('/NextUp');
      app.stack.at(-1)?.onShow?.();
    }
  });
}

function deviceId() {
  let id = localStorage.getItem('roxy.device');
  if (!id) {
    id = crypto.getRandomValues(new Uint32Array(4)).join('-');
    localStorage.setItem('roxy.device', id);
  }
  return id;
}

function savedSession(): Session | null {
  if (host?.accessToken && host.userId) {
    return { serverUrl: host.serverUrl, token: host.accessToken, userId: host.userId, deviceId: host.deviceId };
  }
  try {
    const s = JSON.parse(localStorage.getItem('roxy.session') ?? 'null');
    if (s?.token) return s;
  } catch {}
  return null;
}

export function signedIn(s: Session) {
  localStorage.setItem('roxy.session', JSON.stringify(s));
  app.api = new Api(s);
  push(homeView(), true);
}

/** Server unreachable: one clear full-screen message with Try again, instead
 * of half-empty rows (audit row 28). Back still leaves the app. */
export function offline() {
  if (document.querySelector('.offline')) return;
  const el = document.createElement('div');
  el.className = 'offline';
  el.innerHTML = `<h1>Can't reach your server</h1><p>Check that it's on, then try again.</p>`;
  const btn = document.createElement('button');
  btn.className = 'btn primary focused';
  btn.textContent = 'Try again';
  btn.onclick = () => location.reload();
  el.appendChild(btn);
  document.body.appendChild(el);
  document.addEventListener('keydown', (e) => {
    if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); e.stopImmediatePropagation(); location.reload(); }
  }, { capture: true });
}

export function signOut() {
  localStorage.removeItem('roxy.session');
  location.reload();
}

async function loadLayout() {
  // Use the layout from last time right away and refresh it for next launch,
  // so startup never waits on this round trip once the app has run before.
  const fresh = fetch('layout.json', { cache: 'no-cache' }).then(async (r) => {
    if (!r.ok) return null;
    const text = await r.text();
    try { localStorage.setItem('roxy.layout', text); } catch {}
    return JSON.parse(text);
  }).catch(() => null);
  const saved = localStorage.getItem('roxy.layout');
  try { app.layout = saved ? JSON.parse(saved) : (await fresh) ?? app.layout; } catch { app.layout = (await fresh) ?? app.layout; }
  const t = app.layout.theme ?? {};
  const s = document.documentElement.style;
  if (t.accent) s.setProperty('--accent', t.accent);
  if (t.background) s.setProperty('--bg', t.background);
  if (t.cardRadius != null) s.setProperty('--radius', `${t.cardRadius}px`);
  if (t.focusScale) s.setProperty('--focus-scale', String(t.focusScale));
  if (t.focusRing != null) s.setProperty('--ring', `${t.focusRing}px`);
  const small = matchMedia('(max-width: 900px)').matches;
  app.posterH = small ? 190 : t.posterHeight ?? 300;
  s.setProperty('--poster-h', `${app.posterH}px`);
}

async function boot() {
  // The layout and the session are independent; the home view starts its
  // API calls while the layout is still arriving only if we had it cached,
  // so keep this one round trip short.
  await loadLayout();
  const s = savedSession();
  history.replaceState({ depth: 1 }, '');
  if (s) {
    app.api = new Api({ ...s, deviceId: s.deviceId || deviceId() });
    push(homeView(), true);
  } else {
    push(loginView(deviceId()), true);
  }
  host?.post({ type: 'ready' });
}

boot();

// Offline app shell and image cache. Service workers need a secure context
// (https, or localhost).
if ('serviceWorker' in navigator && window.isSecureContext && !new URLSearchParams(location.search).has('nosw')) {
  navigator.serviceWorker.register('sw.js').catch(() => {});
}

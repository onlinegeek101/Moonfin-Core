import { isTv } from './nav';

/**
 * TV layouts are sized for a 1920 CSS px wide screen. Android TV WebViews
 * often report half that (1920x1080 panel at device pixel ratio 2), which
 * makes everything render twice too big. Ask for a 1920 px layout viewport
 * (honoured when the WebView uses a wide viewport, the default in the app),
 * and if the page is still narrower, scale the whole page down to fit.
 */
export function fitTv() {
  if (!isTv) return;
  const want = 1920;
  if (innerWidth >= want * 0.95) return;
  const meta = document.querySelector('meta[name=viewport]');
  meta?.setAttribute('content', `width=${want}, viewport-fit=cover`);
  requestAnimationFrame(() => {
    if (innerWidth < want * 0.95) {
      document.documentElement.style.zoom = String(innerWidth / want);
    }
  });
}

fitTv();

/**
 * Key timing trace for device benches: with ?trace=1 (or localStorage
 * roxy.trace=1) every key logs when the page got it and when the next frame
 * after handling it was painted. WebView console lines land in logcat.
 */
if (new URLSearchParams(location.search).has('trace') || localStorage.getItem('roxy.trace') === '1') {
  addEventListener('keydown', (e) => {
    const t0 = performance.now();
    const ts = Date.now();
    requestAnimationFrame(() => requestAnimationFrame(() => {
      console.log(`ROXYKEY ${e.key} epoch=${ts} paint_ms=${(performance.now() - t0).toFixed(1)} lag_from_event_ms=${(t0 - e.timeStamp).toFixed(1)}`);
    }));
  }, true);
}

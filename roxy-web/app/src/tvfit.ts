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

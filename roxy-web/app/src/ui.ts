import type { Api, Item } from './api';

export function h<K extends keyof HTMLElementTagNameMap>(tag: K, cls?: string, text?: string): HTMLElementTagNameMap[K] {
  const el = document.createElement(tag);
  if (cls) el.className = cls;
  if (text) el.textContent = text;
  return el;
}

export type Shape = 'poster' | 'landscape' | 'square';

const dpr = Math.min(window.devicePixelRatio || 1, 2);

/** Loads an <img> without blocking: decode off the main thread, fade in. */
export function setImage(img: HTMLImageElement, src: string | null) {
  if (!src) return;
  img.decoding = 'async';
  img.loading = 'lazy';
  img.onload = () => img.classList.add('ready');
  img.src = src;
}

export function subtitle(item: Item): string {
  if (item.Type === 'Episode') return `${item.SeriesName ?? ''} · S${item.ParentIndexNumber ?? 0}:E${item.IndexNumber ?? 0}`;
  if (item.Type === 'Series') return item.ProductionYear ? `${item.ProductionYear} · Series` : 'Series';
  return item.ProductionYear ? String(item.ProductionYear) : '';
}

export function card(api: Api, item: Item, shape: Shape, posterH: number): HTMLButtonElement {
  const el = h('button', `card ${shape}`);
  el.dataset.id = item.Id;
  el.tabIndex = -1;
  const art = h('div', 'art');
  const img = h('img');
  img.alt = '';
  const px = Math.round((shape === 'poster' ? posterH : posterH * 0.62 * 1.78) * dpr);
  const kind = shape === 'landscape' ? 'Backdrop' : 'Primary';
  setImage(img, api.image(item, kind, px) ?? api.image(item, 'Primary', px));
  art.appendChild(img);
  const pct = item.UserData?.PlayedPercentage;
  if (pct && pct > 0 && pct < 100) {
    const bar = h('div', 'bar');
    const fill = h('i');
    fill.style.width = `${pct}%`;
    bar.appendChild(fill);
    art.appendChild(bar);
  }
  // Focus lift: a pre-drawn shadow layer and a sheen that only fade in, so
  // focusing a card is compositor work (no repaint) on a TV's GPU.
  art.appendChild(h('div', 'sheen'));
  el.appendChild(h('div', 'glow'));
  el.appendChild(art);
  el.appendChild(h('div', 'label', item.Type === 'Episode' ? item.SeriesName ?? item.Name : item.Name));
  const sub = item.Type === 'Episode' ? `S${item.ParentIndexNumber}:E${item.IndexNumber} · ${item.Name}` : subtitle(item);
  if (sub) el.appendChild(h('div', 'sub', sub));
  return el;
}

export function fmtTime(s: number) {
  if (!isFinite(s) || s < 0) s = 0;
  const hh = Math.floor(s / 3600), mm = Math.floor((s % 3600) / 60), ss = Math.floor(s % 60);
  return (hh ? `${hh}:${String(mm).padStart(2, '0')}` : `${mm}`) + `:${String(ss).padStart(2, '0')}`;
}

export function toast(text: string) {
  const t = h('div', 'toast', text);
  document.body.appendChild(t);
  setTimeout(() => t.remove(), 2600);
}

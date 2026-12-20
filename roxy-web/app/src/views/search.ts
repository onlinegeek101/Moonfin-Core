import type { Item } from '../api';
import { app, push, type View } from '../main';
import { FocusEngine, isTv, type Zone } from '../nav';
import { card, h } from '../ui';
import { detailView } from './detail';

const KEYS = 'abcdefghijklmnopqrstuvwxyz1234567890'.split('');

export function searchView(): View {
  const api = app.api!;
  const el = h('div', 'view search');
  const panel = h('div', 'panel');
  const left = h('div');
  const input = h('input');
  input.placeholder = 'Search movies and shows';
  input.autocomplete = 'off';
  input.enterKeyHint = 'search';
  const status = h('div', 'status');
  const kbd = h('div', 'kbd');
  const keyBtns: HTMLButtonElement[] = [];
  const addKey = (label: string, fn: () => void, wide = false) => {
    const b = h('button', wide ? 'wide' : '', label);
    b.tabIndex = -1;
    b.onclick = fn;
    kbd.appendChild(b);
    keyBtns.push(b);
  };
  KEYS.forEach((k) => addKey(k, () => type(input.value + k)));
  addKey('space', () => type(input.value + ' '), true);
  addKey('⌫', () => type(input.value.slice(0, -1)), true);
  addKey('clear', () => type(''), true);
  left.append(input, status, kbd);
  const grid = h('div', 'grid');
  panel.append(left, grid);
  el.appendChild(panel);

  const engine = new FocusEngine(el);
  let results: Item[] = [];
  const kbdZone: Zone = { el: kbd, kind: 'grid', cols: () => 7, items: () => keyBtns };
  const gridZone: Zone = {
    el: grid, kind: 'grid', items: () => grid.children as unknown as ArrayLike<HTMLElement>,
    cols: () => Math.max(1, Math.round(grid.clientWidth / ((grid.firstElementChild as HTMLElement)?.offsetWidth + 18 || 220))),
    onEnter: (i) => push(detailView(results[i])),
    reveal: (_i, cardEl) => cardEl.scrollIntoView({ block: 'nearest' }),
  };
  engine.set(isTv ? [kbdZone, gridZone] : [gridZone]);

  let ctrl: AbortController | null = null;
  let timer = 0;
  let seq = 0;
  const cache = new Map<string, Item[]>();

  function render(items: Item[], term: string, final: boolean) {
    results = items;
    const frag = document.createDocumentFragment();
    items.forEach((it, i) => {
      const c = card(api, it, 'poster', app.posterH);
      c.onclick = () => { gridZone.index = i; push(detailView(it)); };
      frag.appendChild(c);
    });
    grid.replaceChildren(frag);
    gridZone.index = 0;
    status.textContent = term ? (final ? `${items.length} results` : 'Searching…') : '';
    window.dispatchEvent(new CustomEvent('roxy:search-rendered', { detail: { term, final, n: items.length, t: performance.now() } }));
  }

  function type(value: string) {
    input.value = value;
    onInput();
  }

  function onInput() {
    const term = input.value.trim().toLowerCase();
    clearTimeout(timer);
    ctrl?.abort();
    if (!term) { render([], '', true); return; }
    // Instant feedback: narrow what we already have before the server answers.
    const hit = cache.get(term);
    if (hit) { render(hit, term, true); return; }
    const narrowed = results.filter((r) => r.Name.toLowerCase().includes(term));
    if (narrowed.length) render(narrowed, term, false);
    const my = ++seq;
    timer = window.setTimeout(async () => {
      ctrl = new AbortController();
      try {
        const items = await api.search(term, ctrl.signal);
        cache.set(term, items);
        if (my === seq) render(items, term, true);
      } catch (e) {
        if ((e as Error).name !== 'AbortError' && my === seq) status.textContent = 'Search failed';
      }
    }, 140);
  }
  input.addEventListener('input', onInput);

  return {
    el, engine,
    onShow() {
      if (isTv) engine.focusZone(0);
      else input.focus();
    },
    onKey(key) {
      if (document.activeElement === input && key === 'down') { input.blur(); engine.focusZone(0); return true; }
      return false;
    },
    destroy() { ctrl?.abort(); clearTimeout(timer); },
  };
}

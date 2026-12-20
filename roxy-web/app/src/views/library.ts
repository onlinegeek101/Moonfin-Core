import type { Item } from '../api';
import { app, push, type View } from '../main';
import { isTv, type Key } from '../nav';
import { mark } from '../perf';
import { card, h } from '../ui';
import { detailView } from './detail';

const PAGE = 120;

/** A whole library as a virtualized grid: only the cards near the viewport
 * exist in the DOM, and pages load from the server as they come into view. */
export function libraryView(view: Item): View {
  const api = app.api!;
  const el = h('div', 'view library');
  const scroller = h('div', 'scroller');
  const title = h('h2', '', view.Name);
  title.style.cssText = 'position:absolute;top:24px;left:var(--pad);margin:0;font-size:30px';
  const wrap = h('div', 'gridwrap');
  scroller.appendChild(wrap);
  el.append(scroller, title);

  const types = view.CollectionType === 'tvshows' ? 'Series' : view.CollectionType === 'movies' ? 'Movie' : undefined;
  const items: (Item | undefined)[] = [];
  let total = 0;
  const pages = new Map<number, Promise<void>>();
  const live = new Map<number, HTMLElement>();
  let focus = 0;
  let cols = 1, cardW = 200, rowH = 360, gap = 22;
  let offsetY = 0; // TV mode scrolls by transform

  function measure() {
    const cs = getComputedStyle(document.documentElement);
    const posterH = parseFloat(cs.getPropertyValue('--poster-h')) || app.posterH;
    gap = parseFloat(cs.getPropertyValue('--gap')) || 18;
    cardW = posterH * 2 / 3;
    rowH = posterH + 70;
    cols = Math.max(1, Math.floor((wrap.clientWidth + gap) / (cardW + gap)));
    wrap.style.height = `${Math.ceil(total / cols) * rowH}px`;
  }

  function loadPage(p: number) {
    if (pages.has(p)) return pages.get(p)!;
    const pr = api.items({ ParentId: view.Id, IncludeItemTypes: types, SortBy: 'SortName', SortOrder: 'Ascending', StartIndex: p * PAGE, Limit: PAGE, Fields: 'PrimaryImageAspectRatio' })
      .then((r) => {
        total = r.TotalRecordCount;
        r.Items.forEach((it, i) => (items[p * PAGE + i] = it));
        measure();
        draw();
      });
    pages.set(p, pr);
    return pr;
  }

  function draw() {
    const top = isTv ? offsetY : scroller.scrollTop - wrap.offsetTop;
    const first = Math.max(0, Math.floor(top / rowH) - 2) * cols;
    const last = Math.min(total, (Math.ceil((top + window.innerHeight) / rowH) + 2) * cols);
    for (const [i, c] of live) if (i < first || i >= last) { c.remove(); live.delete(i); }
    const frag = document.createDocumentFragment();
    for (let i = first; i < last; i++) {
      if (live.has(i)) continue;
      const it = items[i];
      if (!it) { loadPage(Math.floor(i / PAGE)); continue; }
      const c = card(api, it, 'poster', app.posterH);
      c.style.transform = `translate(${(i % cols) * (cardW + gap)}px, ${Math.floor(i / cols) * rowH}px)`;
      c.onclick = () => push(detailView(it));
      if (i === focus && isTv) c.classList.add('focused');
      live.set(i, c);
      frag.appendChild(c);
    }
    wrap.appendChild(frag);
    mark('library-drawn');
  }

  function setFocus(i: number) {
    i = Math.max(0, Math.min(total - 1, i));
    live.get(focus)?.classList.remove('focused');
    focus = i;
    const rowTop = Math.floor(i / cols) * rowH;
    if (isTv) {
      offsetY = Math.max(0, rowTop - rowH * 0.6);
      wrap.style.transform = `translate3d(0,${-offsetY}px,0)`;
      wrap.style.transition = 'transform 200ms cubic-bezier(.2,.8,.2,1)';
    } else {
      const y = wrap.offsetTop + rowTop;
      if (y < scroller.scrollTop || y + rowH > scroller.scrollTop + scroller.clientHeight) scroller.scrollTo({ top: y - rowH });
    }
    draw();
    live.get(focus)?.classList.add('focused');
  }

  let raf = 0;
  scroller.addEventListener('scroll', () => { if (!raf) raf = requestAnimationFrame(() => { raf = 0; draw(); }); }, { passive: true });
  const ro = new ResizeObserver(() => { measure(); draw(); });
  ro.observe(wrap);
  loadPage(0).then(() => setFocus(0));

  return {
    el,
    onKey(key: Key) {
      const moves: Partial<Record<Key, number>> = { left: -1, right: 1, up: -cols, down: cols };
      if (key in moves) {
        if (key === 'left' && focus % cols === 0) return true;
        setFocus(focus + moves[key]!);
        return true;
      }
      if (key === 'enter' && items[focus]) { push(detailView(items[focus]!)); return true; }
      return false;
    },
    destroy() { ro.disconnect(); },
  };
}

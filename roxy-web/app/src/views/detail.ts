import type { Item } from '../api';
import { seconds } from '../api';
import { app, push, type View } from '../main';
import { FocusEngine, type Zone } from '../nav';
import { mark } from '../perf';
import { card, fmtTime, h } from '../ui';
import { play } from './player';

export function detailView(seed: Item): View {
  const api = app.api!;
  mark('detail-open');
  const el = h('div', 'view detail');
  const scroller = h('div', 'scroller');
  const track = h('div', 'track-v');
  scroller.appendChild(track);
  const bd = h('img', 'backdrop');
  bd.alt = '';
  const shade = h('div', 'shade');
  el.append(bd, shade, scroller);
  const engine = new FocusEngine(el, track, scroller);

  const body = h('div', 'body');
  const title = h('h1');
  const facts = h('div', 'facts');
  const overview = h('div', 'overview');
  const actions = h('div', 'actions');
  body.append(title, facts, overview, actions);
  track.appendChild(body);
  const actionBtns: HTMLButtonElement[] = [];
  engine.set([{ el: body, items: () => actionBtns }]);

  function render(item: Item) {
    title.textContent = item.Type === 'Episode' ? `${item.SeriesName} · ${item.Name}` : item.Name;
    const mins = item.RunTimeTicks ? Math.round(seconds(item.RunTimeTicks) / 60) : 0;
    const runtime = mins ? (mins >= 60 ? `${Math.floor(mins / 60)} h ${mins % 60} min` : `${mins} min`) : '';
    // Ratings sit inline in the metadata line; the age rating is an
    // outlined badge (audit rows 7 and 8).
    facts.replaceChildren(...[
      item.ProductionYear && h('span', '', String(item.ProductionYear)),
      item.OfficialRating && h('span', 'badge', item.OfficialRating),
      runtime && h('span', '', runtime),
      item.CommunityRating && h('span', '', `★ ${item.CommunityRating.toFixed(1)}`),
      item.Genres?.length && h('span', '', item.Genres.slice(0, 3).join(', ')),
    ].filter(Boolean) as HTMLElement[]);
    overview.textContent = item.Overview ?? '';
    const src = api.image(item, 'Backdrop', Math.round(window.innerWidth * Math.min(devicePixelRatio, 2)));
    if (src && bd.src !== src) {
      bd.decoding = 'async';
      bd.onload = () => { bd.classList.add('ready'); mark('detail-backdrop'); };
      bd.src = src;
    }
  }

  function button(label: string, fn: () => void, primary = false) {
    const b = h('button', primary ? 'btn primary' : 'btn', label);
    b.tabIndex = -1;
    b.onclick = fn;
    actions.appendChild(b);
    actionBtns.push(b);
    return b;
  }

  render(seed);

  async function load() {
    const item = await api.item(seed.Id);
    render(item);
    actions.replaceChildren();
    actionBtns.length = 0;
    const pos = item.UserData?.PlaybackPositionTicks ?? 0;
    if (item.Type === 'Series') {
      await series(item);
    } else {
      if (pos > 0) {
        button(`▶ Resume ${fmtTime(seconds(pos))}`, () => play(item, pos), true);
        button('Start over', () => play(item, 0));
      } else {
        button('▶ Play', () => play(item, 0), true);
      }
    }
    engine.focusZone(0);
    mark('detail-ready');
  }

  async function series(item: Item) {
    const seasons = await api.seasons(item.Id);
    const seasonBar = h('div', 'seasons');
    const seasonBtns: HTMLButtonElement[] = [];
    const epRow = h('section', 'row');
    const strip = h('div', 'strip');
    const lane = h('div', 'lane');
    strip.appendChild(lane);
    epRow.append(h('h2', '', 'Episodes'), strip);
    track.append(seasonBar, epRow);
    let eps: Item[] = [];
    const epZone: Zone = { el: epRow, items: () => lane.children as unknown as ArrayLike<HTMLElement>, onEnter: (i) => push(detailView(eps[i])) };
    const seasonZone: Zone = { el: seasonBar, items: () => seasonBtns };
    engine.add(seasonZone);
    engine.add(epZone);
    async function showSeason(s: Item) {
      eps = await api.episodes(item.Id, s.Id);
      const frag = document.createDocumentFragment();
      eps.forEach((e, i) => {
        const c = card(api, e, 'landscape', app.posterH);
        c.onclick = () => { epZone.index = i; push(detailView(e)); };
        frag.appendChild(c);
      });
      lane.replaceChildren(frag);
      lane.style.transform = '';
      epZone.index = 0;
    }
    seasons.forEach((s) => {
      const b = h('button', 'btn', s.Name);
      b.tabIndex = -1;
      b.onclick = () => showSeason(s);
      seasonBar.appendChild(b);
      seasonBtns.push(b);
    });
    seasonZone.onFocus = (i) => showSeason(seasons[i]);
    if (seasons[0]) await showSeason(seasons[0]);
    const next = await api.nextUp(1).catch(() => [] as Item[]);
    const up = next.find((e) => e.SeriesId === item.Id) ?? eps[0];
    if (up) button(`▶ Play S${up.ParentIndexNumber}:E${up.IndexNumber}`, () => play(up, up.UserData?.PlaybackPositionTicks ?? 0), true);
  }

  load().catch((e) => { overview.textContent = `Could not load: ${e.message}`; });
  return { el, engine };
}

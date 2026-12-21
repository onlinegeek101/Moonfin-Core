import type { Item } from '../api';
import { app, offline, push, type View } from '../main';
import { FocusEngine, isTv, type Zone } from '../nav';
import { count, mark } from '../perf';
import { card, h, type Shape } from '../ui';
import { detailView } from './detail';
import { libraryView } from './library';
import { searchView } from './search';
import { play } from './player';
import { host } from '../host';

const ROW_LIMIT = 24;

export function homeView(): View {
  const api = app.api!;
  const el = h('div', 'view home');
  const scroller = h('div', 'scroller');
  const track = h('div', 'track-v');
  scroller.appendChild(track);
  el.appendChild(scroller);
  const engine = new FocusEngine(el, track, scroller);

  // Top bar
  const bar = h('div', 'topbar');
  bar.appendChild(h('div', 'logo', 'ROXY'));
  const navBtns: HTMLButtonElement[] = [];
  const addNav = (label: string, fn: () => void) => {
    const b = h('button', 'btn', label);
    b.tabIndex = -1;
    b.onclick = fn;
    bar.appendChild(b);
    navBtns.push(b);
  };
  addNav('Search', () => push(searchView()));
  track.appendChild(bar);
  const barZone: Zone = { el: bar, items: () => navBtns };

  // Hero
  const hero = h('div', 'hero');
  const heroImg = h('img', 'bg');
  heroImg.alt = '';
  const heroMeta = h('div', 'meta');
  const heroTitle = h('h1');
  const heroText = h('p');
  const heroActions = h('div', 'actions');
  const playBtn = h('button', 'btn primary', '▶ Play');
  const infoBtn = h('button', 'btn', 'More info');
  playBtn.tabIndex = infoBtn.tabIndex = -1;
  heroActions.append(playBtn, infoBtn);
  heroActions.style.display = 'flex';
  heroActions.style.gap = '12px';
  heroMeta.append(heroTitle, heroText, heroActions);
  hero.append(heroImg, heroMeta);
  track.appendChild(hero);
  let heroItem: Item | null = null;
  const heroZone: Zone = { el: hero, items: () => (heroItem ? [playBtn, infoBtn] : []) };
  playBtn.onclick = () => heroItem && play(heroItem);
  infoBtn.onclick = () => heroItem && push(detailView(heroItem));

  let heroTimer = 0;
  let heroShown = '';
  function showHero(item: Item, delay = 0) {
    clearTimeout(heroTimer);
    heroTimer = window.setTimeout(() => {
      if (heroShown === item.Id) return;
      heroShown = item.Id;
      heroItem = item;
      // Text and art arrive together (audit row 19): the words wait for the
      // picture to decode, but never more than 700 ms.
      let shown = false;
      const showText = () => {
        if (shown || heroShown !== item.Id) return;
        shown = true;
        heroTitle.textContent = item.Type === 'Episode' ? item.SeriesName ?? item.Name : item.Name;
        heroText.textContent = item.Overview ?? '';
      };
      const src = api.image(item, 'Backdrop', Math.round(window.innerWidth * Math.min(devicePixelRatio, 2)));
      if (src && heroImg.src !== src) {
        heroImg.classList.remove('ready');
        heroImg.decoding = 'async';
        heroImg.onload = () => { heroImg.classList.add('ready'); showText(); mark('home-hero'); };
        heroImg.src = src;
        window.setTimeout(showText, 700);
      } else showText();
    }, delay);
  }

  engine.set([barZone, heroZone]);
  let userMoved = false;
  let prefetchTimer = 0;

  function addRow(title: string, shape: Shape): { fill: (items: Item[]) => void; zone: Zone; row: HTMLElement } {
    const row = h('section', 'row');
    row.appendChild(h('h2', '', title));
    const strip = h('div', 'strip');
    const lane = h('div', 'lane');
    strip.appendChild(lane);
    row.appendChild(strip);
    track.appendChild(row);
    let data: Item[] = [];
    const zone: Zone = {
      el: row,
      items: () => lane.children as unknown as ArrayLike<HTMLElement>,
      onFocus: (i) => {
        const item = data[i];
        if (!item) return;
        if (isTv) showHero(item, 350);
        clearTimeout(prefetchTimer);
        // Warm the detail call while the viewer lingers on a card.
        prefetchTimer = window.setTimeout(() => { if (item.Type !== 'CollectionFolder') api.item(item.Id).catch(() => {}); }, 250);
      },
      onEnter: (i) => open(data[i]),
    };
    engine.add(zone);
    return {
      row, zone,
      fill(items) {
        data = items;
        if (!items.length) { row.remove(); return; }
        if (!row.isConnected) track.appendChild(row);
        const frag = document.createDocumentFragment();
        items.forEach((it, i) => {
          const c = card(api, it, shape, app.posterH);
          c.onclick = () => { zone.index = i; open(it); };
          frag.appendChild(c);
        });
        lane.replaceChildren(frag);
        if ((zone.index ?? 0) >= items.length) zone.index = items.length - 1;
        count('cards', items.length);
        mark('home-first-row');
        if (!heroItem && items[0]) showHero(items[0]);
      },
    };
  }

  // First focus goes to the first row in layout order that has items, once
  // every row above it has answered, so the screen never jumps when a
  // faster row lower down arrives first.
  const rowSlots: { done: boolean; zone: Zone }[] = [];
  function settleFocus() {
    if (userMoved || engine.current) return;
    for (const slot of rowSlots) {
      if (!slot.done) return;
      if (slot.zone.items().length) {
        engine.focusZone(engine.zones.indexOf(slot.zone));
        mark('home-interactive');
        return;
      }
    }
  }

  function open(item: Item) {
    if (item.Type === 'CollectionFolder') push(libraryView(item));
    else push(detailView(item));
  }

  const SNAP = `roxy.home.${api.s.userId}`;
  let snap: { rows: Record<string, Item[]>; day?: string } = { rows: {} };
  try { snap = JSON.parse(localStorage.getItem(SNAP) ?? '') ?? snap; } catch {}
  snap.rows ??= {};
  const today = new Date().toDateString();
  const sameDay = snap.day === today;
  snap.day = today;
  let snapTimer = 0;
  const saveSnap = () => {
    clearTimeout(snapTimer);
    snapTimer = window.setTimeout(() => { try { localStorage.setItem(SNAP, JSON.stringify(snap)); } catch {} }, 1500);
  };
  const ids = (a: Item[]) => a.map((x) => x.Id + (x.UserData?.PlayedPercentage ?? '')).join(',');

  async function load() {
    mark('home-load');
    const viewsP = api.views();
    const byName = async (name?: string) => (await viewsP).find((v) => v.Name === name) ?? (await viewsP)[0];
    const heroCfg = app.layout.hero;
    if (heroCfg?.library) {
      byName(heroCfg.library).then((v) => v && api.latest(v.Id, heroCfg.count ?? 6)).then((items) => {
        if (items?.[0] && !heroShown) showHero(items[0]);
      }).catch(() => {});
    }
    for (const cfg of app.layout.rows) {
      const shape = (cfg.shape as Shape) ?? (cfg.type === 'libraries' ? 'landscape' : 'poster');
      const r = addRow(cfg.title ?? cfg.type, shape);
      let p: Promise<Item[]>;
      switch (cfg.type) {
        case 'resume': p = api.resume(ROW_LIMIT); break;
        case 'nextup': p = api.nextUp(ROW_LIMIT); break;
        case 'latest': p = byName(cfg.library).then((v) => (v ? api.latest(v.Id, ROW_LIMIT) : [])); break;
        case 'libraries': p = viewsP; break;
        case 'query': p = api.items({ Limit: ROW_LIMIT, EnableTotalRecordCount: false, ...cfg.params }).then((x) => x.Items); break;
        default: p = Promise.resolve([]);
      }
      const slot = rowSlots.length;
      rowSlots.push({ done: false, zone: r.zone });
      // Paint what this row showed last time right away, then swap in the
      // fresh answer only if it differs (like a native app's local cache).
      const key = `${cfg.type}|${cfg.title ?? ''}|${cfg.library ?? ''}`;
      const stale = snap.rows[key];
      if (stale?.length) { r.fill(stale); rowSlots[slot].done = true; settleFocus(); count('snapshotRows'); }
      // A shuffled row keeps one order for the day: a new shuffle on every
      // launch would repaint the row and throw away the cached artwork.
      const random = /Random/.test(String(cfg.params?.SortBy ?? ''));
      if (random && stale?.length && sameDay) { p = Promise.resolve(stale); }
      p.then((items) => {
        if (!stale || ids(stale) !== ids(items)) r.fill(items);
        snap.rows[key] = items;
        saveSnap();
      }, () => { if (!stale) r.fill([]); }).finally(() => { rowSlots[slot].done = true; settleFocus(); });
    }
    if (host) addNav('Settings', () => host!.post({ type: 'openSettings' }));
    else addNav('Sign out', () => import('../main').then((m) => m.signOut()));
    viewsP.then((vs) => {
      for (const v of vs) addNav(v.Name, () => push(libraryView(v)));
    }).catch(() => offline());
  }

  load();
  const onUserKey = () => { userMoved = true; };
  document.addEventListener('keydown', onUserKey, { once: true });

  return {
    el,
    engine,
    keep: true,
    onShow() {
      if (engine.current) engine.focusZone(engine.zi, engine.zones[engine.zi]?.index);
    },
    destroy() { clearTimeout(heroTimer); clearTimeout(prefetchTimer); },
  };
}


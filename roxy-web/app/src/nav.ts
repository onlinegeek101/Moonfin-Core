// Remote/keyboard focus engine. Structural, not geometric: a view is a list
// of zones stacked top to bottom, and each zone is a row or a grid. Moving
// focus never reads layout of anything but the target, so it stays cheap
// with thousands of cards on screen.

export type Key = 'up' | 'down' | 'left' | 'right' | 'enter' | 'back' | 'playpause' | 'ff' | 'rw' | 'menu';

export interface Zone {
  el: HTMLElement;
  items: () => ArrayLike<HTMLElement>;
  kind?: 'row' | 'grid';
  cols?: () => number;
  index?: number;
  onFocus?: (i: number, el: HTMLElement) => void;
  onEnter?: (i: number, el: HTMLElement) => void;
  /** Let the zone scroll itself (virtualized grids). */
  reveal?: (i: number, el: HTMLElement) => void;
}

export const isTv = (() => {
  const q = new URLSearchParams(location.search);
  if (q.has('tv')) return q.get('tv') !== '0';
  const host = (window as any).roxyHost;
  if (host?.platform === 'androidtv') return true;
  return /\b(TV|AFT\w*|SHIELD|BRAVIA|SmartTV|Tizen|Web0S|CrKey|GoogleTV)\b/i.test(navigator.userAgent);
})();

export function keyOf(e: KeyboardEvent): Key | null {
  switch (e.key) {
    case 'ArrowUp': return 'up';
    case 'ArrowDown': return 'down';
    case 'ArrowLeft': return 'left';
    case 'ArrowRight': return 'right';
    case 'Enter': case ' ': case 'Select': return 'enter';
    case 'Escape': case 'Backspace': case 'BrowserBack': case 'GoBack': return 'back';
    case 'MediaPlayPause': case 'MediaPlay': case 'MediaPause': return 'playpause';
    case 'MediaFastForward': return 'ff';
    case 'MediaRewind': return 'rw';
    case 'ContextMenu': return 'menu';
  }
  if (e.keyCode === 10009 || e.keyCode === 461) return 'back'; // Tizen, webOS
  return null;
}

export class FocusEngine {
  zones: Zone[] = [];
  zi = 0;
  current: HTMLElement | null = null;
  onZoneChange?: (zi: number, zone: Zone) => void;

  constructor(public root: HTMLElement, public vtrack?: HTMLElement, public vscroller?: HTMLElement) {}

  set(zones: Zone[]) {
    this.zones = zones;
    if (this.zi >= zones.length) this.zi = 0;
  }

  add(zone: Zone, at?: number) {
    if (at === undefined) this.zones.push(zone);
    else this.zones.splice(at, 0, zone);
  }

  focusZone(zi: number, i?: number) {
    const z = this.zones[zi];
    if (!z) return false;
    const items = z.items();
    if (!items.length) return false;
    const idx = Math.max(0, Math.min(i ?? z.index ?? 0, items.length - 1));
    this.apply(zi, idx);
    return true;
  }

  private apply(zi: number, idx: number) {
    const z = this.zones[zi];
    const el = z.items()[idx];
    if (!el) return;
    this.current?.classList.remove('focused');
    el.classList.add('focused');
    this.current = el;
    const zoneChanged = zi !== this.zi;
    this.zi = zi;
    z.index = idx;
    if (z.reveal) z.reveal(idx, el);
    else this.revealInRow(z, el);
    if (zoneChanged || !this.vtrackPositioned) this.revealZone(z);
    if (zoneChanged) this.onZoneChange?.(zi, z);
    z.onFocus?.(idx, el);
  }

  private vtrackPositioned = false;

  /** Keeps the focused card one card in from the row's left edge. */
  private revealInRow(z: Zone, el: HTMLElement) {
    if (z.kind === 'grid') return;
    const lane = el.parentElement as HTMLElement;
    const strip = lane.parentElement as HTMLElement;
    if (!isTv) {
      const left = el.offsetLeft - strip.clientWidth * 0.08;
      if (el.offsetLeft < strip.scrollLeft + 40 || el.offsetLeft + el.offsetWidth > strip.scrollLeft + strip.clientWidth - 40) {
        strip.scrollTo({ left: Math.max(0, left), behavior: 'smooth' });
      }
      return;
    }
    // A row that already fits (the top bar) never slides.
    if (lane.scrollWidth <= strip.clientWidth) { lane.style.transform = ''; return; }
    const prev = el.previousElementSibling as HTMLElement | null;
    const target = prev ? prev.offsetLeft - lane.offsetLeft + prev.offsetWidth * 0.55 : 0;
    const max = Math.max(0, lane.scrollWidth - strip.clientWidth + 120);
    const x = Math.min(Math.max(0, el === lane.firstElementChild ? 0 : target), max);
    lane.style.transform = `translate3d(${-x}px,0,0)`;
  }

  /** Scrolls the view so the focused zone sits near the top third. */
  private revealZone(z: Zone) {
    this.vtrackPositioned = true;
    if (!this.vtrack) return;
    const top = z.el.offsetTop;
    if (isTv) {
      // Rows near the top keep the hero in view; further down, the focused
      // row sits a third of the way down the screen.
      const y = top < window.innerHeight * 0.75 ? 0 : Math.max(0, top - window.innerHeight * 0.3);
      this.vtrack.style.transform = `translate3d(0,${-y}px,0)`;
    } else if (this.vscroller) {
      const s = this.vscroller;
      if (top < s.scrollTop + 60 || top + z.el.offsetHeight > s.scrollTop + s.clientHeight - 40) {
        s.scrollTo({ top: Math.max(0, top - s.clientHeight * 0.25), behavior: 'smooth' });
      }
    }
  }

  move(key: Key): boolean {
    const z = this.zones[this.zi];
    if (!z) return false;
    const items = z.items();
    const i = z.index ?? 0;
    const cols = z.kind === 'grid' ? Math.max(1, z.cols?.() ?? 1) : 0;
    if (key === 'left' || key === 'right') {
      const d = key === 'left' ? -1 : 1;
      if (cols && ((d < 0 && i % cols === 0) || (d > 0 && (i % cols === cols - 1 || i === items.length - 1)))) return false;
      const n = i + d;
      if (n < 0 || n >= items.length) return false;
      this.apply(this.zi, n);
      return true;
    }
    if (key === 'up' || key === 'down') {
      const d = key === 'up' ? -1 : 1;
      if (cols) {
        const n = i + d * cols;
        if (n >= 0 && n < items.length) { this.apply(this.zi, n); return true; }
        if (d > 0 && Math.floor(i / cols) < Math.floor((items.length - 1) / cols)) { this.apply(this.zi, items.length - 1); return true; }
      }
      // Next non-empty zone; keep that zone's own remembered position.
      for (let zi = this.zi + d; zi >= 0 && zi < this.zones.length; zi += d) {
        if (this.zones[zi].items().length) return this.focusZone(zi);
      }
      return false;
    }
    if (key === 'enter' && this.current) {
      if (z.onEnter) z.onEnter(i, this.current);
      else this.current.click();
      return true;
    }
    return false;
  }
}

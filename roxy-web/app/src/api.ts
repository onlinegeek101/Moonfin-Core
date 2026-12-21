// Minimal Jellyfin client: auth header, request de-duplication, a short
// memory cache for browse queries, and abortable searches.

export interface Item {
  Id: string;
  Name: string;
  Type: string;
  MediaType?: string;
  SeriesId?: string;
  SeriesName?: string;
  SeasonId?: string;
  IndexNumber?: number;
  ParentIndexNumber?: number;
  ProductionYear?: number;
  RunTimeTicks?: number;
  CommunityRating?: number;
  OfficialRating?: string;
  Overview?: string;
  Genres?: string[];
  CollectionType?: string;
  ImageTags?: Record<string, string>;
  BackdropImageTags?: string[];
  ParentBackdropItemId?: string;
  ParentBackdropImageTags?: string[];
  SeriesPrimaryImageTag?: string;
  UserData?: { PlaybackPositionTicks?: number; PlayedPercentage?: number; Played?: boolean; IsFavorite?: boolean };
  MediaSources?: MediaSource[];
}

export interface MediaSource {
  Id: string;
  Container?: string;
  SupportsDirectPlay?: boolean;
  SupportsDirectStream?: boolean;
  TranscodingUrl?: string;
  MediaStreams?: { Type: string; Codec?: string; Index: number; Language?: string; DisplayTitle?: string; IsExternal?: boolean; DeliveryUrl?: string; DeliveryMethod?: string }[];
  DefaultAudioStreamIndex?: number;
}

export interface Session {
  serverUrl: string;
  token: string;
  userId: string;
  deviceId: string;
}

const CLIENT = 'Roxy';
const VERSION = '0.1.0';

export class Api {
  private inflight = new Map<string, Promise<unknown>>();
  private cache = new Map<string, { at: number; value: unknown }>();
  constructor(public s: Session) {}

  get base() {
    return this.s.serverUrl.replace(/\/+$/, '');
  }

  authHeader(): string {
    return `MediaBrowser Client="${CLIENT}", Device="Web", DeviceId="${this.s.deviceId}", Version="${VERSION}", Token="${this.s.token}"`;
  }

  url(path: string, params?: Record<string, string | number | boolean | undefined>): string {
    const u = new URL(this.base + path);
    if (params) for (const [k, v] of Object.entries(params)) if (v !== undefined && v !== '') u.searchParams.set(k, String(v));
    return u.toString();
  }

  async get<T>(path: string, params?: Record<string, string | number | boolean | undefined>, opts: { ttl?: number; signal?: AbortSignal } = {}): Promise<T> {
    const url = this.url(path, params);
    const ttl = opts.ttl ?? 0;
    const hit = this.cache.get(url);
    if (hit && performance.now() - hit.at < ttl) return hit.value as T;
    if (!opts.signal) {
      const pending = this.inflight.get(url);
      if (pending) return pending as Promise<T>;
    }
    const p = fetch(url, { headers: { Authorization: this.authHeader() }, signal: opts.signal }).then(async (r) => {
      if (!r.ok) throw new Error(`${r.status} ${path}`);
      const v = (await r.json()) as T;
      if (ttl) this.cache.set(url, { at: performance.now(), value: v });
      return v;
    });
    if (!opts.signal) {
      this.inflight.set(url, p);
      p.finally(() => this.inflight.delete(url)).catch(() => {});
    }
    return p;
  }

  async post<T>(path: string, body?: unknown, params?: Record<string, string | number | boolean | undefined>): Promise<T | null> {
    const r = await fetch(this.url(path, params), {
      method: 'POST',
      headers: { Authorization: this.authHeader(), 'Content-Type': 'application/json' },
      body: body === undefined ? undefined : JSON.stringify(body),
      keepalive: true,
    });
    if (!r.ok) throw new Error(`${r.status} ${path}`);
    return r.status === 204 ? null : ((await r.json()) as T);
  }

  invalidate(prefix = '') {
    for (const k of this.cache.keys()) if (k.includes(prefix)) this.cache.delete(k);
  }

  static async login(serverUrl: string, username: string, password: string, deviceId: string): Promise<Session> {
    const base = serverUrl.replace(/\/+$/, '');
    const r = await fetch(base + '/Users/AuthenticateByName', {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `MediaBrowser Client="${CLIENT}", Device="Web", DeviceId="${deviceId}", Version="${VERSION}"`,
      },
      body: JSON.stringify({ Username: username, Pw: password }),
    });
    if (!r.ok) throw new Error(r.status === 401 ? 'Wrong user name or password' : `Sign-in failed (${r.status})`);
    const j = await r.json();
    return { serverUrl: base, token: j.AccessToken, userId: j.User.Id, deviceId };
  }

  // ---- Browse ----
  static FIELDS = 'PrimaryImageAspectRatio,Overview';
  views() {
    return this.get<{ Items: Item[] }>(`/Users/${this.s.userId}/Views`, undefined, { ttl: 300_000 }).then((r) => r.Items);
  }
  resume(limit = 20) {
    return this.get<{ Items: Item[] }>(`/Users/${this.s.userId}/Items/Resume`, { Limit: limit, MediaTypes: 'Video', Fields: Api.FIELDS, EnableTotalRecordCount: false }, { ttl: 15_000 }).then((r) => r.Items);
  }
  nextUp(limit = 20) {
    return this.get<{ Items: Item[] }>(`/Shows/NextUp`, { UserId: this.s.userId, Limit: limit, Fields: Api.FIELDS, EnableTotalRecordCount: false }, { ttl: 15_000 }).then((r) => r.Items);
  }
  latest(parentId: string, limit = 24) {
    return this.get<Item[]>(`/Users/${this.s.userId}/Items/Latest`, { ParentId: parentId, Limit: limit, Fields: Api.FIELDS }, { ttl: 60_000 });
  }
  items(params: Record<string, string | number | boolean | undefined>, opts: { ttl?: number; signal?: AbortSignal } = {}) {
    return this.get<{ Items: Item[]; TotalRecordCount: number }>(`/Users/${this.s.userId}/Items`, { Recursive: true, Fields: Api.FIELDS, ...params }, { ttl: 60_000, ...opts });
  }
  item(id: string) {
    return this.get<Item>(`/Users/${this.s.userId}/Items/${id}`, undefined, { ttl: 10_000 });
  }
  seasons(seriesId: string) {
    return this.get<{ Items: Item[] }>(`/Shows/${seriesId}/Seasons`, { UserId: this.s.userId }, { ttl: 60_000 }).then((r) => r.Items);
  }
  episodes(seriesId: string, seasonId: string) {
    return this.get<{ Items: Item[] }>(`/Shows/${seriesId}/Episodes`, { UserId: this.s.userId, SeasonId: seasonId, Fields: Api.FIELDS }, { ttl: 60_000 }).then((r) => r.Items);
  }
  search(term: string, signal: AbortSignal) {
    return this.get<{ Items: Item[] }>(`/Users/${this.s.userId}/Items`, {
      searchTerm: term, IncludeItemTypes: 'Movie,Series,Episode', Recursive: true, Limit: 36, Fields: 'PrimaryImageAspectRatio', EnableTotalRecordCount: false,
    }, { ttl: 60_000, signal }).then((r) => r.Items);
  }

  // ---- Images ----
  /** An image sized for [px] device pixels on its long edge, as WebP. */
  image(item: Item, kind: 'Primary' | 'Backdrop' | 'Thumb', px: number): string | null {
    let id = item.Id;
    let tag = kind === 'Backdrop' ? item.BackdropImageTags?.[0] : item.ImageTags?.[kind];
    if (!tag && kind === 'Backdrop' && item.ParentBackdropItemId && item.ParentBackdropImageTags?.[0]) {
      id = item.ParentBackdropItemId; tag = item.ParentBackdropImageTags[0];
    }
    if (!tag && kind === 'Primary' && item.SeriesId && item.SeriesPrimaryImageTag) {
      id = item.SeriesId; tag = item.SeriesPrimaryImageTag;
    }
    if (!tag) return null;
    // Round up to a few sizes, so the server's resize cache and the browser's
    // HTTP cache get hits across screens.
    const steps = kind === 'Primary' ? [240, 360, 540, 810] : [480, 960, 1440, 1920];
    const size = steps.find((s) => s >= px) ?? steps[steps.length - 1];
    const dim = kind === 'Primary' ? { fillHeight: size } : { fillWidth: size };
    return this.url(`/Items/${id}/Images/${kind}`, { ...dim, quality: 80, format: 'Webp', tag });
  }

  // ---- Playback ----
  playbackInfo(itemId: string, profile: unknown, startTicks: number, forceTranscode = false) {
    return this.post<{ MediaSources: MediaSource[]; PlaySessionId: string }>(`/Items/${itemId}/PlaybackInfo`, {
      UserId: this.s.userId, StartTimeTicks: startTicks, AutoOpenLiveStream: true, DeviceProfile: profile, MaxStreamingBitrate: 120_000_000,
      ...(forceTranscode ? { EnableDirectPlay: false, EnableDirectStream: false } : {}),
    }, { UserId: this.s.userId, StartTimeTicks: startTicks, IsPlayback: true, AutoOpenLiveStream: true });
  }
  report(kind: 'start' | 'progress' | 'stopped', body: Record<string, unknown>) {
    const path = kind === 'start' ? '/Sessions/Playing' : kind === 'progress' ? '/Sessions/Playing/Progress' : '/Sessions/Playing/Stopped';
    return this.post(path, body).catch(() => null);
  }
}

export const ticks = (seconds: number) => Math.round(seconds * 10_000_000);
export const seconds = (t?: number) => (t ?? 0) / 10_000_000;

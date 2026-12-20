// A small fake Jellyfin server for perf testing web UIs. It answers the API
// calls a browse/search/play client makes, against a deterministic library
// of realistic size, with configurable server-side latency.
//
//   node server.mjs [--port 8096] [--media DIR] [--static DIR=/mount ...]
//   LAT_SCALE=1 (multiplies every latency), see LAT below.
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';
import { buildLibrary, SERVER_ID, USER_ID, IMAGE_VARIANTS } from './library.mjs';

const args = process.argv.slice(2);
const opt = (k, d) => { const i = args.indexOf(k); return i >= 0 ? args[i + 1] : d; };
const PORT = +opt('--port', 8096);
const MEDIA = opt('--media', path.resolve('media'));
const STATICS = args.flatMap((a, i) => (args[i - 1] === '--static' ? [a.split('=')] : []));
const S = +(process.env.LAT_SCALE ?? 1);
// Server-side time per request kind, in ms, roughly a Jellyfin 10.10 on an
// i5-9400F with an NVMe library database.
const LAT = {
  base: 3, list: 25, perItem: 0.08, search: 70, item: 12, playbackInfo: 60,
  image: 2, imageMiss: 35, hlsStart: 1500, hlsSeek: 1200,
};
const sleep = (ms) => new Promise((r) => setTimeout(r, ms * S));

const { items } = buildLibrary();
const all = [...items.values()];
const byType = (t) => all.filter((i) => i.Type === t);
const log = [];
const tally = { bytes: 0, requests: 0, images: 0, imageBytes: 0, api: 0 };

function dto(it, fields) {
  const { _img, ...rest } = it;
  const out = { ...rest, IsFolder: ['Series', 'Season', 'CollectionFolder'].includes(it.Type),
    ImageBlurHashes: { Primary: { [it.ImageTags?.Primary]: 'WgF}G?az0fs.x[jat7xFRjNHt6s.4?WBaxfkWBfQ' }, Backdrop: { [it.BackdropImageTags?.[0]]: 'WHA^z~ofRjayt7j[00ayayj[ayj[~qofRjj[ayj[' } },
    LocationType: 'FileSystem', ChannelId: null, PrimaryImageAspectRatio: 0.6666666666666666 };
  if (!fields?.includes('Overview')) delete out.Overview;
  return out;
}

function query(u, base) {
  const q = Object.fromEntries([...u.searchParams].map(([k, v]) => [k.toLowerCase(), v]));
  let list = base ?? all;
  if (q.parentid) {
    const parent = items.get(q.parentid);
    if (parent?.Type === 'CollectionFolder') {
      list = list.filter((i) => i.ParentId === q.parentid || (q.recursive === 'true' && parent.CollectionType === 'tvshows' && i.Type !== 'Movie' && i.SeriesId));
      list = list.filter((i) => i.ParentId === q.parentid || q.recursive === 'true');
    } else if (q.recursive === 'true' && parent?.Type === 'Series') list = list.filter((i) => i.SeriesId === q.parentid);
    else list = list.filter((i) => i.ParentId === q.parentid);
  }
  if (q.includeitemtypes) { const t = q.includeitemtypes.split(','); list = list.filter((i) => t.includes(i.Type)); }
  if (q.seriesid) list = list.filter((i) => i.SeriesId === q.seriesid);
  if (q.seasonid) list = list.filter((i) => i.SeasonId === q.seasonid);
  if (q.filters?.includes('IsFavorite')) list = list.filter((i) => i.UserData?.IsFavorite);
  if (q.filters?.includes('IsResumable')) list = list.filter((i) => i.UserData?.PlaybackPositionTicks > 0);
  if (q.genres) list = list.filter((i) => i.Genres?.includes(q.genres));
  if (q.searchterm) { const s = q.searchterm.toLowerCase(); list = list.filter((i) => ['Movie', 'Series', 'Episode'].includes(i.Type) && i.Name.toLowerCase().includes(s)); }
  if (q.sortby) {
    const key = q.sortby.split(',')[0];
    const dir = q.sortorder?.startsWith('Desc') ? -1 : 1;
    const get = { SortName: (i) => i.Name, DateCreated: (i) => i.DateCreated, ProductionYear: (i) => i.ProductionYear ?? 0, CommunityRating: (i) => i.CommunityRating ?? 0, Random: () => Math.random(), DatePlayed: (i) => i.UserData?.LastPlayedDate ?? '', IndexNumber: (i) => (i.ParentIndexNumber ?? 0) * 1000 + (i.IndexNumber ?? 0) }[key] ?? ((i) => i.Name);
    list = [...list].sort((a, b) => (get(a) > get(b) ? dir : get(a) < get(b) ? -dir : 0));
  }
  const start = +(q.startindex ?? 0), limit = q.limit ? +q.limit : list.length;
  return { page: list.slice(start, start + limit), total: list.length, fields: q.fields ?? '' };
}

function send(req, res, status, body, type = 'application/json', extra = {}) {
  let buf = Buffer.isBuffer(body) ? body : Buffer.from(typeof body === 'string' ? body : JSON.stringify(body));
  const headers = { 'Content-Type': type, 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': '*', ...extra };
  if (/json|javascript|text|wasm|mpegurl/.test(type) && /gzip/.test(req.headers['accept-encoding'] ?? '') && buf.length > 1024) {
    buf = zlib.gzipSync(buf, { level: 5 }); headers['Content-Encoding'] = 'gzip';
  }
  headers['Content-Length'] = buf.length;
  tally.bytes += buf.length; tally.requests++;
  if (/json/.test(type)) tally.api++;
  res.writeHead(status, headers); res.end(buf);
}

function sendFile(req, res, file, type, extra = {}) {
  let stat;
  try { stat = fs.statSync(file); } catch { return send(req, res, 404, { error: 'missing ' + file }); }
  const range = req.headers.range?.match(/bytes=(\d*)-(\d*)/);
  const headers = { 'Content-Type': type, 'Accept-Ranges': 'bytes', 'Access-Control-Allow-Origin': '*', ...extra };
  if (range) {
    const start = range[1] ? +range[1] : 0, end = range[2] ? +range[2] : stat.size - 1;
    tally.requests++;
    res.writeHead(206, { ...headers, 'Content-Range': `bytes ${start}-${end}/${stat.size}`, 'Content-Length': end - start + 1 });
    fs.createReadStream(file, { start, end }).pipe(res);
  } else {
    tally.bytes += stat.size; tally.requests++;
    if (type.startsWith('image/')) { tally.images++; tally.imageBytes += stat.size; }
    res.writeHead(200, { ...headers, 'Content-Length': stat.size });
    fs.createReadStream(file).pipe(res);
  }
}

const MIME = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.css': 'text/css', '.json': 'application/json', '.wasm': 'application/wasm', '.png': 'image/png', '.jpg': 'image/jpeg', '.webp': 'image/webp', '.svg': 'image/svg+xml', '.woff2': 'font/woff2', '.webmanifest': 'application/manifest+json', '.ttf': 'font/ttf', '.otf': 'font/otf', '.m3u8': 'application/vnd.apple.mpegurl', '.m4s': 'video/iso.segment', '.mp4': 'video/mp4' };

// Pre-rendered image sizes, smallest first; the request gets the first one at
// least as big as it asked for, like Jellyfin's resizer would produce.
const POSTER_H = [240, 360, 540, 810], BACKDROP_W = [480, 960, 1440, 1920];
function imageFile(kind, n, want, fmt) {
  const sizes = kind === 'b' ? BACKDROP_W : POSTER_H;
  const s = sizes.find((x) => x >= want) ?? sizes.at(-1);
  return path.join(MEDIA, 'img', `${kind}${n % IMAGE_VARIANTS}_${s}.${fmt === 'webp' ? 'webp' : 'jpg'}`);
}

let hlsWarm = {};
const server = http.createServer(async (req, res) => {
  const u = new URL(req.url, 'http://x');
  const p = u.pathname.replace(/\/+/g, '/');
  const lp = p.toLowerCase();
  const entry = { t: Date.now(), m: req.method, p: p + u.search };
  log.push(entry);
  if (req.method === 'OPTIONS') return send(req, res, 204, '');
  for (const [dir, mount] of STATICS) {
    if (p.startsWith(mount)) {
      let f = path.join(dir, p.slice(mount.length));
      if (!f.startsWith(dir)) return send(req, res, 403, '');
      if (!fs.existsSync(f) || fs.statSync(f).isDirectory()) f = path.join(f, 'index.html');
      if (!fs.existsSync(f)) f = path.join(dir, 'index.html');
      const ext = path.extname(f);
      const type = MIME[ext] ?? 'application/octet-stream';
      const body = fs.readFileSync(f);
      return send(req, res, 200, body, type, { 'Cache-Control': ext === '.html' || f.endsWith('sw.js') ? 'no-cache' : 'public, max-age=31536000, immutable' });
    }
  }
  let body = '';
  for await (const c of req) body += c;
  await sleep(LAT.base);
  let m;
  try {
    if (lp === '/system/info/public') return send(req, res, 200, { ServerName: 'mock', Version: '10.10.7', ProductName: 'Jellyfin Server', Id: SERVER_ID, LocalAddress: `http://127.0.0.1:${PORT}`, StartupWizardCompleted: true });
    if (lp === '/system/ping') return send(req, res, 200, '"Jellyfin Server"');
    if (lp === '/system/info') return send(req, res, 200, { ServerName: 'mock', Version: '10.10.7', Id: SERVER_ID, OperatingSystem: 'Linux' });
    if (lp === '/users/authenticatebyname' || lp === '/users/authenticatewithquickconnect')
      return send(req, res, 200, { User: { Id: USER_ID, Name: 'tj', ServerId: SERVER_ID, Policy: { IsAdministrator: false, EnableMediaPlayback: true }, Configuration: {} }, AccessToken: 'mocktoken', ServerId: SERVER_ID, SessionInfo: { Id: 's1' } });
    if (lp === '/users/me' || lp === `/users/${USER_ID}`) return send(req, res, 200, { Id: USER_ID, Name: 'tj', ServerId: SERVER_ID, Policy: { IsAdministrator: false }, Configuration: { OrderedViews: [], LatestItemsExcludes: [] } });
    if (lp === '/users/public') return send(req, res, 200, []);
    if (lp.endsWith('/views') || lp === '/userviews') { await sleep(LAT.item); return send(req, res, 200, { Items: [...items.values()].filter((i) => i.Type === 'CollectionFolder').map((i) => dto(i)), TotalRecordCount: 2 }); }
    if (lp.endsWith('/items/resume') || lp === '/useritems/resume') {
      const r = query(u, all.filter((i) => i.MediaType === 'Video' && i.UserData?.PlaybackPositionTicks > 0).sort((a, b) => (b.UserData.LastPlayedDate ?? '').localeCompare(a.UserData.LastPlayedDate ?? '')));
      await sleep(LAT.list + r.page.length * LAT.perItem);
      return send(req, res, 200, { Items: r.page.map((i) => dto(i, r.fields)), TotalRecordCount: r.total });
    }
    if (lp === '/shows/nextup') {
      const r = query(u, byType('Episode').filter((e) => e.IndexNumber === 1 && e.ParentIndexNumber === 2));
      await sleep(LAT.list + 30 + r.page.length * LAT.perItem);
      return send(req, res, 200, { Items: r.page.map((i) => dto(i, r.fields)), TotalRecordCount: r.total });
    }
    if (lp.endsWith('/items/latest')) {
      const parent = u.searchParams.get('ParentId') ?? u.searchParams.get('parentId');
      const view = items.get(parent);
      const pool = view?.CollectionType === 'tvshows' ? byType('Series') : byType('Movie');
      const lim = +(u.searchParams.get('Limit') ?? u.searchParams.get('limit') ?? 16);
      const page = [...pool].sort((a, b) => b.DateCreated.localeCompare(a.DateCreated)).slice(0, lim);
      await sleep(LAT.list + 20 + page.length * LAT.perItem);
      return send(req, res, 200, page.map((i) => dto(i, u.searchParams.get('Fields') ?? u.searchParams.get('fields') ?? '')));
    }
    if ((m = lp.match(/^\/shows\/([0-9a-f]{32})\/seasons$/))) { await sleep(LAT.list); const r = query(u, all.filter((i) => i.Type === 'Season' && i.SeriesId === m[1])); return send(req, res, 200, { Items: r.page.map((i) => dto(i)), TotalRecordCount: r.total }); }
    if ((m = lp.match(/^\/shows\/([0-9a-f]{32})\/episodes$/))) { const r = query(u, all.filter((i) => i.Type === 'Episode' && i.SeriesId === m[1]).sort((a, b) => a.ParentIndexNumber - b.ParentIndexNumber || a.IndexNumber - b.IndexNumber)); await sleep(LAT.list + r.page.length * LAT.perItem); return send(req, res, 200, { Items: r.page.map((i) => dto(i, r.fields)), TotalRecordCount: r.total }); }
    if ((m = lp.match(/^(?:\/users\/[0-9a-f]+)?\/items\/([0-9a-f]{32})$/))) {
      const it = items.get(m[1]); if (!it) return send(req, res, 404, {});
      await sleep(LAT.item);
      const d = dto(it, 'Overview');
      if (it.MediaType === 'Video') d.MediaSources = [{ Id: it.Id, Container: 'mp4', Size: 610000000, Bitrate: 8200000, RunTimeTicks: it.RunTimeTicks, SupportsDirectPlay: true, SupportsDirectStream: true, SupportsTranscoding: true,
        MediaStreams: [{ Type: 'Video', Codec: 'h264', Width: 1920, Height: 1080, Index: 0, IsDefault: true }, { Type: 'Audio', Codec: 'aac', Channels: 2, Index: 1, Language: 'eng', IsDefault: true }, { Type: 'Subtitle', Codec: 'subrip', Index: 2, Language: 'eng', IsExternal: false, DisplayTitle: 'English' }] }];
      return send(req, res, 200, d);
    }
    if (lp === '/items' || /^\/users\/[0-9a-f]+\/items$/.test(lp)) {
      const isSearch = !!(u.searchParams.get('searchTerm') ?? u.searchParams.get('SearchTerm'));
      const r = query(u);
      await sleep((isSearch ? LAT.search : LAT.list) + r.page.length * LAT.perItem);
      return send(req, res, 200, { Items: r.page.map((i) => dto(i, r.fields)), TotalRecordCount: r.total, StartIndex: +(u.searchParams.get('StartIndex') ?? 0) });
    }
    if ((m = lp.match(/^\/items\/([0-9a-f]{32})\/images\/(primary|backdrop|thumb|logo)(?:\/\d+)?$/))) {
      const it = items.get(m[1]);
      const n = it?._img ?? 0;
      const kind = m[2] === 'backdrop' || m[2] === 'thumb' ? 'b' : 'p';
      const q = Object.fromEntries([...u.searchParams].map(([k, v]) => [k.toLowerCase(), v]));
      const w = q.fillwidth ?? q.maxwidth ?? q.width, hh = q.fillheight ?? q.maxheight ?? q.height;
      const want = kind === 'b' ? +(w ?? (hh ? hh * 16 / 9 : 1920)) : +(hh ?? (w ? w * 1.5 : 810));
      await sleep(LAT.image);
      return sendFile(req, res, imageFile(kind, n, want, (q.format ?? 'jpg').toLowerCase()), (q.format ?? '').toLowerCase() === 'webp' ? 'image/webp' : 'image/jpeg', { 'Cache-Control': 'public, max-age=31536000' });
    }
    if ((m = lp.match(/^\/items\/([0-9a-f]{32})\/playbackinfo$/))) {
      await sleep(LAT.playbackInfo);
      let profile = {}; try { profile = JSON.parse(body || '{}'); } catch {}
      const it = items.get(m[1]);
      const dp = profile.DeviceProfile?.DirectPlayProfiles ?? [];
      const canDirect = profile.EnableDirectPlay !== false && u.searchParams.get('EnableDirectPlay') !== 'false' &&
        (dp.length === 0 || dp.some((d) => (d.Container ?? '').split(',').includes('mp4') && (!d.VideoCodec || d.VideoCodec.split(',').includes('h264'))));
      const src = { Id: m[1], Container: 'mp4', Protocol: 'File', RunTimeTicks: it?.RunTimeTicks, SupportsDirectPlay: canDirect, SupportsDirectStream: canDirect, SupportsTranscoding: true, Bitrate: 8200000,
        MediaStreams: [{ Type: 'Video', Codec: 'h264', Width: 1920, Height: 1080, Index: 0 }, { Type: 'Audio', Codec: 'aac', Channels: 2, Index: 1, IsDefault: true }],
        DefaultAudioStreamIndex: 1 };
      if (!canDirect) src.TranscodingUrl = `/videos/${m[1]}/master.m3u8?MediaSourceId=${m[1]}&PlaySessionId=ps1&api_key=mocktoken`, src.TranscodingSubProtocol = 'hls', src.TranscodingContainer = 'mp4';
      return send(req, res, 200, { MediaSources: [src], PlaySessionId: 'ps1' });
    }
    if ((m = lp.match(/^\/videos\/([0-9a-f]{32})\/(stream(?:\.\w+)?|master\.m3u8|main\.m3u8|hls1\/main\/.*|init\.mp4|seg\d+\.m4s)$/))) {
      const what = m[2];
      if (what.startsWith('stream')) return sendFile(req, res, path.join(MEDIA, 'movie.mp4'), 'video/mp4');
      if (what === 'master.m3u8') return send(req, res, 200, `#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=8400000,RESOLUTION=1920x1080,CODECS="avc1.640028,mp4a.40.2"\nmain.m3u8${u.search}\n`, 'application/vnd.apple.mpegurl');
      if (what === 'main.m3u8') return sendFile(req, res, path.join(MEDIA, 'hls', 'main.m3u8'), 'application/vnd.apple.mpegurl', { 'Cache-Control': 'no-cache' });
      const seg = what.match(/seg(\d+)/)?.[1];
      // A transcode starts ffmpeg on the first segment and on any jump the
      // running encode hasn't reached yet.
      const key = m[1];
      if (seg != null) {
        const last = hlsWarm[key];
        if (last == null) await sleep(LAT.hlsStart);
        else if (+seg < last || +seg > last + 2) await sleep(LAT.hlsSeek);
        hlsWarm[key] = +seg;
      }
      return sendFile(req, res, path.join(MEDIA, 'hls', what), what.endsWith('.mp4') ? 'video/mp4' : 'video/iso.segment');
    }
    if (/^\/sessions\/playing(\/progress|\/stopped)?$/.test(lp) || lp === '/sessions/capabilities/full' || lp.startsWith('/userplayeditems') || lp.startsWith('/useritems')) return send(req, res, 204, '');
    if (lp === '/displaypreferences/usersettings' || lp.startsWith('/displaypreferences/')) return send(req, res, 200, { Id: 'usersettings', CustomPrefs: {}, SortBy: 'SortName', Client: 'emby' });
    if (lp === '/branding/configuration') return send(req, res, 200, { LoginDisclaimer: '', CustomCss: '' });
    if (lp === '/__mock/tally') { const t = { ...tally }; if (u.searchParams.has('reset')) Object.keys(tally).forEach((k) => (tally[k] = 0)); return send(req, res, 200, t); }
    if (lp === '/__mock/log') return send(req, res, 200, log.splice(0));
    if (lp === '/__mock/reset') { hlsWarm = {}; return send(req, res, 200, { ok: true }); }
    if (lp === '/__mock/sample') return send(req, res, 200, { movie: byType('Movie')[0].Id, series: byType('Series')[0].Id, episode: byType('Episode')[0].Id, counts: { movies: byType('Movie').length, series: byType('Series').length, episodes: byType('Episode').length } });
    entry.miss = true;
    return send(req, res, 404, { error: 'not mocked', path: p });
  } catch (e) {
    return send(req, res, 500, { error: String(e) });
  }
});
server.listen(PORT, () => console.log(`mock jellyfin on :${PORT}, ${items.size} items`));

// Deterministic fake Jellyfin library at a realistic size.
const A = ['Silent','Crimson','Last','Hidden','Broken','Golden','Midnight','Lost','Iron','Paper','Neon','Wild','Frozen','Distant','Electric','Hollow','Northern','Velvet','Savage','Quiet'];
const B = ['River','Empire','Signal','Garden','Protocol','Harbor','Kingdom','Witness','Horizon','Orchard','Frontier','Machine','Covenant','Lantern','Station','Archive','Summit','Voyage','Circuit','Tide'];
const C = ['','',' II',' Returns',': Origins',' Rising',': The Reckoning',' 3',': Part One',''];
const GENRES = ['Action','Drama','Comedy','Sci-Fi','Thriller','Animation','Family','Horror','Documentary','Romance'];

let seed = 1234567;
const rnd = () => ((seed = (seed * 1103515245 + 12345) & 0x7fffffff) / 0x7fffffff);
const pick = (a) => a[Math.floor(rnd() * a.length)];
const id = (n) => n.toString(16).padStart(32, '0');

export const SERVER_ID = 'f'.repeat(32);
export const USER_ID = 'a'.repeat(32);
export const IMAGE_VARIANTS = 120;

export function buildLibrary({ movies = 4000, series = 300, seasons = 3, episodes = 10 } = {}) {
  const items = new Map();
  const views = [
    { Id: id(1), Name: 'Movies', Type: 'CollectionFolder', CollectionType: 'movies' },
    { Id: id(2), Name: 'Shows', Type: 'CollectionFolder', CollectionType: 'tvshows' },
  ];
  for (const v of views) items.set(v.Id, { ...v, ServerId: SERVER_ID, ImageTags: { Primary: 'v' } });
  let n = 1000;
  const now = Date.UTC(2026, 11, 20);
  const common = (name, extra) => ({
    Name: name, ServerId: SERVER_ID,
    ImageTags: { Primary: 'p' + (n % IMAGE_VARIANTS) },
    BackdropImageTags: ['b' + (n % IMAGE_VARIANTS)],
    _img: n % IMAGE_VARIANTS,
    CommunityRating: Math.round((5 + rnd() * 4.5) * 10) / 10,
    OfficialRating: pick(['G','PG','PG-13','R','TV-14','TV-MA']),
    Genres: [pick(GENRES), pick(GENRES)].filter((g, i, a) => a.indexOf(g) === i),
    DateCreated: new Date(now - Math.floor(rnd() * 3e10)).toISOString(),
    Overview: `A ${pick(['tense','sweeping','quiet','funny','strange'])} story about ${pick(['a family','two strangers','an old crew','a city','a machine'])} and the ${pick(['secret','debt','storm','choice','map'])} that changes everything.`,
    ...extra,
  });
  for (let i = 0; i < movies; i++) {
    const name = `${pick(A)} ${pick(B)}${pick(C)}`;
    const played = rnd() < 0.08 ? Math.floor(rnd() * 5e10) : 0;
    const it = common(name, {
      Id: id(n), Type: 'Movie', MediaType: 'Video', ParentId: views[0].Id,
      ProductionYear: 1970 + Math.floor(rnd() * 56), RunTimeTicks: 6000000000, // 10 min test media
      UserData: { PlaybackPositionTicks: played, Played: false, IsFavorite: rnd() < 0.03, PlayedPercentage: played ? played / 6e10 * 100 : 0, LastPlayedDate: played ? new Date(now - Math.floor(rnd() * 3e9)).toISOString() : undefined },
    });
    items.set(it.Id, it); n++;
  }
  for (let s = 0; s < series; s++) {
    const sname = `The ${pick(A)} ${pick(B)}`;
    const sid = id(n);
    const ser = common(sname, { Id: sid, Type: 'Series', ParentId: views[1].Id, ProductionYear: 1990 + Math.floor(rnd() * 36), UserData: { Played: false } });
    items.set(sid, ser); n++;
    for (let se = 1; se <= seasons; se++) {
      const seid = id(n);
      items.set(seid, common(`Season ${se}`, { Id: seid, Type: 'Season', SeriesId: sid, SeriesName: sname, ParentId: sid, IndexNumber: se, ImageTags: ser.ImageTags, _img: ser._img }));
      n++;
      for (let e = 1; e <= episodes; e++) {
        const played = rnd() < 0.02 ? Math.floor(rnd() * 5e10) : 0;
        items.set(id(n), common(`Episode ${e}: ${pick(B)}`, {
          Id: id(n), Type: 'Episode', MediaType: 'Video', SeriesId: sid, SeriesName: sname, SeasonId: seid, ParentId: seid,
          IndexNumber: e, ParentIndexNumber: se, RunTimeTicks: 6000000000,
          UserData: { PlaybackPositionTicks: played, Played: rnd() < 0.1, PlayedPercentage: played ? played / 6e10 * 100 : 0 },
        }));
        n++;
      }
    }
  }
  return { items, views };
}

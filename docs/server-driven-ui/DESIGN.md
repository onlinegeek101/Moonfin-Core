# Server-driven UI for Moonfin (fork design)

Goal: one manifest, served by our own server, decides the top bar, the
pages and their rows, and later the detail page actions, search answers and
visual tokens. Without a manifest the app is stock Moonfin.

Rules we hold to:

- **Declarative only.** The manifest describes *what* to show. It never
  carries scripts, expressions or widget trees. Matching (detail rules,
  sections) uses match objects, not expression strings.
- **Typed components from a client registry** (Airbnb Ghost style). The
  server picks `type` + `variant` + `props`; the client owns rendering.
  Unknown types, variants, actions and keys are skipped, never fatal.
- **Minimal drift from upstream.** New code lives in `lib/server_ui/`.
  Upstream files get thin hooks, each marked `// server-ui`, with no
  reformatting or renaming. Pages render through the existing Home screen
  and row loaders, not a new renderer.
- **Pure mapping.** Manifest → immutable models → pure functions producing
  the stock configs (`HomeSectionConfig`) the existing state management
  already consumes.

Files: [`manifest.schema.json`](manifest.schema.json) (JSON Schema 2020-12,
normative), [`example-manifest.json`](example-manifest.json).

## Where the manifest URL comes from

Moonbase drops settings keys it doesn't know, so the URL can't ride in the
Moonbase synced settings. It lives in the user's Jellyfin DisplayPreferences:

```
GET /DisplayPreferences/moonfin-ui?userId=<id>&client=moonfin
  → CustomPrefs.manifestUrl = "https://…/manifest.json" | "/Curator/Manifest"
```

Absent or empty means the feature is off (a cached manifest is dropped). A
relative URL resolves against the media server. The account's token is only
sent when the manifest URL is on the media server's own origin.

## Fetch, capability handshake, caching

```
GET <manifestUrl>?userId=…&device=tv|mobile|desktop&profile=<sync profile>&schemaVersion=1
Accept: application/json
If-None-Match: <etag of the cached copy, same URL only>
X-Moonfin-UI-Capabilities: {"schemaVersion":1,
  "components":{"hero":["mediaBar"],"row":["resume","nextup",…,"collection","genre","playlist","server","custom"]},
  "actions":{"types":["navigate","launch"],"navigate":["page","search","settings","library","item"]},
  "detail":{"actions":["play","playVersion","launch","openUrl","openPage","endpoint"],
            "match":["itemTypes","libraryIds",…,"any","not"],"templates":true,"providerLinks":true},
  "installedProviders":["netflix"],
  "installedPackages":["com.netflix.ninja"],
  "layouts":["heroRows","rows"]}
```

The server should only send what the client lists; the client still skips
anything else. A manifest with a newer `version` than the client speaks is
rejected whole and the cached copy stays. `installed*` (slice 2) lists which
of the manifest's `providers` packages are on this device, so the server can
be the brains and tailor the detail actions; see slice 2 below.

Caching (`server_ui_cache.dart`, `server_ui_controller.dart`):

- Last good manifest + URL + ETag + fetch time persisted per
  `<serverId>_<userId>` in the app's synchronous PreferenceStore. It is read
  synchronously when the account becomes active, so the first frame already
  has the server layout, and offline still works.
- Revalidated with If-None-Match on: first use, app resume, account switch,
  `ttlSeconds` expiry, and every Moonbase settings pull. The last one is the
  early-invalidation channel: Moonbase's settings stream
  (`/Moonfin/Settings/Stream`, event `settingsUpdated`) makes
  PluginSyncService pull and notify; the controller listens (debounced 2 s).
  A dedicated `uiManifestChanged` event would need a Moonbase change and a
  two-line hook in `PluginSyncService._dispatchServerEvent`; not needed yet.
- A 304 only bumps the fetch time. A failed or invalid fetch keeps the cache.
- New manifests apply without a restart: the top bar rebuilds, Home reloads
  rows with `preserveExisting`, so rows shared between pages stay on screen.
- Home's row cache key includes the page id, so each page cold-starts from
  its own cached rows.
- Later: endpoint rows with their own TTL (stale-while-revalidate), and
  precaching first-screen images once a manifest lands.

## Manifest v1 (summary)

```jsonc
{
  "version": 1, "rev": "…", "ttlSeconds": 900, "defaultPage": "home",
  "topBar": [                                   // left to right
    {"id":"search","label":"Search","icon":"search","target":"search"},
    {"id":"home","label":"Home","icon":"home","target":{"kind":"page","page":"home"}},
    {"id":"movies","label":"Movies","icon":"movies","target":"page:movies"},
    {"id":"x","label":"X","action":{"type":"launch","url":"https://…"}}
  ],
  "pages": {
    "home":   {"mediaBar":{"heightFraction":0.72,"peek":true},
               "sections":[{"type":"row","variant":"resume"}, …]},
    "movies": {"layout":{"template":"heroRows"},
               "mediaBar":{"itemTypes":["Movie"]},
               "sections":[
                 {"type":"row","variant":"collection","props":{"id":"…","title":"Picks"}},
                 {"kind":"pluginDynamic","pluginSource":"genres","pluginSection":"genre","pluginAdditionalData":"…"},
                 {"kind":"endpoint","url":"/Curator/Rows/movies","ttlSeconds":3600}]}
  },
  "detail":   [{"id":"…","match":{…},"actions":[…],"hide":[…],"order":0}],   // slice 2
  "providers":[{"id":"netflix","name":"Netflix","packages":["…"],"uri":"…"}], // slice 2
  "providerLinksUrl": "/Curator/ProviderLinks",                              // slice 2
  "search": {"answerUrl":"/Curator/SearchAnswer","placement":"above",
             "suggestions":[{"label":"…","q":"…"}],
             "tabs":false, "hideSources":["seerr"],   // Apple TV: rows only, no chips
             "groups":[{"types":["Video"],"title":"Home Videos"}]},  // search slice; searchAnswerUrl = legacy alias
  "theme": {"tokens":{"colors":{},"radius":{},"spacing":{},"typography":{},"focus":{}},
            "motion":{"durationMs":220,"curve":"easeOutCubic","focusScale":1.06,
                      "mediaBarTransition":"crossfade"},
            "components":{"button.primary":{…},"button.ghost":{…},
                          "topBar":{"bar":{…},"item":{…}}}}                   // styling slice
}
```

`pages` may also be a list of pages with ids; `topBar` may be `{items:[…]}`.

Targets: `page:<id>`, `search`, `settings`, `library:<id>`, `item:<id>`, an
http(s) URL, or `{kind, page|libraryId|itemId|url, package}`. Actions as data:
`{type: navigate|launch|request|endpoint, target, id, url, package, provider,
method}`.

Sections take three forms, mapped by the pure `homeSectionsForPage()` onto
stock `HomeSectionConfig`s:

1. Typed component `{type:"row", variant, props}`: `variant` is any stock
   home row type (`resume`, `nextup`, `latestmedia`, `favoritemovies`, Seerr,
   TMDB, MDBList rows, …) or `collection|genre|playlist` (`props.id`),
   `server` (`props.section`), `custom` (`props.section`, `props.data`).
2. A Moonbase `homeSections` entry exactly as stock Moonfin syncs it.
3. `{kind:"endpoint", url, title, ttlSeconds}` answering
   `{rows:[{title, itemIds[], tmdb[]}]}` (the contract `searchAnswerUrl` also
   uses). Parsed, skipped until slice 2.

## Slice 1 (this branch): manifest + cache + top bar + pages

| Piece | Where |
|---|---|
| Models, parsing, capabilities | `lib/server_ui/server_ui_manifest.dart` |
| Persistent cache | `lib/server_ui/server_ui_cache.dart` |
| URL lookup, fetch, revalidation, active page | `lib/server_ui/server_ui_controller.dart` |
| Page sections → `HomeSectionConfig` | `lib/server_ui/server_ui_sections.dart` |
| Top bar buttons and actions | `lib/server_ui/server_ui_top_bar.dart` |
| Null-safe hook functions | `lib/server_ui/server_ui_hooks.dart` |

Upstream hooks (each line marked `// server-ui`):

- `lib/ui/widgets/top_toolbar.dart`: manifest buttons replace the stock
  entries from Home through Libraries, in manifest order (Search may come
  first). They are the stock `ExpandableIconButton`, so focus, colours and
  expansion match. The start page's entry takes the stock Home focus node.
  The trailing Settings button is dropped when the manifest has its own.
- `lib/ui/screens/home/home_view_model.dart`: rows come from
  `serverUiHomeSections()` before the user's `activeHomeSectionConfigs`. A
  read path only: syncing and Home settings never see a page's rows, so they
  are never saved as the user's Home. The page id goes into the row cache
  key.
- `lib/ui/screens/home/home_screen.dart`: reloads on page/manifest change;
  per page: media bar off, banner height share, first-row peek.

Pages are one route, `/home?page=<id>` (the start page is plain `/home`), so
the same `_HomeShell` and the shared `HomeViewModel` serve every page, back
navigation works, and go_router keeps the screen state (its page key ignores
the query).

Banner: while a manifest page is active the media bar defaults to 72% of
the screen height with the first row peeking, so there is content below the
fold. `mediaBar.heightFraction` / `peek` override it; `mode:"off"` or
`layout.template:"rows"` hides it.

Also on this branch (slice 1 follow-ups):

- **Every navigation surface.** `serverUiNavButtons()` resolves the
  manifest entries once; the top toolbar, the classic left sidebar, the
  Reel/Mosaic sidebars (`serverUiStyleEntries`) and the phone bottom bar
  (`server_ui_bottom_bar.dart`, up to four entries plus the stock You cell)
  draw them with their own stock widgets. Sidebars keep their own Settings;
  Tabline drops its trailing Search when the manifest has one.
- **Per-page banner content.** `mediaBar.libraryIds / collectionIds /
  itemTypes` replace the user's media bar picks on that page (outside lists
  are left out). `Video` is allowed, using the item's primary image when it
  has no backdrop, so home videos can fill a banner. Each page has its own
  banner cache key; switching to a page with different banner content
  reloads it from that cache first.
- **Instant page switch.** Home's row load reads the row cache when the
  page changed, so the target page's last rows paint at once and refresh in
  place.
- **Endpoint rows.** `{kind:"endpoint", url, title, ttlSeconds, row}` →
  `GET url?userId=` → `{rows:[{title, itemIds[], tmdb[]}]}`; row `row`
  (default 0) shows as a stock row of library items in the endpoint's order
  (`server_ui_endpoint_rows.dart`, one hook in `_loadConfig`). Answers are
  cached per user and URL: fresh within `ttlSeconds` (default 15 min), then
  shown stale while a background fetch revalidates. `tmdb` ids are parsed
  for later cards. Relative URLs and token rules match the manifest's
  (`server_ui_http.dart`).
- **Motion tokens.** The `server-driven-motion` branch is merged; the
  controller sets `MotionTokens.active` from `theme.motion` and resets it
  to the defaults when there is no manifest.

Still open: tmdb-only cards in endpoint rows. (`launch` with `package` in the
top bar landed with slice 2.)

## Slice 2 (branch `server-driven-actions`): detail actions, app launch

Detail page buttons come from the manifest. The stock row stays as it is
when the manifest has no `detail`, `providers` or `providerLinksUrl`.

### Rules

```jsonc
"detail": [{
  "id": "netflix-streaming", "order": 10,          // lower applies first
  "match": {"itemTypes": ["Movie","Episode"], "pathContains": ["Play on Netflix"]},
  "hide": ["play", "trailer", "version", "download"],
  "actions": [{ "id": "netflix", "type": "launch", "primary": true, … }]
}]
```

Every matching rule applies, lowest `order` first, ties in list order.
Hides add up; actions are appended, the first of an id wins.

`match` is data, never an expression: every key must hold (AND), values
in a list are alternatives (OR), strings compare case-insensitively. Keys:
`itemTypes`, `libraryIds` (the item's CollectionFolder ancestor or parent,
looked up once per item only when a rule asks), `tags`, `genres`,
`studios`, `providerIds` (keys present, or `{"Tmdb":"244786"}` for a value),
`pathContains` (the item's Path and its media sources' paths, so a .strm
file name works), `nameContains`, `fields` (exact values by dotted path,
`{"ProductionYear":[2014]}`), `any: [match…]`, `not: match`. An unknown key
makes the rule never match, so a newer server can't widen a rule on an old
client. Absent `match` matches everything.

`hide` takes the stock `DetailButton` ids (`shuffle`, `trailer`, `version`,
`download`, `seerrRequest`, …), `request` for both Seerr request buttons,
and `play`. Play only goes when an action can lead instead (a `primary`
one, else the first); with nothing to lead, stock Play stays.

### Actions

Typed, from the client registry; unknown types are skipped:

| type | does | fields |
|---|---|---|
| `play` | stock Play (relabel / reposition it) | `label` |
| `playVersion` | picks a media source, then plays | `version` (name contains, e.g. `2160p`) or `mediaSourceId` |
| `launch` | Android intent into another app | `provider`, `package` (string or list, first installed wins), `intent {action, data, mimeType, categories, extras}` or `uri`, `fallbackUri` |
| `openUrl` | browser / system handler | `url` |
| `openPage` | a manifest page | `page` |
| `endpoint` | calls a server URL, shows the answer's `message` | `url`, `method` (POST), `body`, `successMessage`, `errorMessage` |

Common: `id`, `label`, `icon`, `primary` (takes Play's slot and focus; Play
moves right after it unless hidden), `style` (`{variant, …overrides}`),
`requires {package | provider}` (hidden unless installed).

String fields are templates: `{{path}}` reads the item by dotted path,
case-insensitive (`{{id}}`, `{{name}}`, `{{providerIds.Tmdb}}`,
`{{MediaSources.0.Id}}`), plus `{{userId}}`, `{{serverId}}`, `{{device}}`,
`{{libraryId}}`. A placeholder with no value drops the action (a launch then
uses its `fallbackUri` if that resolves), so the server never needs to know
which items lack an id. Values are URI-encoded inside URLs; a template that
is one placeholder (a whole URL from the item) is used as is.

A launch shows when one of its packages is installed (it is sent with
`setPackage`), or, failing that, as an `openUrl` of its `fallbackUri`.
Without packages it is an implicit intent. If the intent doesn't resolve at
press time the fallback (or the data URL) opens in the browser.

Endpoint calls POST `{actionId, itemId, userId, ...body}` with the
capability header; relative URLs resolve against the media server and the
token is only sent there (`server_ui_http.dart`).

### Providers and per-item links

```jsonc
"providers": [{"id":"netflix", "name":"Netflix",
  "packages":["com.netflix.ninja","com.netflix.mediaclient"],   // TV, phone
  "uri":"https://www.netflix.com/watch/{{providerIds.Netflix}}",  // launch default
  "fallbackUri":"https://www.netflix.com/title/{{providerIds.Netflix}}",
  "hosts":["netflix.com"], "icon":"streaming", "style":"provider"}],
"providerLinksUrl": "/Curator/ProviderLinks"
```

A launch action naming a provider borrows its packages, `uri`,
`fallbackUri`, icon, style and a "Play on <name>" label. Per-item links the
server already has become "Play on <Provider>" buttons without a rule:

- the item's Jellyfin `ExternalUrls` entries whose name is a provider's id
  or name, or whose host is in its `hosts` (a server plugin registering a
  Netflix external id with a URL format is enough);
- `GET providerLinksUrl?itemId=&userId=&device=` answering `{links:[{provider,
  package, uri, label, primary, fallbackUri}]}`, fetched once per item while
  the manifest stays the same.

A provider a rule already offers gets no second button.

### Installed apps (the capability loop)

`ServerUiApps.kt` (channel `roxy/apps`, registered with two marked lines in
`MainActivity`) answers `installed(packages)` with `getPackageInfo` and
`launch(intent)` with `resolveActivity` + `startActivity`. Only packages the
manifest names are ever asked about. Android 11+ package visibility needs
them in `<queries>`: the manifest lists the Netflix TV and phone packages,
plus an `ACTION_VIEW` `https` intent so any app that opens web links (most
streaming apps' deep links) is visible. A provider outside both needs a
`<package>` line there; that is the one thing the server can't add.

The controller checks the cached manifest's packages before every fetch
(apps come and go; resume refetches) and sends the result in the capability
header. When a new manifest names different packages it refetches once, so
the server sees them on the next answer. The detail page also checks any
packages it hasn't seen and rebuilds when the answer lands. This is the
COMRADE shape: the client reports facts, the server decides, the client
enforces only what it can see (`requires`, missing packages).

### Styling

An action's `style` (a variant name, or `{variant, ...overrides}`) and
`styleOverrides` go through the styling slice's resolver like any other
`button`: `theme.components["button"]`, then `["button.<variant>"]`, then
the action's overrides (`serverUiActionStyleRef`). The detail button faces
draw the result (background, foreground, border, radius, focused block).
The variant name `primary`, or `primary: true` / `emphasis: "primary"` on
the variant or the action, draws the stock primary button
(`serverUiActionIsPrimary`). `color` / `accent`, slice 2's names for the
tint, still read as `foreground` on the action itself.

### Where

| Piece | Where |
|---|---|
| Rules, match, templates, resolution (pure) | `lib/server_ui/actions/detail_rules.dart` |
| Button styles | `serverUiActionStyleRef` / `serverUiActionIsPrimary` in `server_ui_detail.dart`, drawn by the theme resolver |
| Installed apps, intent launch (Dart side) | `lib/server_ui/actions/server_ui_apps.dart` |
| Plan per item, late facts, running actions | `lib/server_ui/actions/server_ui_detail.dart` |
| Drawing with the stock `_DetailActionButton` | `lib/server_ui/actions/server_ui_detail_buttons.dart` (a `part` of the detail screen library, for that private widget) |
| Platform channel | `android/app/src/main/kotlin/org/moonfin/androidtv/ServerUiApps.kt` |

Upstream hooks (marked `// server-ui`):

- `item_detail/detail_action_buttons.dart`: the row rebuilds on
  manifest/late-fact changes; `_buttonVisibility` also drops manifest hides;
  the primary slot asks `_serverUiPrimary`; the manifest's other buttons go
  right after the primary in the shared list and in Nouveau's list. Every
  detail style draws from those lists, so all of them get the buttons.
- `item_detail_screen.dart`: one import, one `part` line.
- `MainActivity.kt`: channel registration. `AndroidManifest.xml`: `<queries>`.

Not on this slice: detail `sections` (rows under the detail page, reusing
the row components), Seerr `request` as an action type, localising the
client's fallback strings ("Play on <name>", endpoint fallbacks; servers
can send their own `label` / `successMessage` / `errorMessage`).

TODO(watch-next): read Android TV Watch Next
(`TvContractCompat.WatchNextPrograms`, needs `READ_TV_LISTINGS`, which
non-system apps often can't get on Google TV) and report it in the
capability header, so the server can fold "continue in <app>" rows in.
Out of scope for slice 2.

## Detail content (`detailContent`, branch `server-driven-detail`)

The details page's content sections, from the server. A separate key from
slice 2's `detail` (action buttons), so the two never collide; it sits in
`lib/server_ui/detail/` and stays off the action buttons.

```jsonc
"detailContent": [{
  "match": {"itemTypes":["Video"], "libraryIds":["<home videos library>"]},
  "hide":  ["cast", "similar", "mediaInfoBadges"],
  "sections": [
    {"id":"same-event", "type":"row", "variant":"collection",
     "props":{"id":"{{parentId}}", "title":"Same event"}},
    {"id":"this-year", "type":"row", "variant":"endpoint",
     "props":{"url":"/Curator/HomeVideos/Year/{{year}}?exclude={{id}}",
              "title":"More from this year", "ttlSeconds":3600}},
    {"type":"chapters"}],
  "order": ["chapters", "same-event", "this-year"]
}]
```

- **Match** is data: `itemTypes`, `libraryIds`, `tags`, `genres`,
  `pathContains`, `providerIds` (keys present). AND across fields, OR within
  a list, any case for tags/genres/path/provider keys. A rule with a match
  key the client doesn't know never matches (an old client can't tell
  whether the item meets it). `libraryIds` are the item's ancestors'
  CollectionFolder ids (one `/Items/{id}/Ancestors` call, only when a rule
  uses `libraryIds`) plus its parent, so before that lands a rule matches on
  the parent folder alone.
- **Every matching rule applies**, in order: sections add up, hides add up,
  orders join (first mention wins).
- **Typed sections** (Ghost style: type + variant + props, client draws):
  `row` (`collection` with a templated `props.id`, the item itself left out;
  `endpoint` with `url` answering the endpoint-row contract; a slice 1
  `{kind:"endpoint"}` entry is read as an endpoint row), `related` (an
  endpoint row keyed by the item: `url` with `{{id}}`), `text` (templated
  `body`, or `url` answering `{title?, body}`), `facts` (label/value chips,
  or `url` answering `{facts:[...]}`), and the stock placeholders `chapters`
  and `people` (put the stock chapters / cast there). Unknown types and
  variants are skipped.
- **Stock ids** for `hide` and `order`: metadata, cast, crew, studios,
  chapters, extras, trailers, collections, similar, reviews, seasons,
  moreEpisodes, upNext, mediaInfoBadges, tagline, seerr (aliases: people,
  moreLikeThis, mediaInfo, …).
- **Order**: listed ids first, in that order (every section sharing an id,
  e.g. several collection rows, moves together), then the rest as the style
  had them. Without `order`, sections that place stock ones give the order;
  otherwise server sections follow the stock ones.
- **Templating** `{{id}} {{name}} {{type}} {{year}} {{parentId}}
  {{seriesId}} {{seasonId}} {{libraryId}} {{serverId}}
  {{providerIds.Tmdb}}`, or any top-level scalar item field. URL values are
  percent-encoded; a missing value skips the section rather than calling a
  half-filled URL. In text a missing value is empty.
- **Caching**: answers are cached per user and resolved URL (so per item),
  fresh for `ttlSeconds` (default 15 min), then shown stale while a
  background fetch revalidates and updates the page in place. A failed
  fetch keeps the last answer. Calls go through `server_ui_http.dart`, so the
  token only goes to the media server.
- **Handshake**: `X-Moonfin-UI-Capabilities` gains `detailContent:
  {sections, rowVariants, match, stockSections}`.

| Piece | Where |
|---|---|
| Rules, match, templating, plan, arrange (pure) | `lib/server_ui/detail/detail_content_rules.dart` |
| Per-item loads and the answer cache | `lib/server_ui/detail/detail_content_loader.dart` |
| Page scope, hidden ids for the shared visibility check | `lib/server_ui/detail/detail_content_scope.dart`, `detail_hidden_sections.dart` |
| `text` and `facts` drawings | `lib/server_ui/detail/detail_content_views.dart` |

Upstream hooks (each marked `// server-ui`):

- `item_detail_screen.dart`: the ready page is built inside
  `serverUiDetailScope(item, …)`, which plans the item, starts its loads and
  rebuilds the page when they land. With no rules it builds the stock page.
- `preference/detail_section_layout.dart`: `DetailSectionVisibility.of` adds
  the top details page's hidden ids, so a hide reaches every details style
  (Classic, Modern, Frost, Spotlight, …) through the check they all share.
- `item_detail/classic_detail_content.dart`: `_stopsOf` and
  `_composeSections` lay the server's sections, hides and order over the
  page's own `_SectionSpec`s; rows reuse the stock `_itemRowSpec`, so focus
  chaining and the row look are stock.

Limits: server sections and `order` are drawn by Classic only. Frost (the
TV default) and Modern (the phone default) are tabbed and get the hides,
not the sections yet; that needs a hook per style (a tab or an overview
block each). Several details pages stacked share one hidden-id source (the
top one), so a page under another rebuilding off screen can briefly use the
top page's hides until it is on top again.

## Search answers (`server-driven-search`)

Search is the way out of the curated pages: exact titles still come from
stock search, instantly, and wide questions ("something funny for the kids
tonight", "movies like Whiplash") get a server answer beside them. The client
is agnostic about what answers: today a model-backed endpoint on the home
server (1-4 s), tomorrow anything that speaks the contract in
[`search-answer.md`](search-answer.md).

```jsonc
"search": {
  "answerUrl": "/Curator/SearchAnswer",   // absent: stock search (and Moonbase smart search)
  "method": "GET",                        // or POST with a JSON body
  "minChars": 3, "debounceMs": 400, "cacheSeconds": 120, "timeoutMs": 15000,
  "placement": "above",                   // answer rows above|below the stock rows
  "voice": true,                          // false hides the in-app mic
  "title": "Ask",                         // "still searching" label
  "suggestions": [{"label":"Funny tonight","q":"something funny for the kids"}],
  "suggestionsUrl": "/Curator/SearchAnswer"  // optional, chips for the empty screen
}
```

Top-level `searchAnswerUrl` (slice 1) is a legacy alias for
`search.answerUrl`. The config is read from the manifest's raw JSON in
`search/server_ui_search_config.dart`, so the shared manifest model didn't
change.

Request: `GET answerUrl?q=&userId=&page=&device=&kids=`, or `POST {q,
userId, context:{page, device, kids}}`. `page` is the manifest page the user
came from. Response: `{rev, sections:[…]}`, typed and rendered in order:

| Section | Renders as |
|---|---|
| `{type:"answer", text, title?}` | Text above the next row (a focus stop of its own only when nothing follows) |
| `{type:"row", title, itemIds[]}` | A row of library items through the screen's stock result card (same open/play/long-press) |
| `{type:"row", title, tmdb:[{id,title,year,poster,mediaType,action}], action?}` | Cards from the response's own title/poster; tap runs the card's action, else the row's, else the stock request page (hidden in Kids Mode) |
| `{type:"chips", items:[{label, q} \| {label, action}]}` | A row of pills; `q` runs that search |

The slice 1 `{rows:[{title, itemIds, tmdb}]}` shape is read as row
sections. Unknown section and action types are skipped.

Actions are data: `play` / `openItem` (itemId), `openPage` (manifest page),
`openUrl` (http/https), `launch` (any app link, `package` picks the app),
`endpoint` (url, method default POST, body; shows the reply's `message`),
`search` (q), `request` (tmdb, mediaType). `search/server_ui_search_actions.dart`
runs them; `launch` goes through slice 2's launcher (`serverUiLaunchIntent`,
an explicit VIEW intent with the package) and falls back to opening the URL.

Timing (`search/server_ui_search_answers.dart`, no widgets or HTTP, unit
tested with fake timers):

- The stock view model keeps its own 600 ms debounce and results; the answer
  never holds them up. While it loads, the stock "still searching" line names
  it.
- Answers wait `debounceMs` after the last keystroke; pressing search (or a
  chip) skips the wait and keeps a request already out for the same query.
- A query change cancels the in-flight request (Dio CancelToken) and drops
  its result even if it lands.
- Answers are cached per user + endpoint + query (case-insensitive, LRU 32)
  for `cacheSeconds`, across search screens, so going back is instant.
- When `answerUrl` is set, Moonbase's `/Moonfin/SmartSearch` isn't called
  (one hook in `search_view_model.dart`). Scoped library search stays stock.

Empty screen: suggestion chips from the manifest, replaced by
`suggestionsUrl`'s chips once they arrive. On TV, Down from the field moves
onto them; Up returns.

Voice: the stock in-app mic (speech_to_text, `RECORD_AUDIO`, the
`RecognitionService` `<queries>` entry) already works on Android TV and phone;
Fire TV, Apple TV and Linux have none. Recognized text flows through the
field, so answers follow voice like typing. `voice:false` hides the mic.

Hooks (each marked `// server-ui`): `search_screen.dart` (create/attach/
dispose, submit, `_hasSmart`, All count, pending label, All-tab rows above or
below the stock ones via `_addServerUiRows`, idle chips, Down to the chips,
mic flag) and `search_view_model.dart` (skip smart search).

Later: true streaming (NDJSON sections as they're ready), answer rows on the
group tabs, and tmdb cards in endpoint rows sharing this card.

## Styling slice (branch `server-driven-theme`)

Design tokens, typed component variants and per-instance styles. No widget
trees: the server names a variant and a few typed props, the client's own
widgets draw them. No `theme` (or one with only `motion`) keeps the stock
look; nothing below runs.

| Piece | Where |
|---|---|
| Tokens (`theme.tokens`) | `lib/server_ui/theme/server_ui_tokens.dart` |
| Variants, resolver, `ServerUiStyle.of`, `ServerUiStyleScope` | `lib/server_ui/theme/server_ui_style.dart` |
| Tokens → ThemeSpec / ThemeData adapter | `lib/server_ui/theme/server_ui_theme.dart` |
| Top bar style (bar and item blocks) | `lib/server_ui/theme/server_ui_top_bar_style.dart` |
| `style` / `styleOverrides` / `mediaBar.infoCard` parsing | `lib/server_ui/server_ui_manifest.dart` (`ServerUiStyleRef`) |

**Tokens.** `colors` (background, surface, accent, onAccent, text, textMuted,
focusRing, any built-in theme colour name such as `buttonFocused`, plus
custom names), `radius` (card, button, pill), `spacing` (defaults xs 4 … xl
40), `typography` (title, rowTitle, body, caption: `{size, weight,
letterSpacing}`), `focus` (`ringWidth`, `ringColor`, `scale`; the focus lift
timing stays in `motion`). Bad values are dropped one by one. The slice 1
shorthand (`colors`, `radii`, `typeScale`, … right under `theme`) still
reads; `tokens` wins.

**One adapter.** The user's picked theme stays the base. The controller
calls `serverUiApplyTheme(manifest.theme)`, which sets
`ThemeRegistry.setOverlay(base → serverUiDeriveSpec(base, tokens))`: a
derived ThemeSpec (same id) whose colours, card/chip radius, focus border
and card focus scale come from the tokens, applied before OLED Mode. Slots
that wore the old accent (badges, sliders, focused ink) follow the new one.
Everything reading `ThemeRegistry.active` / `AppColorScheme` follows without
widget edits. `serverUiThemeData()` then adds the type scale (title →
titleLarge/headlineSmall, body → bodyMedium/bodyLarge, caption →
bodySmall/labelSmall), button and chip shapes, `textMuted` as
`onSurfaceVariant`, and a `ServerUiThemeExtension` carrying the resolver. A
server `focus.ringColor` beats the user's Focus Border Color while set.

**Variants.** `theme.components` keys are `<component>` (defaults for all its
variants) or `<component>.<variant>`. Props: `background`, `foreground`,
`border` (`{color, width}` or a colour), `radius`, `padding` (number,
`[v, h]` or `{horizontal, vertical, top, …}`), `height`, `min/maxWidth`,
`opacity`, `iconOnly`, `labelVisibility` (always | focused | never),
`typography` / `fontSize` / `fontWeight`, `position`, and `focused` /
`selected` blocks laid on top in that state. Values may be token paths
(`"colors.accent"`, `"radius.button"`, `"spacing.md"`). Merge order:
`<component>` → `<component>.<variant>` → instance.

**Per instance.** Any component instance (top bar entry, section, detail
action, `mediaBar.infoCard`) may carry `"style": "ghost"` (or
`"button.ghost"`), `"style": {"variant": "ghost", …overrides}`, and/or
`"styleOverrides": {…}`. An instance's variant replaces the caller's default.

**Resolver API** (for slice 2's detail actions):

```dart
ServerUiStyle.of(context).button('primary', instance: action.style)
ServerUiStyle.of(context).card('poster') / .rowTitle() / .mediaBarInfoCard()
// or, with no constructor change, around a stock button:
ServerUiStyleScope(component: 'button', style: action.style, child: …)
```

Every call returns `ServerUiComponentStyle.none` without a theme; every prop
is nullable and null means "keep stock".

**Applied** (thin `// server-ui` hooks):

- Detail action buttons (`detail_action_button_faces.dart`, face only, no
  action logic): `button.primary` for Play, `button.secondary` for the rest,
  in the Frost face (TV default) and the Modern face (pill, circles, phone
  tiles): fill, ink, border, radius, height, label visibility.
- Media bar info card (`media_bar.dart`, `_SlideInfoCard`):
  `mediaBar.infoCard` from the theme with the page's `mediaBar.infoCard` on
  top: fill colour, `opacity` (replaces the user's overlay opacity), radius,
  padding, border, `position` (bottomStart | bottomCenter | bottomEnd) and
  `maxWidth`, so a narrower card leaves the backdrop visible. Banner height
  and peek stay `mediaBar.heightFraction` / `peek`. `overlay` is an alias of
  `infoCard.position`.
- Home row titles (`home_screen.dart`): `row.title` over
  `typography.rowTitle`, capped at 24 px (row headers are sized for ~16).
- Top bar (`expandable_icon_button.dart`, `top_toolbar.dart`): see below.
- Focus ring colour in `userFocusColor()`, the detail buttons and the top
  bar buttons.

**Top bar style.** Plain style properties, no named looks: the server says
what to draw and the app draws it. `theme.components.topBar`:

```jsonc
"topBar": {
  "bar":  {"background": "#33FFFFFF", "radius": 999, "padding": [4, 8],
           "blur": 20, "alignment": "center"},          // start | center | end
  "item": {"showIcon": false, "showLabel": true,        // true | false | "focused"
           "gap": 8, "padding": [0, 24], "radius": 999,
           "fontSize": 16, "fontWeight": 600,           // or "typography"
           "normal":   {"foreground": "#99FFFFFF"},
           "selected": {"foreground": "#FFFFFFFF",
                        "underline": {"height": 3, "color": "colors.accent", "inset": 14}},
           "focused":  {"background": "#FFFFFFFF", "foreground": "#FF111111",
                        "scale": 1.06, "elevation": 6},
           "focusedSelected": {}}
}
```

- State blocks (`background`, `foreground`, `iconColor`, `border`,
  `underline {height, color, inset}`, `scale`, `elevation`, `fontWeight`)
  stack: `normal`, then `selected` (the current page), then `focused`, then
  `focusedSelected`. The icon follows `foreground` unless `iconColor` is set;
  the underline's colour defaults to the foreground.
- Any prop left out keeps the stock value, so no `topBar` is today's bar:
  labels open on focus, the current page gets a subtle tint and a
  full-strength icon. A bar `background` of `transparent` drops the bar.
- An entry always keeps its icon or its label.
- A top bar entry's own `styleOverrides` (or `style` object) is an `item`
  block laid over this one for that entry, e.g.
  `{"selected": {"foreground": "colors.accent"}}`.
- Examples: the example manifest carries `topBar.roxy`, `topBar.fireTv` and
  `topBar.appleTv` (unused; copy one into `topBar`). Fire TV style is text
  labels, no icons, no bar fill, a bold accent underline on the current page
  and white text on focus; Apple TV style is labels on a centered,
  translucent, blurred pill bar with the focused entry a lifted white pill.
- `preset` (`roxy`, `fireTv`, `appleTv`) is a deprecated alias that expands
  to those same example blocks, with the object's own `bar` / `item` on
  top. The earlier `indicator`, `showIcons`, `showLabels`,
  `pillBackground`, `centered` and `topBar.pill` are gone.
- Tabline and Atlas styles keep their own look.

**Not yet:** `card.poster` / `card.landscape` resolve, and cards read only
their `labelVisibility` (see below; artwork follows `radius.card` through
the theme); per-row `style` on sections
parses but Home rows don't map back to their section yet; the Marquee
detail face and the classic (non-modern) detail tiles are untouched; page
`cardStyle` / `limit` are still parsed only.

## TV design pass (branch `roxy-tv-design`): Apple TV look, stable layout

The full tvOS look is `example-appletv-theme.json` (copy its `theme` into a
manifest). Every part of it is a plain style value; absent, Home, cards and
the banner draw as before. Lengths are TV canvas units (the app lays out
1150 wide and scales to the panel; ×1.67 for 1080p pixels).

| Value | What it does | Where |
|---|---|---|
| `tokens.focus.lift {scale, shadow {blur, y, color \| opacity}, sheen}` | The focused card grows (a transform), casts a soft shadow and gets a light across its top. Painted inside the card, fading with focus. | `theme/server_ui_focus.dart`, hook in `media_card.dart` |
| `tokens.focus.ring: "none"` (or `ringWidth: 0`) | No outline on a focused card. | `media_card.dart` (`showBorder`) |
| `components["card.poster" \| "card.landscape"].labelVisibility` | `focused`: titles under cards show only on the focused card, fading; their room is kept so rows don't change height. `never`: hidden, room kept. | `serverUiCardLabel` |
| `components.row {focusWiden, focusDetails}` | `focusWiden: false` keeps a focused card its own width (no widening that pushes neighbours); `focusDetails: false` drops the panel/band under a focused row. | `layout/row_look.dart`, hook in `home_row_look.dart` |
| `components["row.<rowType>"].cardAspect` | Above 1.2 draws landscape thumbs (e.g. `row.resume`, `row.nextUp` at 1.78 for continue watching). | `serverUiRowImageType`, hook in `home_row_card_image.dart` |
| `components.mediaBar.scrim {bottom, start}` | Gradients in `colors.background` over the banner backdrop (bottom and leading edge), so the info and the peeking row read on any artwork. | `layout/media_bar_scrim.dart`, hook in `media_bar.dart` |
| `motion.scrollMs` | How long Home scrolls between rows and to the top bar (default: the user's navigation speed, ~150 ms, which reads as a jump). | `home_screen.dart` (`_focusHandoffDuration`) |

**Layout that doesn't move** (no theme needed):

- A loading media row draws Home's skeleton cards at the loaded row's
  height, title inset, top padding and first-card inset, instead of the
  generic spinner row (another inset, another height, no slots). The rows
  list measures it as loaded, so nothing below it moves when it fills
  (`layout/stable_layout.dart`, `serverUiLoadsAsMediaRow`).
- Cards that wait their turn in the TV build queue (`StaggeredBuild`, three
  a frame) already hold their width; they now fade in over 180 ms instead
  of popping (`serverUiFadeInDeferred`).
- Focus moving along a row rebuilds only the two cards involved.

**A sized banner** (`mediaBar.heightFraction`, `layout/media_bar_slots.dart`;
found on a 1080p Android TV emulator):

- The logo sits on the info card, both anchored bottom-start. The info
  card takes its own height; the logo gets what's left between the top
  bar and the card (at most 120; pass 2: never hidden, 44 at least), so the logo never runs
  under the top bar and the card never covers it. A page needs roughly
  `heightFraction` 0.7 or more with `peek` for the logo to show; the
  default and the example home page are now 0.72 (was 0.62).
- The backdrop fades into the page over its lower 45% on TV too (the stock
  fade was desktop only, so TV showed a hard edge).
- `mediaBar.scrim` draws in the page's actual background colour, so there's
  no step where the banner meets the rows.

**Top bar clock.** The centered bar keeps room for the clock's measured
width (its widest time in its own style) instead of a flat 96, so a full
bar no longer runs under the clock (`layout/top_bar_room.dart`).

**Canvas.** Screens must read the TV design canvas (1150 wide), which
`TvUiScale` provides inside `MediaQuery`; test/support's `tvAppBuilder`
puts its MediaQuery outside the canvas, so screens under it see the
panel's size. The TV screenshot harness uses the app's own order and
renders at dpr 1 (1920x1080) and dpr 2 (960x540 logical, a density-320
Android TV); both must give the same picture.

**Checks.** `test/server_ui/tv_screens/` renders the real app in TV mode at
1920×1080 with sample data, local images and the app's fonts:
`tv_screenshots_test.dart` writes PNGs per look (`TV_SHOTS_DIR=… flutter
test …`), `tv_popin_test.dart` records per-frame boxes across cold start,
banner slides, focus moves and page switches and lists every jump (moves
of ≤2 frames), and `tv_layout_stability_test.dart` asserts a late page
keeps its skeleton geometry, images change no card's box, and a focus move
rebuilds at most two cards.

## TV design pass 2 (branch `roxy-tv-design-2`): details, badges, home videos

More plain values on `theme.components`, all in `example-appletv-theme.json`
and the schema. Absent, everything draws as before.

| Value | What it does | Where |
|---|---|---|
| `card.badges {favorite, watched, progress}` (and `card.poster` / `card.landscape` `.badges` on top) | `favorite: false` drops the heart; `watched: "corner"` (stock), `"focused"` (a check only on the focused card, fading in) or `false`; `progress: false` drops the resume bar. | `layout/card_badges.dart`, hook in `media_card.dart` |
| `card.rules [{match {itemTypes, tags}, aspect, fit, fill, labelVisibility, subtitle, titleAfter}]` | Looks chosen by what the card shows; the first match wins. Home videos (`Video`): `aspect 1.78`, `fit "contain"` + `fill "blur"` (a 4:3 camcorder frame sits whole in a 16:9 card on a blurred copy of itself, never stretched), `labelVisibility "always"`, `subtitle "date"` ("May 9, 1997"), `titleAfter " - "` (the title drops the date it starts with). A match key the client doesn't know never matches. | `layout/card_rules.dart`, hooks in `media_card.dart`, `home_row_card_image.dart`, `home_screen.dart` |
| `mediaBar.scrim.vignette` | Darkens the corners a little; steadies a soft frame at full bleed. The scrim now fades out with the backdrop, so the banner ends on whatever the page draws below it (no step on the home backdrop). | `layout/media_bar_scrim.dart`, `media_bar.dart` |
| `detail.backdrop {fullBleed, scrim {bottom, start, vignette}}` | Frost details: the artwork fills the screen (a home video's own frame when it has no backdrop, cover-cropped) under scrims in the page colour. | `layout/detail_look.dart`, hook in `frost_detail_content.dart` |
| `detail.frame {background, radius}` | The panel behind the overview; `"transparent"` / `0` drops it. | same |
| `detail.title {logo, logoHeight, logoWidth, size, dateFor}` | A large logo (150×560 box, bottom-start) or text title; `dateFor: ["Video"]` prints the full date under the title (and `titleAfter` from the card rule trims it out of the title). | same |
| `detail.ratings.inline` | Ratings in the metadata line, unboxed, with a star icon (not a ★ glyph). | same, `rating_display.dart` |
| `detail.buttons` / `detail.tabs` `{align: "start", background}` | tvOS pills left-aligned under the metadata; `"transparent"` drops the platter. | same |

**From the emulator run** (1080p Android TV, software rendering):

| Finding | Change |
|---|---|
| Top bar backdrop blur cost ~11 ms a frame on page cycling and search | The Apple TV example drops `topBar.bar.blur` for a dense translucent fill (`#B81C1C1F`) with brighter idle labels (`#E0FFFFFF`), which also fixes grey labels over bright art. A theme that keeps `blur` gets the bar on its own layers (`RepaintBoundary` around and inside the `BackdropFilter`). |
| Banner work per frame | The banner scrim is its own cached layer; the backdrop was already decoded at display width (`memCacheWidth`). |
| Focused card hard to find on dark art | `focus.lift.ring {width, color}` (a tight edge on the artwork, lifted with it) and `focus.lift.glow {blur, color}`; the example uses a 2 px 70% white ring and a faint glow. |
| Banner with no title, last overview line cut | A sized banner's logo (or text title) never hides: short of room it keeps 44 high. The overview sizes to whole lines at the scaled text size (forced strut). |
| Details with no backdrop were a black void | Full-bleed details fall back to the item's own image: a home video's frame as is, a poster blurred and dimmed into a wash (decoded small). The example's text title is 52, never uppercased. |
| Top bar over details | `detail.topBar: false` hides it on TV (the example does); Back returns. |
| Switching back to Home from Home Videos or Shows showed the old page's banner for ~1.4 s, then the rows snapped ~42 px | The banner keeps each page's own slides (by page key) for the session and never shows another page's; a page it hasn't loaded shows the loading slot, sized like the banner (its focus border inside the slot), so the rows never move. |
| `detailContent` ignored on Premiere (synced user setting) | Premiere and Stage take the rule's rows, hides and order as their own sections, and a matched item with no backdrop gets its own image behind the title. `detail.style` (TV only) pins the details layout by style name whatever the user picked; both examples pin `frost`. |
| Keyboard Up went to chip 0 | Up from the top row picks the chip above by position; with nothing measured, the chip at the same share of the width, never the remembered one. |
| Native keyboard ignored when signed out | The keyboard style (and prefer-system-IME) is written device-wide as well as per account, so the server list and sign-in use it. |

**Focus.** With `focus.lift.scale`, a focused card grows from its centre
(not its bottom edge), and the room it grows into is split evenly above and
below the row, constant whether a card is focused or not, so rows never move
(`serverUiLiftAbove`). A focused card's title (labelVisibility `focused`)
shows on one line up to 1.6× the card's width, overhanging its neighbours,
and fades at the end when even that is short; no relayout.

**UI audit P0s (pass 4).** All plain style values; absent, the stock look.

| Value | What it does |
|---|---|
| `button.<variant>.scale`, `.shadow {blur, y, color}`, `.monochrome` | Per state (put them in `focused`): the focused detail button grows (1.05) and casts a soft shadow in place of the stock outline glow; `monochrome` draws every icon in the foreground colour, active ones too (no red heart). |
| `detail.buttons.max` | Buttons beside the primary capsule (Play / Resume / Play on Netflix); the rest go behind "...". |
| `detail.buttons.more: "sheet"` | "..." opens a centred action sheet over the blurred page (capsules in `button.secondary`'s look) instead of the More Actions card. |
| `button.secondary.focused` | Also the focus of every Material button (dialogs, the Watch Party lobby, the offline page): that fill and ink, no outline. |
| `focus.lift.press {scale, brighten}` | OK on a focused card dips it (0.96) and brightens it for a beat; the key still reaches the card. |
| colour pairs | A derived ink that no longer reads on its fill (white focused chip, white text) becomes `onAccent`, or black or white, unless the server set it. |
| `typography.scale` | Every text in the app this much larger, on top of the user's size. The Apple TV example uses 1.15: captions 12 → 23 px, body 15 → 29 px at 1080p. |
| `mediaBar.arrows: false`, `mediaBar.dots: "plain"` | No banner arrows; small dots with no pill. |
| `mediaBar.textAfterArt` | A slide's text waits (at most 1.5 s) for its art, then fades in. |
| `card.fadeInMs` | Card artwork fades in when it arrives. |

**Phone audit P1s (pass 5).** Also plain values, also stock when absent;
the findings are in the phone audit (`phone-shots/AUDIT.md`).

| Value | What it does |
|---|---|
| `topBar.placement` | Where the navigation sits: `"top"`, `"bottom"`, `"left"`, or per form factor (`{"mobile": "bottom"}`). It stands in for the user's navbar setting while it applies (the setting is kept). A bottom bar is a phone's: the manifest's entries as icon + label cells, the selected one filled, the profile as the last "You" cell. |
| `topBar.maxTabs` | Entries the bottom bar holds (1-6, stock 4). |
| `topBar.bar.background` | Also the bottom bar's fill, laid on the page background. |
| `topBar.bar.fadeEdges` | The top pill fades at an end it can still scroll to. Any manifest's top bar also scrolls the selected entry to the middle, so the page you're on is never past the edge. |
| `topBar.item.normal` / `.selected` | Unchanged values; the Apple TV example now dims the others (`#99FFFFFF`) and fills the selected one (`#2EFFFFFF`). |
| `mediaBar.ratings.inline` | Banner ratings on one line, the source after the score. |
| `typography.scale` | May be per form factor (`{"tv": 1.15}`); phones keep Dynamic Type. |

Not a value: on a phone, a theme's banner info card with little padding of
its own is lifted until its text ends 8 dp above the slide dots.

Not values, but on with any manifest: an unreachable server (no connection,
a timeout, 404/502/503/504) shows "Can't reach your server" with Try Again
and Back on the details page, and Back leaves the page rather than the
app; endpoint rows keep the order first shown this session (titles added
go last); the cached manifest is picked up on the first route if the
session settled its account after its last event (offline sign-in), so the
server's top bar shows instead of the stock tabs.

**Frost and `detailContent`.** Frost (the TV details screen) now shows a
matched rule's item rows (`Same event`, `More from this year`) as a tab of
their own, after Overview; with more than one row a segmented picker switches
them. Video-only rows draw 16:9 tiles, four across.

**Home videos.** A page whose `mediaBar.itemTypes` is `["Video"]` gets a
banner of the videos' own frames (no logos: the name as a large text title,
year and tags as metadata, the overview), the same fade. The banner now
reloads when Home opens on a page with banner titles of its own, instead of
keeping the last page's slides. `example-manifest.json`'s home-videos page
is `heroRows` with such a banner; its first `detailContent` rule gives a
Video's details `Same event` and `More from this year` and hides cast,
similar and media badges.

**Layout.** Returning to a page no longer dips its first row 7 px for a
frame: the measured title band of each first row is kept (per theme)
instead of only the last one.

**TV keyboard** (`packages/custom_tv_text_field_fork`): Up from a key goes
to the key above (nearest by x when rows differ in length) and Up from the
top row to the nearest suggestion chip, not the first; while the keyboard is
up it holds the remote's keys even when focus slips behind it. With the
system (Native) keyboard the add-server dialog no longer eats Backspace,
Space or Select, so typed text arrives; the session ends when the IME hides
itself. The dialog moves up just enough to clear the on-screen keyboard
(measured) and comes back down when it closes.

**Sign-in pages (pass 6).** The screens before Home (server list, adding a
server, Who's watching, Sign In with Quick Connect or Password, waiting and
errors) take a theme too, though nothing has been fetched when they show.
Signed out, the controller applies the last manifest theme the device saw
(for that server, else any; kept in preferences when a manifest is applied
signed in), else the bundled `assets/server_ui/signin-theme.json`: a `theme`
block in the same schema (Roxy's burgundy `#74162B` to `#3A0714`, gold
`#D4A64A`, cream `#F3E6C8`), so a server's theme replaces it without an app
change. `components.signIn` holds the pages' own plain values (gradient,
`art`/`blur`/`dim` for the last banner art behind them, title and wordmark
size, the code's colour, size and spacing, the primary capsule's colours, the
error colour); every one is optional and a theme without the block still
restyles the pages from its tokens.

With a look the pages are full screen on a soft backdrop (the last banner
art, blurred and dimmed into the theme's colour, else the gradient) with no
card or close button: the wordmark, a large title, a segmented Quick
Connect / Password switch, the code large and widely spaced (tabular
figures) with a breathing "Waiting…", one primary capsule and quiet text
buttons (44 dp targets, pass 4's lift on focus). An approved code turns into
a check, holds a beat, and the page fades out into Home. Server tiles are
large with the server's name; Add Server is a plain secondary row (the
primary capsule when there is nothing else). Adding a server fills the
screen with Cancel under it. Errors are a soft note, not red text. Code:
`lib/server_ui/signin/` (`signin_look.dart`, `signin_widgets.dart`, and
`login_look.dart` / `server_select_look.dart`, parts of their screens);
hooks marked `// server-ui` in the auth screens, `login_scaffold.dart`, the
controller and `main.dart`. Without any theme (an empty bundled file) the
stock pages are unchanged.

**Roxy in a browser (PWA).** The same app builds for the web:

    flutter build web --release \
      --dart-define=ROXY_DEFAULT_SERVER=/jf \
      --dart-define=ROXY_UI_PROXY=/ui

Serve `build/web` over HTTPS with the media server proxied at `/jf/` and
the UI (manifest) server at `/ui/`, both on the page's origin
(`lib/server_ui/web/roxy_web.dart`):

- `ROXY_DEFAULT_SERVER`: the media server a fresh browser connects to on
  its own, once per page load, skipping Add Server for its Sign In (Quick
  Connect first). A path resolves against the page; `?server=` on the page
  URL overrides it; `config.json`'s `defaultServerUrl` may be a path too.
- `ROXY_UI_PROXY`: the user's `manifestUrl` stays as configured; any URL the
  manifest layer fetches (the manifest, endpoint rows, provider links,
  search and detail endpoints) on an origin other than the page's or the
  media server's goes through `<page>/ui/` with its path and query kept, so
  `http://ui-host:8097/layout.json` is fetched as `<page>/ui/layout.json`.
  The media server's token is sent only under its own path (`/jf/`).
- A phone-sized browser (shortest side under 600) is the mobile form
  factor, and takes the manifest's `topBar.placement` bottom bar.
- `web/manifest.json`, `index.html` and the icons are Roxy's
  (`tools/branding/generate_roxy_icons.py --web`); CanvasKit loads from
  `build/web/canvaskit/`, so nothing comes from a CDN.

**No setup wizard.** Roxy never runs Moonfin's first-run wizard (a re-run
from Settings still does); its questions keep the app's per-device defaults
(top bar on TV, bottom tab bar on phones, `topBar.placement` deciding where
the manifest says). A theme's `components.defaults` (`homeRows`,
`detailStyle`, `mediaBar`, `topBarStyle`, `bottomBarStyle`, `sidebarStyle`;
one value or a map by form factor) stands in for those defaults until the
user picks their own (`lib/server_ui/layout/pref_defaults.dart`, hooks in
`UserPreferences.get` and `SetupWizardGate.shouldRun`).

## Testing

`test/server_ui/detail_content_rules_test.dart` covers `detailContent`
parsing, matching, templating, plan merging, arranging, the Classic label
mapping and the answer TTL.

`test/server_ui/server_ui_search_test.dart` covers the search config
(aliases, defaults, the example), answer and action parsing, and the
debounce / cancel / cache / timeout rules with fake timers.

`test/server_ui/server_ui_theme_test.dart` covers token parsing and
fallbacks, the resolver (variants, instances, states, token paths), the
ThemeSpec / ThemeData adapter, the registry overlay, `ServerUiStyle.of` with
scopes, and the top bar style (state stacking, underline, bar, entry
overrides, the `preset` alias matching the example blocks).

`test/server_ui/server_ui_manifest_test.dart` covers parsing (both page and
top bar shapes, shorthands, unknown/malformed skipping, schema rejection),
section mapping, the example manifest, banner defaults and the cache round
trip. `test/server_ui/detail_actions_test.dart` covers match rules,
templates, action parsing, rule order, primary/hide resolution, provider
links, button style variants and the example's Netflix rule on TV, phone
and without the app. The example validates against the schema (JSON Schema
2020-12, e.g. `python -m jsonschema` / `check-jsonschema`).

`test/server_ui/signin_pass6_test.dart` covers the sign-in theme's
resolution (bundled, remembered per server and for any server, forgotten)
and the look's derivation and clamping.
`test/server_ui/tv_screens/signin_screenshots_test.dart` captures the
pre-Home screens on a TV and a phone (`SIGNIN_LOOK=stock|cached`,
`SIGNIN_BEFORE=1` for the stock pages).

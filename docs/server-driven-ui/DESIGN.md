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
  "layouts":["heroRows","rows"]}
```

The server should only send what the client lists; the client still skips
anything else. A manifest with a newer `version` than the client speaks is
rejected whole and the cached copy stays. Slice 2 adds `installedProviders`
and `watchNext` to the handshake (see below).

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
    "home":   {"mediaBar":{"heightFraction":0.62,"peek":true},
               "sections":[{"type":"row","variant":"resume"}, …]},
    "movies": {"layout":{"template":"heroRows"},
               "mediaBar":{"itemTypes":["Movie"]},
               "sections":[
                 {"type":"row","variant":"collection","props":{"id":"…","title":"Picks"}},
                 {"kind":"pluginDynamic","pluginSource":"genres","pluginSection":"genre","pluginAdditionalData":"…"},
                 {"kind":"endpoint","url":"/Curator/Rows/movies","ttlSeconds":3600}]}
  },
  "detail":   [{"match":{…},"actions":[…],"hideButtons":[…],"sections":[…]}],   // slice 2
  "providers":[{"id":"netflix","package":"com.netflix.ninja","urlTemplate":"…"}], // slice 2
  "searchAnswerUrl": "/Curator/SearchAnswer",                                    // slice 3
  "theme": {"tokens":{"colors":{},"radius":{},"spacing":{},"typography":{},"focus":{}},
            "motion":{"durationMs":220,"curve":"easeOutCubic","focusScale":1.06,
                      "mediaBarTransition":"crossfade"},
            "components":{"button.primary":{…},"button.ghost":{…},
                          "topBar":{"preset":"roxy"}}}                          // styling slice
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

Banner: while a manifest page is active the media bar defaults to 62% of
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

Still open: `launch` with `package`; tmdb-only cards in endpoint rows.

## Slice 2: detail actions and content, providers

- `detail[]` rules. `match` is a declarative object (AND across fields, OR
  within a list): `itemTypes`, `tags`, `libraryIds`, `providerId` (a key in
  the item's ProviderIds, e.g. `{"Netflix":"81644889"}`, written by the
  curator through the item-update API). Every matching rule applies in order.
- `actions[]`: `{id, label, icon, kind: play|launch|request|endpoint, url
  with {id} {providerId} {tmdb} {imdb} {name}, package, provider, primary,
  style}`, rendered as extra entries next to the `DetailButton`s in
  `item_detail/detail_action_buttons.dart` so the stock order/hide settings
  still apply. `hideButtons` hides stock ones. `request` reuses
  `seerr_request_action.dart`.
- `sections[]` on detail pages reuse the row components.
- **Installed-app detection for launches.** There is no cross-vendor
  standard for "which streaming apps are installed"; Fire TV's catalog
  integration and Google TV's Engage / Watch Next are platform-owned. The
  portable practice:
  1. The server sends candidate `providers: [{id, package, urlTemplate}]`.
  2. The client checks each by resolving the deep-link intent with
     `PackageManager.resolveActivity` (or `getLaunchIntentForPackage`). On
     Android 11+ this needs `<queries>` entries in the Android manifest: a
     `<package>` per known provider, or an `<intent>` for `ACTION_VIEW` on
     the https hosts we launch. (`QUERY_ALL_PACKAGES` is not needed.)
  3. The client reports `installedProviders: [ids]` in the capability
     header, so the server can tailor the manifest, and still hides any
     `launch` action whose provider isn't installed.
  4. Best effort: read Android TV Watch Next entries
     (`TvContractCompat.WatchNextPrograms`, needs `READ_TV_LISTINGS`, which
     non-system apps often can't get on Google TV) and report them, so the
     server can fold "continue in <app>" rows in.
  Launching uses an explicit `Intent(ACTION_VIEW, uri).setPackage(pkg)`
  through a small method channel (url_launcher can't target a package).

## Slice 3: agnostic search answers

`searchAnswerUrl` (relative resolves to the media server) replaces the
hard-coded `/Moonfin/SmartSearch` call in `search_view_model.dart` (~558)
when set. Contract: `GET ?query=&userId=&limit=` → `{rows:[{title,
itemIds[], tmdb[]}]}`, the same as endpoint rows, cached per query with a
short TTL.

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
| Top bar presets (roxy, fireTv, appleTv) | `lib/server_ui/theme/server_ui_top_bar_style.dart` |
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
ServerUiStyle.of(context).card('poster') / .rowTitle() / .mediaBarInfoCard() / .topBarPill()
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

**Top bar presets.** `theme.components.topBar = {"preset": …, showIcons,
showLabels, indicator: tint|underline|pill|none, pillBackground, centered}`:

- `roxy` (default): today's look; labels open on focus; the current page
  gets a subtle tint and a full-strength icon.
- `fireTv`: text labels always, no icons, no bar fill; the current page is
  bold with an accent underline; focus turns text white.
- `appleTv`: labels only, centered on a translucent pill bar; the focused
  entry is a white pill with dark text, lifted slightly (1.06); the current
  page, unfocused, is brighter text.

`topBar.pill` (`background`, `foreground`, `focused`, `selected`, `iconOnly`,
`labelVisibility`) tunes colours on top of any preset, and each top bar entry
may carry its own `style` / `styleOverrides`. Tabline and Atlas styles keep
their own look.

**Not yet:** `card.poster` / `card.landscape` resolve but no card reads them
(cards follow `radius.card` through the theme); per-row `style` on sections
parses but Home rows don't map back to their section yet; the Marquee
detail face and the classic (non-modern) detail tiles are untouched; page
`cardStyle` / `limit` are still parsed only.

## Testing

`test/server_ui/server_ui_theme_test.dart` covers token parsing and
fallbacks, the resolver (variants, instances, states, token paths), the
ThemeSpec / ThemeData adapter, the registry overlay, `ServerUiStyle.of` with
scopes, and the top bar presets.
`test/server_ui/server_ui_manifest_test.dart` covers parsing (both page and
top bar shapes, shorthands, unknown/malformed skipping, schema rejection),
section mapping, the example manifest, banner defaults and the cache round
trip.

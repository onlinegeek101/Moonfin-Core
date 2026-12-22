// server-ui: the versioned UI manifest a server can send to drive the top bar,
// the pages and (later) detail actions and theme tokens.
//
// Pure Dart, immutable models, no Flutter imports, so it can be unit tested
// without a binding. Parsing is lenient: anything the client does not
// understand (an unknown section type or variant, a malformed item) is
// skipped rather than failing the whole manifest, the core SDUI rule that
// keeps old clients working against newer servers. The manifest is purely
// declarative: it says what to show, never how. See
// docs/server-driven-ui/DESIGN.md.

import 'dart:convert';

import 'actions/detail_rules.dart';
import 'detail/detail_content_rules.dart';

/// The manifest schema version this client speaks. A manifest with a higher
/// version is rejected whole (feature stays on the cached copy, or off).
const int serverUiSchemaVersion = 1;

/// What this client can render, sent to the server for capability
/// negotiation so it only sends supported components.
class ServerUiCapabilities {
  const ServerUiCapabilities._();

  /// Dynamic row variants on top of the stock home row types.
  static const dynamicRowVariants = <String>[
    'collection',
    'genre',
    'playlist',
    'server',
    'custom',
  ];

  static const actionTypes = <String>['navigate', 'launch'];
  static const navigateTargets = <String>[
    'page',
    'search',
    'settings',
    'library',
    'item',
  ];

  /// [installedPackages] are the manifest's provider packages found on the
  /// device, [installedProviders] the providers they belong to, so the server
  /// can leave out actions for apps that aren't there.
  static Map<String, Object> describe(
    Iterable<String> builtinRowVariants, {
    Iterable<String> installedPackages = const [],
    Iterable<String> installedProviders = const [],
  }) => {
    'schemaVersion': serverUiSchemaVersion,
    'components': {
      'hero': ['mediaBar'],
      'row': [...builtinRowVariants, ...dynamicRowVariants],
    },
    'actions': {'types': actionTypes, 'navigate': navigateTargets},
    'detail': {
      'actions': serverUiDetailActionTypes,
      'match': serverUiDetailMatchKeys,
      'templates': true,
      'providerLinks': true,
    },
    'installedProviders': [...installedProviders],
    'installedPackages': [...installedPackages],
    'layouts': ['heroRows', 'rows'],
    'detailContent': serverUiDetailContentCapabilities(),
  };
}

/// An action as data. Slice 1 runs `navigate` and `launch` (url only);
/// `request` and `endpoint` parse so the schema is stable, and are ignored.
class ServerUiAction {
  const ServerUiAction({
    required this.type,
    this.target,
    this.id,
    this.url,
    this.package,
    this.method,
  });

  /// navigate | launch | request | endpoint
  final String type;

  /// For navigate: page | search | settings | library | item.
  final String? target;

  /// Page id, library id or item id, depending on [target].
  final String? id;
  final String? url;
  final String? package;
  final String? method;

  bool get isNavigate => type == 'navigate';
  bool get isLaunch => type == 'launch';

  /// Accepts, in order of preference:
  /// - an `action` object `{type, target, id, url, package, method}`;
  /// - a `target` object `{kind: page|search|settings|library|item|url,
  ///   page, libraryId, itemId, url, package}`;
  /// - a `target` string shorthand: `page:<id>`, `search`, `settings`,
  ///   `library:<id>`, `item:<id>`, or an http(s) URL.
  static ServerUiAction? parse(Object? action, {Object? target}) {
    if (action is Map) {
      final type = _str(action['type']);
      if (type == null) return null;
      return ServerUiAction(
        type: type,
        target: _str(action['target']),
        id: _str(action['id']),
        url: _str(action['url']),
        package: _str(action['package']),
        method: _str(action['method']),
      );
    }
    if (target is Map) {
      final kind = _str(target['kind']);
      if (kind == null) return null;
      if (kind == 'url') {
        final url = _str(target['url']);
        return url == null
            ? null
            : ServerUiAction(
                type: 'launch',
                url: url,
                package: _str(target['package']),
              );
      }
      return ServerUiAction(
        type: 'navigate',
        target: kind,
        id:
            _str(target['page']) ??
            _str(target['libraryId']) ??
            _str(target['itemId']) ??
            _str(target['id']),
      );
    }
    final t = _str(target);
    if (t == null) return null;
    if (t.startsWith('http://') || t.startsWith('https://')) {
      return ServerUiAction(type: 'launch', url: t);
    }
    final colon = t.indexOf(':');
    if (colon < 0) return ServerUiAction(type: 'navigate', target: t);
    return ServerUiAction(
      type: 'navigate',
      target: t.substring(0, colon),
      id: t.substring(colon + 1),
    );
  }
}

/// A per-instance style: which variant of the component to draw, plus inline
/// overrides. Any component instance can carry one, written as
/// - `"style": "ghost"` (a variant name, or a full key like `"button.ghost"`),
/// - `"style": {"variant": "ghost", "radius": 4}` (variant plus overrides),
/// - `"styleOverrides": {"background": "colors.surface"}` (overrides only).
/// Override values may reference tokens by path (`"colors.accent"`). The
/// styling slice resolves it against `theme.components`.
class ServerUiStyleRef {
  const ServerUiStyleRef({this.variant, this.overrides = const {}});

  final String? variant;
  final Map<String, Object?> overrides;

  bool get isEmpty => variant == null && overrides.isEmpty;

  /// Reads `style` / `styleOverrides` off an instance's JSON. Null when it
  /// has neither.
  static ServerUiStyleRef? fromInstance(Map<Object?, Object?> json) =>
      parse(json['style'], overrides: json['styleOverrides']);

  static ServerUiStyleRef? parse(Object? style, {Object? overrides}) {
    String? variant;
    final merged = <String, Object?>{};
    if (style is String) {
      variant = _str(style);
    } else if (style is Map) {
      final m = _map(style)!;
      variant = _str(m['variant']);
      merged.addAll(m..remove('variant'));
    }
    merged.addAll(_map(overrides) ?? const {});
    final ref = ServerUiStyleRef(variant: variant, overrides: merged);
    return ref.isEmpty ? null : ref;
  }
}

/// One top bar entry. List order is left-to-right.
class ServerUiNavItem {
  const ServerUiNavItem({
    required this.id,
    required this.label,
    required this.action,
    this.icon,
    this.style,
  });

  final String id;
  final String label;
  final String? icon;
  final ServerUiAction action;

  /// Per-instance look: an `item` block over `theme.components.topBar`.
  final ServerUiStyleRef? style;

  static ServerUiNavItem? parse(Object? json) {
    if (json is! Map) return null;
    final id = _str(json['id']);
    final label = _str(json['label']);
    final action = ServerUiAction.parse(json['action'], target: json['target']);
    if (id == null || label == null || action == null) return null;
    return ServerUiNavItem(
      id: id,
      label: label,
      icon: _str(json['icon']),
      action: action,
      style: ServerUiStyleRef.fromInstance(json),
    );
  }
}

/// How a section entry is written.
enum ServerUiSectionForm {
  /// A Moonbase `homeSections` entry, as the stock app syncs them
  /// (`{type, kind, pluginSource, pluginSection, pluginAdditionalData, ...}`).
  homeSection,

  /// A typed component from the client registry: `{type, variant, props}`.
  component,

  /// `{kind: "endpoint", url, title, ttlSeconds}`. Parsed; rendered in a
  /// later slice.
  endpoint,
}

/// One section of a page. Kept as declarative data; the Flutter side maps it
/// onto the stock home row machinery with a pure function.
class ServerUiSection {
  const ServerUiSection({
    required this.form,
    required this.json,
    this.type,
    this.variant,
    this.props = const {},
    this.style,
  });

  final ServerUiSectionForm form;

  /// The entry as sent, for the homeSection form (fed to
  /// `HomeSectionConfig.fromJson`) and for forward compatibility.
  final Map<String, Object?> json;

  /// Component form only.
  final String? type;
  final String? variant;
  final Map<String, Object?> props;

  /// Per-instance look (`style` / `styleOverrides`).
  final ServerUiStyleRef? style;

  String? prop(String key) => _str(props[key]);

  static ServerUiSection? parse(Object? raw) {
    final json = _map(raw);
    if (json == null) return null;
    if (_str(json['kind']) == 'endpoint') {
      if (_str(json['url']) == null) return null;
      return ServerUiSection(form: ServerUiSectionForm.endpoint, json: json);
    }
    final variant = _str(json['variant']);
    if (variant != null) {
      final type = _str(json['type']);
      if (type == null) return null;
      return ServerUiSection(
        form: ServerUiSectionForm.component,
        json: json,
        type: type,
        variant: variant,
        props: _map(json['props']) ?? const {},
        style: ServerUiStyleRef.fromInstance(json),
      );
    }
    if (_str(json['type']) == null && _str(json['kind']) == null) return null;
    return ServerUiSection(form: ServerUiSectionForm.homeSection, json: json);
  }
}

/// A page's banner (media bar). Height and peek defaults apply only while a
/// manifest is active, so stock behaviour is untouched otherwise.
class ServerUiMediaBar {
  const ServerUiMediaBar({
    this.enabled,
    this.heightFraction = defaultHeightFraction,
    this.peek = true,
    this.overlay = 'bottomStart',
    this.infoCard,
    this.sourceType,
    this.collectionIds = const [],
    this.libraryIds = const [],
    this.itemTypes = const [],
  });

  /// About 72% of the screen: room for the logo above the info card, with
  /// the first row peeking below.
  static const defaultHeightFraction = 0.72;

  /// false hides the bar on this page, true/null follows the user's mode.
  final bool? enabled;
  final double heightFraction;
  final bool peek;

  /// Where the info card sits: bottomStart, bottomCenter or bottomEnd.
  /// Alias of `infoCard.position`.
  final String overlay;

  /// The page's info card look: `{position, opacity, maxWidth, style,
  /// styleOverrides, ...}` over `theme.components["mediaBar.infoCard"]`.
  /// Null keeps the theme's (or stock) card.
  final ServerUiStyleRef? infoCard;

  /// Content overrides. Parsed; applied in slice 2 (media bar repository).
  final String? sourceType;
  final List<String> collectionIds;
  final List<String> libraryIds;
  final List<String> itemTypes;

  /// Whether the page picks its own banner titles.
  bool get hasContent =>
      libraryIds.isNotEmpty || collectionIds.isNotEmpty || itemTypes.isNotEmpty;

  /// Library collection types that can hold [itemTypes].
  List<String> get collectionTypes => {
    for (final t in itemTypes)
      ?switch (t) {
        'Movie' => 'movies',
        'Series' || 'Episode' => 'tvshows',
        'Video' => 'homevideos',
        'MusicVideo' => 'musicvideos',
        _ => null,
      },
  }.toList();

  /// Signature of the content fields, for the banner's cache key.
  String get contentKey =>
      '${libraryIds.join(',')};${collectionIds.join(',')};${itemTypes.join(',')}';

  static ServerUiMediaBar parse(Object? raw, {Object? hero}) {
    final json = {...?_map(hero), ...?_map(raw)};
    final h = json['heightFraction'];
    final peek = json['peek'];
    final mode = _str(json['mode']);
    return ServerUiMediaBar(
      enabled: mode == null ? null : mode != 'off',
      heightFraction: h is num
          ? h.toDouble().clamp(0.2, 1.0)
          : defaultHeightFraction,
      peek: peek is bool ? peek : true,
      overlay:
          _str(_map(json['infoCard'])?['position']) ??
          _str(json['overlay']) ??
          'bottomStart',
      infoCard: _infoCard(json['infoCard'], _str(json['overlay'])),
      sourceType: _str(json['sourceType']),
      collectionIds: _strings(json['collectionIds']),
      libraryIds: _strings(json['libraryIds']),
      itemTypes: _strings(json['itemTypes']),
    );
  }
}

/// `mediaBar.infoCard`: its own keys are overrides, `style` picks a variant,
/// and `overlay` (the older key) stands in for `position`.
ServerUiStyleRef? _infoCard(Object? raw, String? overlay) {
  final json = _map(raw) ?? <String, Object?>{};
  final style = json.remove('style');
  final extra = json.remove('styleOverrides');
  return ServerUiStyleRef.parse(
    style,
    overrides: {
      'position': ?overlay,
      ...json,
      ...?_map(extra),
    },
  );
}

class ServerUiPage {
  const ServerUiPage({
    required this.id,
    required this.title,
    required this.sections,
    this.template = 'heroRows',
    this.mediaBar = const ServerUiMediaBar(),
    this.cardStyle,
    this.limit,
  });

  final String id;
  final String title;

  /// heroRows | rows. `rows` hides the media bar.
  final String template;
  final ServerUiMediaBar mediaBar;
  final List<ServerUiSection> sections;

  /// Parsed; applied in the styling slice.
  final String? cardStyle;
  final int? limit;

  /// false when the page asks for no media bar, null to follow the user.
  bool? get heroEnabled => template == 'rows' ? false : mediaBar.enabled;

  static ServerUiPage? parse(Object? raw, {String? id}) {
    final json = _map(raw);
    if (json == null) return null;
    final pageId = id ?? _str(json['id']);
    if (pageId == null) return null;
    final layout = _map(json['layout']) ?? const {};
    final limit = json['limit'];
    return ServerUiPage(
      id: pageId,
      title: _str(json['title']) ?? pageId,
      template: _str(layout['template']) ?? 'heroRows',
      mediaBar: ServerUiMediaBar.parse(json['mediaBar'], hero: layout['hero']),
      sections: [
        for (final s in _list(json['sections'])) ?ServerUiSection.parse(s),
      ],
      cardStyle: _str(json['cardStyle']),
      limit: limit is int ? limit : null,
    );
  }
}

class ServerUiManifest {
  const ServerUiManifest({
    required this.schemaVersion,
    required this.pages,
    required this.topBar,
    this.rev = '',
    this.ttl,
    this.defaultPage,
    this.detail = const [],
    this.providers = const [],
    this.providerLinksUrl,
    this.searchAnswerUrl,
    this.theme = const {},
    this.raw = '',
  });

  /// Defaults to 1 when absent.
  final int schemaVersion;

  /// Opaque server revision, for logging.
  final String rev;

  /// How long a cached copy is fresh before the client revalidates.
  final Duration? ttl;

  /// The page `/home` shows. A page with id `home` also overrides Home.
  final String? defaultPage;
  final List<ServerUiNavItem> topBar;
  final List<ServerUiPage> pages;

  /// Detail rules `{match, actions, hide, order}`, as sent. Slice 2; read
  /// through [detailConfig].
  final List<Map<String, Object?>> detail;

  /// Third-party apps actions can launch into, as sent.
  final List<Map<String, Object?>> providers;

  /// Answers `?itemId=&userId=` with `{links:[{provider, package, uri,
  /// label}]}`: per-item "Play on Netflix"-style links.
  final String? providerLinksUrl;

  /// [detail], [providers] and [providerLinksUrl], parsed once.
  ServerUiDetailConfig get detailConfig =>
      _detailConfigs[this] ??= ServerUiDetailConfig.parse(
        detail,
        providers: providers,
        providerLinksUrl: providerLinksUrl,
      );

  static final _detailConfigs = Expando<ServerUiDetailConfig>();

  /// Slice 3.
  final String? searchAnswerUrl;

  /// Design tokens and component style variants. Styling slice.
  final Map<String, Object?> theme;

  /// The JSON this was parsed from, so it can be cached byte for byte.
  final String raw;

  ServerUiPage? page(String? id) {
    if (id == null) return null;
    for (final p in pages) {
      if (p.id == id) return p;
    }
    return null;
  }

  /// What `/home` shows: `defaultPage`, else a page called `home`, else none
  /// (the user's own Home rows).
  ServerUiPage? get startPage => page(defaultPage) ?? page('home');

  /// Parses [source]. Returns null when it isn't a manifest this client can
  /// use (bad JSON, newer schema, nothing to show).
  static ServerUiManifest? tryParse(String source) {
    Object? decoded;
    try {
      decoded = jsonDecode(source);
    } catch (_) {
      return null;
    }
    final json = _map(decoded);
    if (json == null) return null;
    final schema = json['schemaVersion'] ?? json['version'];
    final schemaVersion = schema is int ? schema : 1;
    if (schemaVersion > serverUiSchemaVersion) return null;

    final pagesJson = json['pages'];
    final pages = <ServerUiPage>[
      if (pagesJson is Map)
        for (final e in pagesJson.entries)
          ?ServerUiPage.parse(e.value, id: e.key.toString())
      else
        for (final p in _list(pagesJson)) ?ServerUiPage.parse(p),
    ];
    final topBarJson = json['topBar'];
    final items = topBarJson is Map ? topBarJson['items'] : topBarJson;
    final topBar = <ServerUiNavItem>[
      for (final i in _list(items)) ?ServerUiNavItem.parse(i),
    ];
    final detail = [for (final d in _list(json['detail'])) ?_map(d)];
    if (pages.isEmpty && topBar.isEmpty && detail.isEmpty) return null;
    final ttl = json['ttlSeconds'];
    final rev = json['rev'];
    return ServerUiManifest(
      schemaVersion: schemaVersion,
      rev: rev == null ? '' : rev.toString(),
      ttl: ttl is int && ttl > 0 ? Duration(seconds: ttl) : null,
      defaultPage: _str(json['defaultPage']),
      topBar: topBar,
      pages: pages,
      detail: detail,
      providers: [for (final p in _list(json['providers'])) ?_map(p)],
      providerLinksUrl: _str(json['providerLinksUrl']),
      searchAnswerUrl: _str(json['searchAnswerUrl']),
      theme: _map(json['theme']) ?? const {},
      raw: source,
    );
  }
}

String? _str(Object? v) {
  if (v is! String) return null;
  final t = v.trim();
  return t.isEmpty ? null : t;
}

Map<String, Object?>? _map(Object? v) =>
    v is Map ? v.map((k, val) => MapEntry(k.toString(), val)) : null;

List<Object?> _list(Object? v) => v is List ? v : const [];

List<String> _strings(Object? v) => [
  for (final e in _list(v)) ?_str(e is String ? e : e?.toString()),
];

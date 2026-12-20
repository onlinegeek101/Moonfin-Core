// server-ui: detail page rules as data. A rule is {match, actions, hide,
// order}: `match` is a declarative predicate over the item's fields, never
// an expression string; `actions` are typed actions the client registry
// knows (play, playVersion, launch, openUrl, openPage, endpoint). The server
// decides what an item gets; this file only evaluates the data against one
// item and the apps installed on the device.
//
// Pure Dart, no Flutter imports, so match rules, templating and parsing are
// unit tested directly. Lenient like the rest of the manifest: anything the
// client does not understand is skipped (an unknown action type) or never
// matches (an unknown match key), so a newer server can't make an old
// client show the wrong buttons. See docs/server-driven-ui/DESIGN.md.

/// Detail action types this client runs, reported in the capability header.
const serverUiDetailActionTypes = <String>[
  'play',
  'playVersion',
  'launch',
  'openUrl',
  'openPage',
  'endpoint',
];

/// Match keys this client evaluates, reported in the capability header.
const serverUiDetailMatchKeys = <String>[
  'itemTypes',
  'libraryIds',
  'tags',
  'genres',
  'studios',
  'providerIds',
  'pathContains',
  'nameContains',
  'fields',
  'any',
  'not',
];

/// `hide` names that stand for more than one stock button id.
const _hideAliases = <String, List<String>>{
  'request': ['seerrRequest', 'seerrRequest4k'],
};

// ---- item facts and templates ----------------------------------------------

/// What a rule can match and a template can read: the item's server JSON
/// (Jellyfin BaseItemDto keys, read case-insensitively) plus a few values the
/// client knows.
class ServerUiItemFacts {
  const ServerUiItemFacts(this.json, {this.libraryIds, this.extra = const {}});

  /// The item as the server sent it.
  final Map<String, Object?> json;

  /// The libraries the item is in (its CollectionFolder ancestors), or null
  /// while they are not known yet.
  final List<String>? libraryIds;

  /// Values outside the item, e.g. `userId`, `serverId`, `device`. They win
  /// over item keys of the same name.
  final Map<String, Object?> extra;

  String? get type => _str(lookup('Type'));
  String get name => _str(lookup('Name')) ?? '';

  /// The item's own path and its media sources' paths, e.g. the .strm file.
  List<String> get paths => [
    ?_str(lookup('Path')),
    for (final s in _list(lookup('MediaSources')))
      if (s is Map) ?_str(_ci(s, 'Path')),
  ];

  List<String> strings(String key) => [
    for (final v in _list(lookup(key))) ?_scalar(v),
  ];

  /// The ProviderIds map (`{"Tmdb": "244786", ...}`).
  Map<String, Object?> get providerIds {
    final ids = lookup('ProviderIds');
    return ids is Map ? {for (final e in ids.entries) '${e.key}': e.value} : {};
  }

  /// A dotted path like `providerIds.Tmdb`, `MediaSources.0.Name` or `name`,
  /// case-insensitive on every key. `libraryId` is the first library.
  Object? lookup(String path) {
    final parts = path.split('.').map((p) => p.trim()).toList();
    if (parts.isEmpty || parts.first.isEmpty) return null;
    Object? node;
    final head = parts.first;
    if (_ci(extra, head) case final v?) {
      node = v;
    } else if (head.toLowerCase() == 'libraryid') {
      node = libraryIds?.firstOrNull;
    } else {
      node = _ci(json, head);
    }
    for (final part in parts.skip(1)) {
      if (node is Map) {
        node = _ci(node, part);
      } else if (node is List) {
        final i = int.tryParse(part);
        node = i != null && i >= 0 && i < node.length ? node[i] : null;
      } else {
        return null;
      }
    }
    return node;
  }
}

final _placeholder = RegExp(r'\{\{\s*([^{}\s]+)\s*\}\}');

/// Fills `{{path}}` placeholders from [facts]. Returns null when any of them
/// has no value, so an action whose link can't be built is dropped instead of
/// opening a broken one. With [encode], values are URI-component encoded,
/// except when the whole template is one placeholder (a full URL from the
/// server, say).
String? serverUiTemplate(
  String template,
  ServerUiItemFacts facts, {
  bool encode = false,
}) {
  final whole = _placeholder.matchAsPrefix(template);
  final isWhole = whole != null && whole.end == template.length;
  var missing = false;
  final out = template.replaceAllMapped(_placeholder, (m) {
    final value = _scalar(facts.lookup(m.group(1)!));
    if (value == null) {
      missing = true;
      return '';
    }
    return encode && !isWhole ? Uri.encodeComponent(value) : value;
  });
  return missing ? null : out;
}

// ---- match -------------------------------------------------------------------

/// A declarative predicate. Every given key must hold (AND); values within a
/// list are alternatives (OR). Strings compare case-insensitively.
class ServerUiMatch {
  const ServerUiMatch({
    this.itemTypes = const [],
    this.libraryIds = const [],
    this.tags = const [],
    this.genres = const [],
    this.studios = const [],
    this.providerIds = const {},
    this.pathContains = const [],
    this.nameContains = const [],
    this.fields = const {},
    this.any = const [],
    this.not,
    this.unsupported = false,
  });

  final List<String> itemTypes;
  final List<String> libraryIds;
  final List<String> tags;
  final List<String> genres;
  final List<String> studios;

  /// ProviderIds keys the item must have one of. A non-null value also has
  /// to equal the id (`{"Tmdb": "244786"}`); null means any value.
  final Map<String, String?> providerIds;

  /// Any of these occurs in the item's path or a media source path.
  final List<String> pathContains;
  final List<String> nameContains;

  /// Exact values for any other field, by dotted path:
  /// `{"ProductionYear": [2014, 2015], "MediaSources.0.Container": "strm"}`.
  final Map<String, List<String>> fields;

  /// At least one of these holds.
  final List<ServerUiMatch> any;

  /// This must not hold.
  final ServerUiMatch? not;

  /// The server used a key this client doesn't know. Such a rule never
  /// matches, rather than matching more than the server meant.
  final bool unsupported;

  /// Whether evaluating this needs the item's libraries.
  bool get needsLibrary =>
      libraryIds.isNotEmpty ||
      any.any((m) => m.needsLibrary) ||
      (not?.needsLibrary ?? false);

  bool matches(ServerUiItemFacts item) {
    if (unsupported) return false;
    if (itemTypes.isNotEmpty && !_anyEq(itemTypes, [?item.type])) return false;
    if (libraryIds.isNotEmpty) {
      final libs = item.libraryIds;
      if (libs == null || !_anyEq(libraryIds, libs)) return false;
    }
    if (tags.isNotEmpty && !_anyEq(tags, item.strings('Tags'))) return false;
    if (genres.isNotEmpty && !_anyEq(genres, item.strings('Genres'))) {
      return false;
    }
    if (studios.isNotEmpty) {
      final names = [
        for (final s in _list(item.lookup('Studios')))
          ?(s is Map ? _str(_ci(s, 'Name')) : _scalar(s)),
      ];
      if (!_anyEq(studios, names)) return false;
    }
    if (providerIds.isNotEmpty) {
      final ids = item.providerIds;
      final hit = providerIds.entries.any((want) {
        final have = _scalar(_ci(ids, want.key));
        if (have == null) return false;
        return want.value == null || want.value == have;
      });
      if (!hit) return false;
    }
    if (pathContains.isNotEmpty && !_anyContains(item.paths, pathContains)) {
      return false;
    }
    if (nameContains.isNotEmpty && !_anyContains([item.name], nameContains)) {
      return false;
    }
    for (final f in fields.entries) {
      final value = item.lookup(f.key);
      final have = value is List
          ? [for (final v in value) ?_scalar(v)]
          : [?_scalar(value)];
      if (!_anyEq(f.value, have)) return false;
    }
    if (any.isNotEmpty && !any.any((m) => m.matches(item))) return false;
    if (not case final n? when n.matches(item)) return false;
    return true;
  }

  /// A missing or empty match object matches every item.
  static ServerUiMatch parse(Object? raw) {
    if (raw is! Map) return const ServerUiMatch();
    var unsupported = false;
    for (final key in raw.keys) {
      // `providerId` is the slice 1 spelling, still accepted.
      if (!serverUiDetailMatchKeys.contains('$key') && key != 'providerId') {
        unsupported = true;
      }
    }
    final providerRaw = raw['providerIds'] ?? raw['providerId'];
    final providerIds = <String, String?>{
      if (providerRaw is Map)
        for (final e in providerRaw.entries)
          '${e.key}': e.value == '*' ? null : _scalar(e.value)
      else
        for (final k in _strings(providerRaw)) k: null,
    };
    final fieldsRaw = raw['fields'];
    return ServerUiMatch(
      itemTypes: _strings(raw['itemTypes']),
      libraryIds: _strings(raw['libraryIds']),
      tags: _strings(raw['tags']),
      genres: _strings(raw['genres']),
      studios: _strings(raw['studios']),
      providerIds: providerIds,
      pathContains: _strings(raw['pathContains']),
      nameContains: _strings(raw['nameContains']),
      fields: {
        if (fieldsRaw is Map)
          for (final e in fieldsRaw.entries) '${e.key}': _strings(e.value),
      },
      any: [for (final m in _list(raw['any'])) ServerUiMatch.parse(m)],
      not: raw['not'] is Map ? ServerUiMatch.parse(raw['not']) : null,
      unsupported: unsupported,
    );
  }
}

// ---- actions -----------------------------------------------------------------

/// An Android intent as data. `data` and extras are templates.
class ServerUiIntent {
  const ServerUiIntent({
    this.action,
    this.data,
    this.mimeType,
    this.categories = const [],
    this.extras = const {},
  });

  /// Defaults to `android.intent.action.VIEW`.
  final String? action;
  final String? data;
  final String? mimeType;
  final List<String> categories;
  final Map<String, Object?> extras;

  static ServerUiIntent? parse(Object? raw) {
    if (raw is! Map) return null;
    final extras = raw['extras'];
    return ServerUiIntent(
      action: _str(raw['action']),
      data: _str(raw['data']) ?? _str(raw['uri']),
      mimeType: _str(raw['mimeType']) ?? _str(raw['type']),
      categories: _strings(raw['categories']),
      extras: {
        if (extras is Map)
          for (final e in extras.entries)
            if (e.value is String || e.value is num || e.value is bool)
              '${e.key}': e.value,
      },
    );
  }
}

/// What has to be on the device for an action to show.
class ServerUiRequires {
  const ServerUiRequires({this.packages = const [], this.provider});

  /// Any one of these installed.
  final List<String> packages;

  /// A providers[].id; any of its packages installed.
  final String? provider;

  bool get isEmpty => packages.isEmpty && provider == null;

  static ServerUiRequires parse(Object? raw) {
    if (raw is! Map) return const ServerUiRequires();
    return ServerUiRequires(
      packages: _strings(raw['package'] ?? raw['packages']),
      provider: _str(raw['provider']),
    );
  }
}

/// A detail action as the manifest sends it. Strings are still templates.
class ServerUiDetailAction {
  const ServerUiDetailAction({
    required this.id,
    required this.type,
    this.label,
    this.icon,
    this.primary = false,
    this.styleVariant,
    this.style = const {},
    this.provider,
    this.packages = const [],
    this.intent,
    this.fallbackUri,
    this.url,
    this.page,
    this.version,
    this.mediaSourceId,
    this.method = 'POST',
    this.body,
    this.requires = const ServerUiRequires(),
    this.successMessage,
    this.errorMessage,
  });

  final String id;

  /// One of [serverUiDetailActionTypes].
  final String type;
  final String? label;
  final String? icon;

  /// Takes the leading (Play) slot and its focus.
  final bool primary;

  /// `style.variant`, resolved through `theme.components["button.<variant>"]`.
  final String? styleVariant;
  final Map<String, Object?> style;

  /// launch: a providers[].id lending its packages, uri and name.
  final String? provider;

  /// launch: packages to try, first installed wins (TV and phone builds of
  /// one app have different packages).
  final List<String> packages;
  final ServerUiIntent? intent;

  /// launch: opened in the browser when no package is installed or the
  /// intent doesn't resolve.
  final String? fallbackUri;

  /// openUrl / endpoint.
  final String? url;

  /// openPage: a manifest page id.
  final String? page;

  /// playVersion: a media source whose name contains this.
  final String? version;
  final String? mediaSourceId;

  /// endpoint.
  final String method;
  final Map<String, Object?>? body;
  final ServerUiRequires requires;
  final String? successMessage;
  final String? errorMessage;

  static ServerUiDetailAction? parse(Object? raw) {
    if (raw is! Map) return null;
    final id = _str(raw['id']);
    final type = _str(raw['type']) ?? _str(raw['kind']);
    if (id == null || type == null) return null;
    if (!serverUiDetailActionTypes.contains(type)) return null;
    final styleRaw = raw['style'];
    final overridesRaw = raw['styleOverrides'];
    final style = <String, Object?>{
      if (styleRaw is Map)
        for (final e in styleRaw.entries) '${e.key}': e.value,
      if (overridesRaw is Map)
        for (final e in overridesRaw.entries) '${e.key}': e.value,
    };
    final body = raw['body'];
    final uri = _str(raw['uri']);
    return ServerUiDetailAction(
      id: id,
      type: type,
      label: _str(raw['label']),
      icon: _str(raw['icon']),
      primary: raw['primary'] == true,
      styleVariant: styleRaw is String ? styleRaw : _str(style['variant']),
      style: style,
      provider: _str(raw['provider']),
      packages: _strings(raw['package'] ?? raw['packages']),
      intent:
          ServerUiIntent.parse(raw['intent']) ??
          (uri == null ? null : ServerUiIntent(data: uri)),
      fallbackUri: _str(raw['fallbackUri']),
      url: _str(raw['url']),
      page: _str(raw['page']),
      version: _str(raw['version']),
      mediaSourceId: _str(raw['mediaSourceId']),
      method: (_str(raw['method']) ?? 'POST').toUpperCase(),
      body: body is Map
          ? {for (final e in body.entries) '${e.key}': e.value}
          : null,
      requires: ServerUiRequires.parse(raw['requires']),
      successMessage: _str(raw['successMessage']),
      errorMessage: _str(raw['errorMessage']),
    );
  }
}

/// A third-party app the server can send people to.
class ServerUiProvider {
  const ServerUiProvider({
    required this.id,
    this.name,
    this.packages = const [],
    this.uri,
    this.fallbackUri,
    this.hosts = const [],
    this.icon,
    this.style,
  });

  final String id;
  final String? name;

  /// First installed wins, e.g. the TV and the phone app.
  final List<String> packages;

  /// Default deep link template for launch actions naming this provider.
  final String? uri;
  final String? fallbackUri;

  /// Link hosts, to recognise the item's ExternalUrls entries.
  final List<String> hosts;
  final String? icon;
  final String? style;

  String get displayName => name ?? id;

  static ServerUiProvider? parse(Object? raw) {
    if (raw is! Map) return null;
    final id = _str(raw['id']);
    if (id == null) return null;
    final style = raw['style'];
    return ServerUiProvider(
      id: id,
      name: _str(raw['name']),
      packages: _strings(raw['packages'] ?? raw['package']),
      uri: _str(raw['uri']) ?? _str(raw['urlTemplate']),
      fallbackUri: _str(raw['fallbackUri']),
      hosts: _strings(raw['hosts']),
      icon: _str(raw['icon']),
      style: style is Map ? _str(style['variant']) : _str(style),
    );
  }
}

/// A per-item link the server knows: an ExternalUrls entry, or one answer of
/// the manifest's `providerLinksUrl` (`{links:[{provider, package, uri,
/// label, primary}]}`).
class ServerUiProviderLink {
  const ServerUiProviderLink({
    required this.uri,
    this.provider,
    this.packages = const [],
    this.label,
    this.primary = false,
    this.fallbackUri,
  });

  final String uri;
  final String? provider;
  final List<String> packages;
  final String? label;
  final bool primary;
  final String? fallbackUri;

  static ServerUiProviderLink? parse(Object? raw) {
    if (raw is! Map) return null;
    final uri = _str(raw['uri']) ?? _str(raw['url']);
    if (uri == null) return null;
    return ServerUiProviderLink(
      uri: uri,
      provider: _str(raw['provider']),
      packages: _strings(raw['package'] ?? raw['packages']),
      label: _str(raw['label']),
      primary: raw['primary'] == true,
      fallbackUri: _str(raw['fallbackUri']),
    );
  }

  /// `{links: [...]}` or a bare list.
  static List<ServerUiProviderLink> parseAnswer(Object? json) {
    final links = json is Map ? json['links'] : json;
    return [for (final l in _list(links)) ?ServerUiProviderLink.parse(l)];
  }
}

class ServerUiDetailRule {
  const ServerUiDetailRule({
    required this.match,
    this.id,
    this.actions = const [],
    this.hide = const [],
    this.order = 0,
  });

  final String? id;
  final ServerUiMatch match;
  final List<ServerUiDetailAction> actions;

  /// Stock button ids to hide (`trailer`, `shuffle`, `request`, `play`, ...).
  final List<String> hide;

  /// Rules apply lowest first; ties keep manifest order.
  final num order;

  static ServerUiDetailRule? parse(Object? raw) {
    if (raw is! Map) return null;
    final order = raw['order'];
    return ServerUiDetailRule(
      id: _str(raw['id']),
      match: ServerUiMatch.parse(raw['match']),
      actions: [
        for (final a in _list(raw['actions'])) ?ServerUiDetailAction.parse(a),
      ],
      hide: _strings(raw['hide'] ?? raw['hideButtons']),
      order: order is num ? order : 0,
    );
  }
}

/// The manifest's detail part: rules, providers and the per-item links URL.
class ServerUiDetailConfig {
  const ServerUiDetailConfig({
    this.rules = const [],
    this.providers = const [],
    this.providerLinksUrl,
  });

  static const empty = ServerUiDetailConfig();

  final List<ServerUiDetailRule> rules;
  final List<ServerUiProvider> providers;
  final String? providerLinksUrl;

  bool get isEmpty =>
      rules.isEmpty && providers.isEmpty && providerLinksUrl == null;

  bool get needsLibrary => rules.any((r) => r.match.needsLibrary);

  ServerUiProvider? provider(String? id) {
    if (id == null) return null;
    final want = id.toLowerCase();
    for (final p in providers) {
      if (p.id.toLowerCase() == want) return p;
    }
    return null;
  }

  /// Every package the manifest may ask about, for the installed-app check
  /// and the capability header.
  Set<String> get candidatePackages => {
    for (final p in providers) ...p.packages,
    for (final r in rules)
      for (final a in r.actions) ...[...a.packages, ...a.requires.packages],
  };

  static ServerUiDetailConfig parse(
    Object? detail, {
    Object? providers,
    Object? providerLinksUrl,
  }) {
    final rules = <(int, ServerUiDetailRule)>[
      for (final (i, r) in _list(detail).indexed)
        if (ServerUiDetailRule.parse(r) case final rule?) (i, rule),
    ];
    rules.sort((a, b) {
      final byOrder = a.$2.order.compareTo(b.$2.order);
      return byOrder != 0 ? byOrder : a.$1.compareTo(b.$1);
    });
    return ServerUiDetailConfig(
      rules: [for (final (_, r) in rules) r],
      providers: [for (final p in _list(providers)) ?ServerUiProvider.parse(p)],
      providerLinksUrl: _str(providerLinksUrl),
    );
  }
}

// ---- resolution ----------------------------------------------------------------

/// A launch, fully resolved for the platform channel.
class ServerUiLaunch {
  const ServerUiLaunch({
    required this.action,
    this.data,
    this.package,
    this.mimeType,
    this.categories = const [],
    this.extras = const {},
    this.fallbackUri,
  });

  final String action;
  final String? data;
  final String? package;
  final String? mimeType;
  final List<String> categories;
  final Map<String, Object?> extras;
  final String? fallbackUri;

  Map<String, Object?> toChannel() => {
    'action': action,
    'data': ?data,
    'package': ?package,
    'mimeType': ?mimeType,
    'categories': categories,
    'extras': extras,
  };
}

/// An action ready to draw and run: templates filled, package picked.
class ServerUiResolvedAction {
  const ServerUiResolvedAction({
    required this.id,
    required this.type,
    required this.label,
    this.icon,
    this.primary = false,
    this.styleVariant,
    this.style = const {},
    this.providerId,
    this.launch,
    this.url,
    this.page,
    this.mediaSourceId,
    this.method = 'POST',
    this.body,
    this.successMessage,
    this.errorMessage,
  });

  final String id;

  /// play | playVersion | launch | openUrl | openPage | endpoint. A launch
  /// whose app is missing but has a fallback becomes openUrl.
  final String type;

  /// Null for `play` without a label: the stock Play label stays.
  final String? label;
  final String? icon;
  final bool primary;
  final String? styleVariant;
  final Map<String, Object?> style;
  final String? providerId;
  final ServerUiLaunch? launch;
  final String? url;
  final String? page;
  final String? mediaSourceId;
  final String method;
  final Map<String, Object?>? body;
  final String? successMessage;
  final String? errorMessage;
}

/// What the detail page shows for one item.
class ServerUiDetailPlan {
  const ServerUiDetailPlan({
    this.hidden = const {},
    this.hidePlay = false,
    this.actions = const [],
  });

  static const empty = ServerUiDetailPlan();

  /// Stock DetailButton ids to hide.
  final Set<String> hidden;

  /// The stock Play button goes, when something else can lead.
  final bool hidePlay;

  /// In order. At most one is [ServerUiResolvedAction.primary].
  final List<ServerUiResolvedAction> actions;

  bool get isEmpty => hidden.isEmpty && !hidePlay && actions.isEmpty;

  ServerUiResolvedAction? get primary {
    for (final a in actions) {
      if (a.primary) return a;
    }
    return null;
  }

  Iterable<ServerUiResolvedAction> get secondary =>
      actions.where((a) => !a.primary);
}

/// Evaluates [config] for one item. [isInstalled] answers for packages the
/// installed-app check has seen. [links] are the item's server-supplied
/// provider links (the links endpoint's answer); the item's own ExternalUrls
/// are read from [item].
ServerUiDetailPlan resolveDetailPlan(
  ServerUiDetailConfig config,
  ServerUiItemFacts item, {
  required bool Function(String package) isInstalled,
  List<ServerUiProviderLink> links = const [],
}) {
  if (config.isEmpty) return ServerUiDetailPlan.empty;
  final hidden = <String>{};
  final actions = <ServerUiResolvedAction>[];
  final ids = <String>{};
  final providersUsed = <String>{};

  String? firstInstalled(List<String> packages) {
    for (final p in packages) {
      if (isInstalled(p)) return p;
    }
    return null;
  }

  bool requirementsMet(ServerUiRequires r) {
    if (r.packages.isNotEmpty && firstInstalled(r.packages) == null) {
      return false;
    }
    if (r.provider != null) {
      final p = config.provider(r.provider);
      if (p == null || firstInstalled(p.packages) == null) return false;
    }
    return true;
  }

  for (final rule in config.rules) {
    if (!rule.match.matches(item)) continue;
    for (final h in rule.hide) {
      hidden.addAll(_hideAliases[h] ?? [h]);
    }
    for (final a in rule.actions) {
      if (ids.contains(a.id) || !requirementsMet(a.requires)) continue;
      final resolved = _resolveAction(a, config, item, firstInstalled);
      if (resolved == null) continue;
      ids.add(a.id);
      if (resolved.providerId case final p?) providersUsed.add(p.toLowerCase());
      actions.add(resolved);
    }
  }

  // Server-supplied per-item links become "Play on <Provider>" buttons,
  // unless a rule already offers that provider.
  for (final link in [..._externalUrlLinks(config, item), ...links]) {
    final provider = config.provider(link.provider);
    final providerId = (provider?.id ?? link.provider)?.toLowerCase();
    if (providerId != null && providersUsed.contains(providerId)) continue;
    final packages = link.packages.isNotEmpty
        ? link.packages
        : provider?.packages ?? const <String>[];
    final package = firstInstalled(packages);
    final fallback = link.fallbackUri;
    if (packages.isNotEmpty && package == null && fallback == null) continue;
    if (packages.isEmpty && provider == null) continue;
    final id = 'link:${providerId ?? link.uri}';
    if (!ids.add(id)) continue;
    if (providerId != null) providersUsed.add(providerId);
    final label =
        link.label ?? 'Play on ${provider?.displayName ?? link.provider}';
    actions.add(
      package == null && packages.isNotEmpty
          ? ServerUiResolvedAction(
              id: id,
              type: 'openUrl',
              label: label,
              icon: provider?.icon ?? 'launch',
              primary: link.primary,
              styleVariant: provider?.style,
              providerId: providerId,
              url: fallback,
            )
          : ServerUiResolvedAction(
              id: id,
              type: 'launch',
              label: label,
              icon: provider?.icon ?? 'launch',
              primary: link.primary,
              styleVariant: provider?.style,
              providerId: providerId,
              launch: ServerUiLaunch(
                action: serverUiViewIntent,
                data: link.uri,
                package: package,
                fallbackUri: fallback,
              ),
            ),
    );
  }

  final hidePlay = hidden.remove('play');
  // One primary at most: the first that asks. With Play hidden, the first
  // action leads instead; with nothing to lead, Play stays.
  var primaryIndex = actions.indexWhere((a) => a.primary);
  if (primaryIndex < 0 && hidePlay && actions.isNotEmpty) primaryIndex = 0;
  final ordered = [
    for (final (i, a) in actions.indexed)
      i == primaryIndex
          ? _withPrimary(a, true)
          : (a.primary ? _withPrimary(a, false) : a),
  ];
  return ServerUiDetailPlan(
    hidden: hidden,
    hidePlay: hidePlay && primaryIndex >= 0,
    actions: ordered,
  );
}

const serverUiViewIntent = 'android.intent.action.VIEW';

ServerUiResolvedAction? _resolveAction(
  ServerUiDetailAction a,
  ServerUiDetailConfig config,
  ServerUiItemFacts item,
  String? Function(List<String>) firstInstalled,
) {
  String? fill(String? t, {bool encode = false}) =>
      t == null ? null : serverUiTemplate(t, item, encode: encode);

  final provider = config.provider(a.provider);
  final label =
      fill(a.label) ??
      (a.label == null && provider != null
          ? 'Play on ${provider.displayName}'
          : null);
  // A label that names a missing field drops the action, like a link would.
  if (a.label != null && label == null) return null;
  final base = ServerUiResolvedAction(
    id: a.id,
    type: a.type,
    label: label,
    icon: a.icon ?? provider?.icon,
    primary: a.primary,
    styleVariant: a.styleVariant ?? provider?.style,
    style: a.style,
    providerId: provider?.id ?? a.provider,
  );

  switch (a.type) {
    case 'play':
      return base;
    case 'playVersion':
      final id =
          a.mediaSourceId ?? serverUiPickMediaSource(item.json, a.version);
      if (id == null) return null;
      return _copy(base, label: label ?? a.version, mediaSourceId: id);
    case 'openUrl':
      final url = fill(a.url, encode: true);
      return url == null || label == null ? null : _copy(base, url: url);
    case 'openPage':
      return a.page == null || label == null ? null : _copy(base, page: a.page);
    case 'endpoint':
      final url = fill(a.url, encode: true);
      if (url == null || label == null) return null;
      return _copy(
        base,
        url: url,
        method: a.method,
        body: a.body == null ? null : _fillBody(a.body!, item),
        successMessage: fill(a.successMessage),
        errorMessage: fill(a.errorMessage),
      );
    case 'launch':
      if (label == null) return null;
      final intent = a.intent;
      final dataTemplate = intent?.data ?? provider?.uri;
      final data = fill(dataTemplate, encode: true);
      final fallback = fill(
        a.fallbackUri ?? provider?.fallbackUri,
        encode: true,
      );
      final packages = a.packages.isNotEmpty
          ? a.packages
          : provider?.packages ?? const <String>[];
      final package = firstInstalled(packages);
      final unresolved = dataTemplate != null && data == null;
      if ((packages.isNotEmpty && package == null) || unresolved) {
        // The app (or the item's id for it) is missing: the browser
        // fallback, or nothing.
        return fallback == null
            ? null
            : _copy(base, type: 'openUrl', url: fallback);
      }
      if (data == null && package == null) return null;
      return _copy(
        base,
        launch: ServerUiLaunch(
          action: intent?.action ?? serverUiViewIntent,
          data: data,
          package: package,
          mimeType: intent?.mimeType,
          categories: intent?.categories ?? const [],
          extras: {
            for (final e in (intent?.extras ?? const {}).entries)
              e.key: e.value is String ? fill(e.value as String) : e.value,
          }..removeWhere((_, v) => v == null),
          fallbackUri: fallback,
        ),
      );
  }
  return null;
}

/// The media source whose name (or id) contains [version], e.g. "4K".
String? serverUiPickMediaSource(Map<String, Object?> item, String? version) {
  if (version == null) return null;
  final want = version.toLowerCase();
  for (final s in _list(_ci(item, 'MediaSources'))) {
    if (s is! Map) continue;
    final id = _scalar(_ci(s, 'Id'));
    final name = _scalar(_ci(s, 'Name'))?.toLowerCase() ?? '';
    if (id != null && (name.contains(want) || id.toLowerCase() == want)) {
      return id;
    }
  }
  return null;
}

/// The item's ExternalUrls entries that belong to a manifest provider, by
/// name or link host.
List<ServerUiProviderLink> _externalUrlLinks(
  ServerUiDetailConfig config,
  ServerUiItemFacts item,
) {
  if (config.providers.isEmpty) return const [];
  final out = <ServerUiProviderLink>[];
  for (final e in _list(item.lookup('ExternalUrls'))) {
    if (e is! Map) continue;
    final url = _str(_ci(e, 'Url'));
    if (url == null) continue;
    final name = _str(_ci(e, 'Name'))?.toLowerCase();
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    for (final p in config.providers) {
      final byName =
          name != null &&
          (name == p.id.toLowerCase() || name == p.name?.toLowerCase());
      final byHost = p.hosts.any((h) {
        final want = h.toLowerCase();
        return host == want || host.endsWith('.$want');
      });
      if (byName || byHost) {
        out.add(ServerUiProviderLink(uri: url, provider: p.id));
        break;
      }
    }
  }
  return out;
}

Map<String, Object?> _fillBody(Map<String, Object?> body, ServerUiItemFacts f) {
  Object? walk(Object? v) => switch (v) {
    final String s => serverUiTemplate(s, f),
    final Map m => {for (final e in m.entries) '${e.key}': walk(e.value)},
    final List l => [for (final x in l) walk(x)],
    _ => v,
  };
  return {for (final e in body.entries) e.key: walk(e.value)};
}

ServerUiResolvedAction _withPrimary(ServerUiResolvedAction a, bool primary) =>
    _copy(a, primary: primary);

ServerUiResolvedAction _copy(
  ServerUiResolvedAction a, {
  String? type,
  String? label,
  bool? primary,
  ServerUiLaunch? launch,
  String? url,
  String? page,
  String? mediaSourceId,
  String? method,
  Map<String, Object?>? body,
  String? successMessage,
  String? errorMessage,
}) => ServerUiResolvedAction(
  id: a.id,
  type: type ?? a.type,
  label: label ?? a.label,
  icon: a.icon,
  primary: primary ?? a.primary,
  styleVariant: a.styleVariant,
  style: a.style,
  providerId: a.providerId,
  launch: launch ?? a.launch,
  url: url ?? a.url,
  page: page ?? a.page,
  mediaSourceId: mediaSourceId ?? a.mediaSourceId,
  method: method ?? a.method,
  body: body ?? a.body,
  successMessage: successMessage ?? a.successMessage,
  errorMessage: errorMessage ?? a.errorMessage,
);

// ---- helpers -------------------------------------------------------------------

Object? _ci(Map<dynamic, dynamic> map, String key) {
  if (map.containsKey(key)) return map[key];
  final want = key.toLowerCase();
  for (final e in map.entries) {
    if ('${e.key}'.toLowerCase() == want) return e.value;
  }
  return null;
}

String? _str(Object? v) {
  if (v is! String) return null;
  final t = v.trim();
  return t.isEmpty ? null : t;
}

String? _scalar(Object? v) => switch (v) {
  final String s => _str(s),
  final num n => n is double && n == n.roundToDouble() ? '${n.toInt()}' : '$n',
  final bool b => '$b',
  _ => null,
};

List<Object?> _list(Object? v) => v is List ? v : const [];

/// A string or a list of strings/numbers.
List<String> _strings(Object? v) =>
    v is List ? [for (final e in v) ?_scalar(e)] : [?_scalar(v)];

bool _anyEq(List<String> wanted, List<String> have) {
  final h = {for (final x in have) x.toLowerCase()};
  return wanted.any((w) => h.contains(w.toLowerCase()));
}

bool _anyContains(List<String> haystacks, List<String> needles) {
  final hs = [for (final h in haystacks) h.toLowerCase()];
  return needles.any((n) {
    final want = n.toLowerCase();
    return hs.any((h) => h.contains(want));
  });
}

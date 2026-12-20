// server-ui: the manifest's `detailContent` rules, which decide the content
// sections of an item's details page: extra typed sections from the server,
// stock sections to hide, and the order of the lot.
//
// Pure Dart, no Flutter imports, so parsing, matching, templating and
// arranging are unit tested without a binding. Everything is data: a rule's
// `match` is a declarative predicate over the item's fields, never an
// expression. A rule the client can't read (an unknown match key) never
// matches, and an unknown section type is skipped, so old clients stay safe
// against newer servers. Without rules the page is stock.
//
// Kept apart from the slice 2 `detail` rules (action buttons) on purpose:
// different key, different file, so the two slices don't collide.

import 'dart:convert';

/// The section types this client can draw on a details page, for the
/// capability handshake.
const serverUiDetailSectionTypes = <String>[
  'row',
  'text',
  'facts',
  'chapters',
  'people',
  'related',
];

/// Row variants a details page `row` section takes.
const serverUiDetailRowVariants = <String>['collection', 'endpoint'];

/// What `detailContent` this client understands, for the capability header.
Map<String, Object> serverUiDetailContentCapabilities() => {
  'sections': serverUiDetailSectionTypes,
  'rowVariants': serverUiDetailRowVariants,
  'match': ServerUiItemMatch.keys,
  'stockSections': serverUiStockDetailSectionIds,
};

// ---- stock section ids ------------------------------------------------------

/// The stock sections a rule can hide or order, by their manifest id.
const serverUiStockDetailSectionIds = <String>[
  'metadata',
  'cast',
  'crew',
  'studios',
  'chapters',
  'extras',
  'trailers',
  'collections',
  'similar',
  'reviews',
  'seasons',
  'moreEpisodes',
  'upNext',
  'mediaInfoBadges',
  'tagline',
  'seerr',
];

/// Other names for a stock id, so the manifest can use either the short
/// manifest name or the app's own setting id.
const _aliases = <String, String>{
  'people': 'cast',
  'moreLikeThis': 'similar',
  'related': 'similar',
  'mediaInfo': 'mediaInfoBadges',
  'mediaBadges': 'mediaInfoBadges',
  'versionBadge': 'mediaInfoBadges',
  'episodes': 'moreEpisodes',
};

/// The canonical id for [id] (an alias resolves to its stock id).
String serverUiCanonicalSectionId(String id) => _aliases[id] ?? id;

/// The app's own Details section setting ids (DetailSection.id) a stock id
/// switches off, so a hide reaches every details style through the one
/// visibility check they all share. Ids with no setting of their own
/// (trailers, seasons, metadata) are only placed by styles that list their
/// sections (Classic).
const _detailSettingIds = <String, List<String>>{
  'cast': ['cast'],
  'crew': ['crew'],
  'studios': ['studios'],
  'chapters': ['chapters'],
  'extras': ['extras'],
  'collections': ['collections'],
  'similar': ['moreLikeThis'],
  'reviews': ['reviews'],
  'moreEpisodes': ['moreEpisodes'],
  'upNext': ['upNext'],
  'mediaInfoBadges': ['mediaInfo', 'versionBadge'],
  'tagline': ['tagline'],
};

/// The DetailSection ids hidden by [hide] (canonical stock ids).
Set<String> serverUiDetailSettingIds(Iterable<String> hide) => {
  for (final id in hide) ...?_detailSettingIds[id],
};

/// The stock id of a Classic page section, from the label its focus node is
/// kept under. Null for a section this mapping doesn't know, which then
/// stays where the style put it.
String? serverUiClassicStockId(String label) {
  if (label.startsWith('serverUi:')) return label.substring(9);
  if (label == 'chapters') return 'chapters';
  if (label.startsWith('extra:')) {
    return label == 'extra:trailers' ? 'trailers' : 'extras';
  }
  if (label.startsWith('detailSeerr')) return 'seerr';
  if (label.contains('Collection:')) return 'collections';
  if (label == 'detailSeriesSeasons') return 'seasons';
  if (label == 'detailEpisodeSeasonEpisodes') return 'moreEpisodes';
  if (label.endsWith('Metadata')) return 'metadata';
  if (label.endsWith('Cast')) return 'cast';
  if (label.endsWith('Similar')) return 'similar';
  if (label.endsWith('Reviews')) return 'reviews';
  return null;
}

// ---- matching ---------------------------------------------------------------

/// A declarative predicate over an item. Every given field must match (AND);
/// values within a list match if any does (OR). An empty match is every item.
class ServerUiItemMatch {
  const ServerUiItemMatch({
    this.itemTypes = const [],
    this.libraryIds = const [],
    this.tags = const [],
    this.genres = const [],
    this.pathContains = const [],
    this.providerIds = const [],
    this.readable = true,
  });

  /// The keys this client reads. A match with any other key never matches,
  /// since this client can't tell whether the item meets it.
  static const keys = <String>[
    'itemTypes',
    'types',
    'libraryIds',
    'tags',
    'genres',
    'pathContains',
    'providerIds',
    'providerId',
  ];

  final List<String> itemTypes;
  final List<String> libraryIds;
  final List<String> tags;
  final List<String> genres;

  /// Case-insensitive substrings of the item's file path.
  final List<String> pathContains;

  /// ProviderIds keys the item must have (any of them), e.g. "Tmdb".
  final List<String> providerIds;

  /// False when the match had keys this client doesn't know.
  final bool readable;

  bool get usesLibraryIds => libraryIds.isNotEmpty;

  static ServerUiItemMatch parse(Object? raw) {
    final json = _map(raw);
    if (json == null) return const ServerUiItemMatch();
    final unknown = json.keys.any((k) => !keys.contains(k));
    return ServerUiItemMatch(
      itemTypes: [..._strings(json['itemTypes']), ..._strings(json['types'])],
      libraryIds: _strings(json['libraryIds']),
      tags: _strings(json['tags']),
      genres: _strings(json['genres']),
      pathContains: _strings(json['pathContains']),
      providerIds: [
        ..._strings(json['providerIds']),
        ..._strings(json['providerId']),
      ],
      readable: !unknown,
    );
  }

  /// Whether [item] (the server's item JSON) meets this. [libraryIds] are
  /// the libraries the item is known to sit in.
  bool matches(Map<String, Object?> item, {Set<String> libraryIds = const {}}) {
    if (!readable) return false;
    if (itemTypes.isNotEmpty && !itemTypes.contains(item['Type'])) {
      return false;
    }
    if (this.libraryIds.isNotEmpty &&
        !this.libraryIds.any(libraryIds.contains)) {
      return false;
    }
    if (tags.isNotEmpty && !_anyIn(tags, _strings(item['Tags']))) {
      return false;
    }
    if (genres.isNotEmpty && !_anyIn(genres, _strings(item['Genres']))) {
      return false;
    }
    if (pathContains.isNotEmpty) {
      final path = (item['Path'] as String? ?? '').toLowerCase();
      if (path.isEmpty ||
          !pathContains.any((p) => path.contains(p.toLowerCase()))) {
        return false;
      }
    }
    if (providerIds.isNotEmpty) {
      final ids = _providerIds(item);
      if (!providerIds.any((k) => ids.containsKey(k.toLowerCase()))) {
        return false;
      }
    }
    return true;
  }

  static bool _anyIn(List<String> wanted, List<String> have) {
    final lower = {for (final h in have) h.toLowerCase()};
    return wanted.any((w) => lower.contains(w.toLowerCase()));
  }
}

// ---- sections ---------------------------------------------------------------

/// One typed section of a details page. The server picks `type` (and
/// `variant` for rows) and `props`; the client owns the drawing.
class ServerUiDetailSection {
  const ServerUiDetailSection({
    required this.id,
    required this.type,
    this.variant,
    this.props = const {},
  });

  /// Unique on the page; `order` refers to it. Defaults to `<type>:<n>`.
  final String id;

  /// row | text | facts | chapters | people | related
  final String type;

  /// For rows: collection | endpoint.
  final String? variant;
  final Map<String, Object?> props;

  String? prop(String key) => _str(props[key]);

  String? get title => prop('title');

  /// For an answer from an endpoint: how long it is fresh.
  Duration? get ttl {
    final t = props['ttlSeconds'];
    return t is int && t > 0 ? Duration(seconds: t) : null;
  }

  /// The stock section a placeholder stands for: `chapters` and `people`
  /// put the stock chapters and cast here; anything else is the server's.
  String? get stockId => switch (type) {
    'chapters' => 'chapters',
    'people' => 'cast',
    _ => null,
  };

  /// The URL this section reads, before templating. Null for sections drawn
  /// from the item or the library alone.
  String? get url => switch (type) {
    'related' => prop('url'),
    'row' when variant == 'endpoint' => prop('url'),
    'text' || 'facts' => prop('url'),
    _ => null,
  };

  /// Parses one entry. [index] numbers sections without an id. Returns null
  /// for a type or variant this client can't draw, or one missing what it
  /// needs.
  static ServerUiDetailSection? parse(Object? raw, int index) {
    final json = _map(raw);
    if (json == null) return null;
    // A slice 1 endpoint entry `{kind:"endpoint", url, title}` is a row too.
    if (_str(json['kind']) == 'endpoint') {
      final props = {...json}..remove('kind');
      return parse({
        'id': json['id'],
        'type': 'row',
        'variant': 'endpoint',
        'props': props,
      }, index);
    }
    final type = _str(json['type']);
    if (type == null || !serverUiDetailSectionTypes.contains(type)) {
      return null;
    }
    final variant = _str(json['variant']);
    final props = {...?_map(json['props'])};
    // Common props may also sit at the top level.
    for (final k in const ['title', 'url', 'body', 'ttlSeconds', 'row']) {
      if (!props.containsKey(k) && json.containsKey(k)) props[k] = json[k];
    }
    final section = ServerUiDetailSection(
      id: _str(json['id']) ?? '$type:$index',
      type: type,
      variant: variant,
      props: props,
    );
    return section._isComplete ? section : null;
  }

  bool get _isComplete => switch (type) {
    'row' => switch (variant) {
      'collection' => prop('id') != null,
      'endpoint' => prop('url') != null,
      _ => false,
    },
    'related' => prop('url') != null,
    'text' => prop('body') != null || prop('url') != null,
    'facts' => props['facts'] is List || prop('url') != null,
    _ => true,
  };
}

/// One `detailContent` rule.
class ServerUiDetailContentRule {
  const ServerUiDetailContentRule({
    this.match = const ServerUiItemMatch(),
    this.sections = const [],
    this.hide = const [],
    this.order = const [],
  });

  final ServerUiItemMatch match;
  final List<ServerUiDetailSection> sections;

  /// Canonical stock ids to leave out.
  final List<String> hide;

  /// Stock and server section ids, top to bottom.
  final List<String> order;

  static ServerUiDetailContentRule? parse(Object? raw, int firstIndex) {
    final json = _map(raw);
    if (json == null) return null;
    var index = firstIndex;
    return ServerUiDetailContentRule(
      match: ServerUiItemMatch.parse(json['match']),
      sections: [
        for (final s in _list(json['sections']))
          ?ServerUiDetailSection.parse(s, index++),
      ],
      hide: [
        for (final id in _strings(json['hide'])) serverUiCanonicalSectionId(id),
      ],
      order: [
        for (final id in _strings(json['order']))
          serverUiCanonicalSectionId(id),
      ],
    );
  }

  /// The `detailContent` list of a manifest's JSON.
  static List<ServerUiDetailContentRule> parseAll(Object? raw) {
    final rules = <ServerUiDetailContentRule>[];
    var index = 0;
    for (final r in _list(raw)) {
      final rule = parse(r, index);
      if (rule == null) continue;
      // Ids count every entry sent, so they stay put when one is skipped.
      index += _list(_map(r)?['sections']).length;
      rules.add(rule);
    }
    return rules;
  }

  /// Reads `detailContent` from a manifest's raw JSON. Never throws.
  static List<ServerUiDetailContentRule> fromManifestSource(String source) {
    if (source.isEmpty) return const [];
    try {
      final json = jsonDecode(source);
      return json is Map ? parseAll(json['detailContent']) : const [];
    } catch (_) {
      return const [];
    }
  }
}

// ---- plan -------------------------------------------------------------------

/// What every rule matching an item adds up to.
class ServerUiDetailContentPlan {
  const ServerUiDetailContentPlan({
    this.sections = const [],
    this.hide = const {},
    this.order = const [],
  });

  static const empty = ServerUiDetailContentPlan();

  final List<ServerUiDetailSection> sections;
  final Set<String> hide;
  final List<String> order;

  bool get isEmpty => sections.isEmpty && hide.isEmpty && order.isEmpty;

  /// The order to lay sections out in: the rule's `order`, or, when the
  /// sections place stock ones (`chapters`, `people`), the sections' own
  /// order; otherwise none (stock order, server sections after).
  List<String> get effectiveOrder {
    if (order.isNotEmpty) return order;
    if (sections.any((s) => s.stockId != null)) {
      return [for (final s in sections) s.stockId ?? s.id];
    }
    return const [];
  }

  /// The app's own Details setting ids to switch off for this item.
  Set<String> get hiddenSettingIds => serverUiDetailSettingIds(hide);

  /// Combines every rule matching [item], in manifest order: sections are
  /// concatenated, hides added up, and orders joined (first mention wins).
  static ServerUiDetailContentPlan resolve(
    List<ServerUiDetailContentRule> rules,
    Map<String, Object?> item, {
    Set<String> libraryIds = const {},
  }) {
    final sections = <ServerUiDetailSection>[];
    final hide = <String>{};
    final order = <String>[];
    for (final rule in rules) {
      if (!rule.match.matches(item, libraryIds: libraryIds)) continue;
      sections.addAll(rule.sections);
      hide.addAll(rule.hide);
      for (final id in rule.order) {
        if (!order.contains(id)) order.add(id);
      }
    }
    if (sections.isEmpty && hide.isEmpty && order.isEmpty) return empty;
    return ServerUiDetailContentPlan(sections: sections, hide: hide, order: order);
  }
}

/// Lays a page's sections out: stock entries ([stock], each with its stock
/// id from [idOf], null when unknown) minus hidden ones, followed by the
/// server's [server] entries (by section id), then reordered by
/// [ServerUiDetailContentPlan.effectiveOrder]: listed ids first, in that order (all
/// entries sharing an id move together), then the rest as they were.
List<T> serverUiArrangeSections<T>({
  required List<T> stock,
  required String? Function(T entry) idOf,
  required List<(String, T)> server,
  required ServerUiDetailContentPlan plan,
}) {
  final entries = <(String?, T)>[
    for (final s in stock)
      if (idOf(s) case final id when id == null || !plan.hide.contains(id))
        (id, s),
    for (final (id, s) in server)
      if (!plan.hide.contains(id)) (id, s),
  ];
  final order = plan.effectiveOrder;
  if (order.isEmpty) return [for (final (_, s) in entries) s];
  final listed = <T>[
    for (final id in order)
      for (final (eid, s) in entries)
        if (eid == id) s,
  ];
  final rest = <T>[
    for (final (eid, s) in entries)
      if (eid == null || !order.contains(eid)) s,
  ];
  return [...listed, ...rest];
}

// ---- templating -------------------------------------------------------------

final _placeholder = RegExp(r'\{\{\s*([A-Za-z0-9_.]+)\s*\}\}');

/// The value of one placeholder for [item], or null when it has none.
/// Names: id, name, type, year, parentId, seriesId, seasonId, libraryId,
/// serverId, `providerIds.<Key>` (any case), or any top-level scalar field of
/// the item by its server name (e.g. ProductionYear, PremiereDate).
String? serverUiTemplateValue(
  String name,
  Map<String, Object?> item, {
  String? libraryId,
}) {
  if (name.startsWith('providerIds.')) {
    return _providerIds(item)[name.substring(12).toLowerCase()];
  }
  final value = switch (name) {
    'id' => item['Id'],
    'name' => item['Name'],
    'type' => item['Type'],
    'year' =>
      item['ProductionYear'] ??
          (item['PremiereDate'] is String &&
                  (item['PremiereDate'] as String).length >= 4
              ? (item['PremiereDate'] as String).substring(0, 4)
              : null),
    'parentId' => item['ParentId'],
    'seriesId' => item['SeriesId'],
    'seasonId' => item['SeasonId'],
    'libraryId' => libraryId,
    'serverId' => item['ServerId'],
    _ => item[name],
  };
  if (value is String) return value.isEmpty ? null : value;
  if (value is num || value is bool) return '$value';
  return null;
}

/// [template] with every `{{name}}` filled from [item]. In a URL
/// ([encode] true) values are percent-encoded and a missing value makes the
/// whole result null, so a section never calls a half-filled URL. In text a
/// missing value is left empty.
String? serverUiTemplate(
  String template,
  Map<String, Object?> item, {
  bool encode = false,
  String? libraryId,
}) {
  var missing = false;
  final out = template.replaceAllMapped(_placeholder, (m) {
    final value = serverUiTemplateValue(m[1]!, item, libraryId: libraryId);
    if (value == null) {
      missing = true;
      return '';
    }
    return encode ? Uri.encodeComponent(value) : value;
  });
  return encode && missing ? null : out;
}

// ---- answers ----------------------------------------------------------------

/// One `{label, value}` fact. Values may be templated.
typedef ServerUiFact = ({String label, String value});

/// Facts from a section's `props.facts` or an endpoint's `{facts:[...]}`,
/// filled from [item]; a fact whose value comes out empty is left out.
List<ServerUiFact> serverUiParseFacts(
  Object? raw,
  Map<String, Object?> item, {
  String? libraryId,
}) => [
  for (final f in _list(raw))
    if (_map(f) case final m?)
      if ((_str(m['label']), _scalar(m['value'])) case (
        final label?,
        final value?,
      ))
        if (serverUiTemplate(value, item, libraryId: libraryId)?.trim()
            case final v? when v.isNotEmpty)
          (
            label: serverUiTemplate(label, item, libraryId: libraryId) ?? label,
            value: v,
          ),
];

/// A text section's `{title, body}` from an endpoint answer.
({String? title, String? body}) serverUiParseText(Object? answer) {
  final m = _map(answer);
  return (title: _str(m?['title']), body: _str(m?['body'] ?? m?['text']));
}

// ---- helpers ----------------------------------------------------------------

Map<String, String> _providerIds(Map<String, Object?> item) {
  final raw = item['ProviderIds'];
  if (raw is! Map) return const {};
  return {
    for (final e in raw.entries)
      e.key.toString().toLowerCase(): ?_scalar(e.value),
  };
}

String? _str(Object? v) {
  if (v is! String) return null;
  final t = v.trim();
  return t.isEmpty ? null : t;
}

String? _scalar(Object? v) => v is num || v is bool ? '$v' : _str(v);

Map<String, Object?>? _map(Object? v) =>
    v is Map ? v.map((k, val) => MapEntry(k.toString(), val)) : null;

List<Object?> _list(Object? v) => v is List ? v : const [];

List<String> _strings(Object? v) => [
  if (v is String)
    ?_str(v)
  else
    for (final e in _list(v)) ?_scalar(e),
];

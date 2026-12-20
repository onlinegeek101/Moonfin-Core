// server-ui: what a search answer endpoint sends back, as immutable models.
// Pure Dart, no Flutter. Lenient like the manifest: unknown section types,
// unknown action types and malformed entries are skipped, never fatal.
//
//   {"rev": "…", "sections": [
//     {"type": "answer", "text": "Three picks for a family night."},
//     {"type": "row", "title": "In your library", "itemIds": ["…"]},
//     {"type": "row", "title": "Not in the library", "tmdb": [
//        {"id": 244786, "mediaType": "movie", "title": "Whiplash", "year": 2014,
//         "poster": "https://…/poster.jpg",
//         "action": {"type": "endpoint", "url": "/Curator/Request", "body": {…}}}]},
//     {"type": "chips", "items": [{"label": "Only comedies", "q": "funny movies"}]}
//   ]}
//
// The slice 1 shape `{rows:[{title, itemIds[], tmdb[]}]}` is read as row
// sections, so an endpoint written for endpoint rows also answers search.

/// An action as data, shared shape with the detail actions (slice 2):
/// `{type, itemId, page, url, package, method, body, q, tmdb, mediaType}`.
class ServerUiSearchAction {
  const ServerUiSearchAction({
    required this.type,
    this.itemId,
    this.page,
    this.url,
    this.package,
    this.method,
    this.body,
    this.q,
    this.tmdb,
    this.mediaType,
    this.label,
  });

  /// Types this client runs. Anything else is dropped at parse time.
  static const types = <String>{
    'play', // itemId: start playback
    'openItem', // itemId: the stock detail page
    'openPage', // page: a manifest page
    'openUrl', // url: the system browser / app link
    'launch', // url (+ package): another app, via slice 2's launcher
    'endpoint', // url, method, body: fire and show the reply's message
    'search', // q: run another search
    'request', // tmdb, mediaType: the stock request (Seerr) page
  };

  final String type;
  final String? itemId;
  final String? page;
  final String? url;
  final String? package;

  /// For `endpoint`; POST by default.
  final String? method;
  final Map<String, Object?>? body;
  final String? q;
  final String? tmdb;
  final String? mediaType;

  /// Shown as the confirmation when an endpoint answers without a message.
  final String? label;

  static ServerUiSearchAction? parse(Object? json) {
    if (json is! Map) return null;
    var type = _str(json['type']);
    // Aliases from slice 1's action shape.
    if (type == 'navigate') {
      final target = _str(json['target']);
      type = switch (target) {
        'page' => 'openPage',
        'item' => 'openItem',
        'search' => 'search',
        _ => null,
      };
      if (type == 'openPage') {
        return ServerUiSearchAction(type: type!, page: _str(json['id']));
      }
      if (type == 'openItem') {
        return ServerUiSearchAction(type: type!, itemId: _str(json['id']));
      }
    }
    if (type == null || !types.contains(type)) return null;
    final body = json['body'];
    final action = ServerUiSearchAction(
      type: type,
      itemId: _str(json['itemId']) ?? _id(json['id']),
      page: _str(json['page']),
      url: _str(json['url']),
      package: _str(json['package']),
      method: _str(json['method'])?.toUpperCase(),
      body: body is Map ? body.map((k, v) => MapEntry('$k', v)) : null,
      q: _str(json['q']),
      tmdb: _id(json['tmdb']),
      mediaType: _str(json['mediaType']),
      label: _str(json['label']),
    );
    return action.isRunnable ? action : null;
  }

  /// Whether the fields the type needs are there.
  bool get isRunnable => switch (type) {
    'play' || 'openItem' => itemId != null,
    'openPage' => page != null,
    'openUrl' || 'launch' || 'endpoint' => url != null,
    'search' => q != null,
    'request' => tmdb != null,
    _ => false,
  };
}

/// A suggestion: tapping it searches [q], or runs [action] when given.
class ServerUiSearchChip {
  const ServerUiSearchChip({required this.label, this.q, this.action});

  final String label;
  final String? q;
  final ServerUiSearchAction? action;

  /// `{label, q}`, `{label, action}`, or a bare string (label and query).
  static ServerUiSearchChip? parse(Object? json) {
    if (json is String) {
      final s = _str(json);
      return s == null ? null : ServerUiSearchChip(label: s, q: s);
    }
    if (json is! Map) return null;
    final label = _str(json['label']) ?? _str(json['q']);
    final action = ServerUiSearchAction.parse(json['action']);
    final q = _str(json['q']) ?? (action == null ? label : null);
    if (label == null || (q == null && action == null)) return null;
    return ServerUiSearchChip(label: label, q: q, action: action);
  }
}

/// A title outside the library, drawn from what the response says.
class ServerUiSearchTmdbCard {
  const ServerUiSearchTmdbCard({
    required this.id,
    this.title,
    this.subtitle,
    this.poster,
    this.mediaType,
    this.action,
  });

  final String id;
  final String? title;
  final String? subtitle;

  /// Full image URL from the response.
  final String? poster;

  /// movie | tv
  final String? mediaType;
  final ServerUiSearchAction? action;

  /// What tapping does: the card's action, the row's, else the stock
  /// request page for this title.
  ServerUiSearchAction effectiveAction(ServerUiSearchAction? rowAction) =>
      action ??
      rowAction ??
      ServerUiSearchAction(type: 'request', tmdb: id, mediaType: mediaType);

  /// `{id, title, year|subtitle, poster|posterUrl, mediaType, action}`, or a
  /// bare id (only shown once the response names it).
  static ServerUiSearchTmdbCard? parse(Object? json) {
    if (json is! Map) return null;
    final id = _id(json['id']) ?? _id(json['tmdb']);
    final title = _str(json['title']) ?? _str(json['name']);
    final poster = _str(json['poster']) ?? _str(json['posterUrl']);
    if (id == null || (title == null && poster == null)) return null;
    final year = json['year'];
    return ServerUiSearchTmdbCard(
      id: id,
      title: title,
      subtitle:
          _str(json['subtitle']) ??
          (year is num ? '${year.toInt()}' : _str(year)),
      poster: poster,
      mediaType: _str(json['mediaType']),
      action: ServerUiSearchAction.parse(json['action']),
    );
  }
}

sealed class ServerUiSearchSection {
  const ServerUiSearchSection();
}

class ServerUiSearchAnswerText extends ServerUiSearchSection {
  const ServerUiSearchAnswerText(this.text, {this.title});
  final String text;
  final String? title;
}

class ServerUiSearchRow extends ServerUiSearchSection {
  const ServerUiSearchRow({
    required this.title,
    this.itemIds = const [],
    this.tmdb = const [],
    this.action,
  });

  final String title;

  /// Library items, in the server's order.
  final List<String> itemIds;

  /// Titles outside the library.
  final List<ServerUiSearchTmdbCard> tmdb;

  /// Default action for this row's tmdb cards.
  final ServerUiSearchAction? action;
}

class ServerUiSearchChips extends ServerUiSearchSection {
  const ServerUiSearchChips(this.items, {this.title});
  final List<ServerUiSearchChip> items;
  final String? title;
}

class ServerUiSearchAnswer {
  const ServerUiSearchAnswer({this.sections = const [], this.rev = ''});

  static const empty = ServerUiSearchAnswer();

  final List<ServerUiSearchSection> sections;
  final String rev;

  bool get isEmpty => sections.isEmpty;

  /// Every library id the rows ask for, once, in order.
  List<String> get itemIds => {
    for (final s in sections)
      if (s is ServerUiSearchRow) ...s.itemIds,
  }.toList();

  Iterable<ServerUiSearchChip> get chips => [
    for (final s in sections)
      if (s is ServerUiSearchChips) ...s.items,
  ];

  static ServerUiSearchAnswer parse(Object? json) {
    if (json is! Map) return empty;
    final rev = json['rev'];
    final sections = <ServerUiSearchSection>[];
    final raw = json['sections'];
    if (raw is List) {
      for (final s in raw) {
        final section = _section(s);
        if (section != null) sections.add(section);
      }
    }
    // Slice 1's endpoint row shape.
    final rows = json['rows'];
    if (raw is! List && rows is List) {
      for (final r in rows) {
        final section = _row(r);
        if (section != null) sections.add(section);
      }
    }
    return ServerUiSearchAnswer(
      sections: sections,
      rev: rev == null ? '' : '$rev',
    );
  }

  static ServerUiSearchSection? _section(Object? json) {
    if (json is! Map) return null;
    switch (_str(json['type'])) {
      case 'answer':
        final text = _str(json['text']);
        return text == null
            ? null
            : ServerUiSearchAnswerText(text, title: _str(json['title']));
      case 'row':
        return _row(json);
      case 'chips':
        final items = json['items'];
        final chips = items is List
            ? [for (final c in items) ?ServerUiSearchChip.parse(c)]
            : const <ServerUiSearchChip>[];
        return chips.isEmpty
            ? null
            : ServerUiSearchChips(chips, title: _str(json['title']));
    }
    return null;
  }

  static ServerUiSearchRow? _row(Object? json) {
    if (json is! Map) return null;
    final ids = json['itemIds'];
    final tmdb = json['tmdb'];
    final row = ServerUiSearchRow(
      title: _str(json['title']) ?? '',
      itemIds: [
        if (ids is List)
          for (final id in ids) ?_id(id),
      ],
      tmdb: [
        if (tmdb is List)
          for (final t in tmdb) ?ServerUiSearchTmdbCard.parse(t),
      ],
      action: ServerUiSearchAction.parse(json['action']),
    );
    return row.itemIds.isEmpty && row.tmdb.isEmpty ? null : row;
  }
}

String? _str(Object? v) {
  if (v is! String) return null;
  final t = v.trim();
  return t.isEmpty ? null : t;
}

/// Ids arrive as strings or numbers.
String? _id(Object? v) => v is num ? '${v.toInt()}' : _str(v);

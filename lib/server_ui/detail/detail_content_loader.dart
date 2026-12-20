// server-ui: loads what a details page's server sections show, for one item.
//
// Endpoint answers (endpoint rows, `related`, and text/facts read from a URL)
// are cached per user and resolved URL, so per item once the URL is
// templated with {{id}}. Inside the section's ttlSeconds (default 15 min) the
// cached answer is used as is; after it the stale answer still shows at once
// while a background fetch revalidates and updates the page in place. A
// failed fetch keeps the last answer. Calls go through the slice 1 HTTP
// helper, so the token only goes to the media server.

import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:server_core/server_core.dart';

import '../../data/models/aggregated_item.dart';
import '../../data/utils/blocked_ratings.dart';
import '../server_ui_endpoint_rows.dart' show ServerUiEndpointRow;
import '../server_ui_http.dart';
import 'detail_content_rules.dart';

const _defaultTtl = Duration(minutes: 15);

/// Library fields a details page row card reads.
const _fields =
    'DateCreated,Type,UserData,Overview,Genres,CommunityRating,CriticRating,'
    'OfficialRating,RunTimeTicks,ProductionYear,SeriesName,ParentIndexNumber,'
    'IndexNumber,Status,ImageTags,BackdropImageTags,ParentBackdropItemId,'
    'ParentBackdropImageTags,ParentThumbItemId,ParentThumbImageTag,SeriesId,'
    'SeriesPrimaryImageTag,ParentLogoItemId,ParentLogoImageTag,'
    'PrimaryImageTag,PrimaryImageAspectRatio';

/// What one server section draws, once loaded.
sealed class ServerUiDetailBlock {
  const ServerUiDetailBlock(this.id);

  /// The section id, which `order` refers to.
  final String id;
}

/// A row of library items (`row`, `related`).
final class ServerUiDetailItemsBlock extends ServerUiDetailBlock {
  const ServerUiDetailItemsBlock(super.id, this.title, this.items);
  final String title;
  final List<AggregatedItem> items;
}

/// A heading and a paragraph (`text`).
final class ServerUiDetailTextBlock extends ServerUiDetailBlock {
  const ServerUiDetailTextBlock(super.id, this.title, this.body);
  final String? title;
  final String body;
}

/// Label/value chips (`facts`).
final class ServerUiDetailFactsBlock extends ServerUiDetailBlock {
  const ServerUiDetailFactsBlock(super.id, this.title, this.facts);
  final String? title;
  final List<ServerUiFact> facts;
}

/// Where a stock section goes (`chapters`, `people`). The style draws it.
final class ServerUiDetailStockBlock extends ServerUiDetailBlock {
  const ServerUiDetailStockBlock(super.id, this.stockId);
  final String stockId;
}

// ---- endpoint answer cache (shared by every details page) -------------------

class _Answer {
  _Answer(this.body, this.at);
  final Object? body;
  final DateTime at;
}

final Map<String, _Answer> _answers = {};
final Map<String, Future<_Answer?>> _inFlight = {};

@visibleForTesting
void serverUiClearDetailAnswers() {
  _answers.clear();
  _inFlight.clear();
}

/// Whether an answer fetched at [at] is still fresh at [now].
@visibleForTesting
bool serverUiDetailAnswerFresh(DateTime at, DateTime now, Duration? ttl) =>
    now.difference(at) < (ttl ?? _defaultTtl);

Future<_Answer?> _fetch(MediaServerClient client, Uri url, String key) =>
    _inFlight[key] ??= () async {
      try {
        final response = await serverUiDio().get<Object?>(
          url.toString(),
          options: Options(
            headers: {
              'Accept': 'application/json',
              ...await serverUiAuthHeaders(client, url),
            },
          ),
        );
        var body = response.data;
        if (body is String) body = jsonDecode(body);
        return _answers[key] = _Answer(body, DateTime.now());
      } catch (e) {
        debugPrint('[ServerUi] detail section failed: $e');
        return null;
      } finally {
        unawaited(Future<void>(() => _inFlight.remove(key)));
      }
    }();

// ---- per-item content -------------------------------------------------------

/// The server's content for one details page. The page's scope owns it and
/// rebuilds the page when it notifies.
class ServerUiDetailContent extends ChangeNotifier {
  ServerUiDetailContent({required this.client, required this.itemId});

  final MediaServerClient client;
  final String itemId;

  List<ServerUiDetailContentRule> _rules = const [];
  Map<String, Object?> _item = const {};
  Set<String> _libraryIds = const {};
  bool _ancestorsAsked = false;
  bool _disposed = false;

  ServerUiDetailContentPlan _plan = ServerUiDetailContentPlan.empty;
  ServerUiDetailContentPlan get plan => _plan;

  /// Answers by section id, and the URL each came from.
  final Map<String, Object?> _bodies = {};

  /// URLs fetched (or tried) for this page, so a failing or slow endpoint is
  /// asked once per visit, not on every rebuild.
  final Set<String> _asked = {};
  final Map<String, String> _bodyUrls = {};

  /// Library items by section id, and the ids they were loaded for.
  final Map<String, List<AggregatedItem>> _items = {};
  final Map<String, String> _itemKeys = {};

  String? get _libraryId => _libraryIds.firstOrNull;

  /// Re-plans for [item] under [rules]. Synchronous and quiet (it runs in a
  /// build); loads it starts notify when they land.
  void update(AggregatedItem item, List<ServerUiDetailContentRule> rules) {
    _rules = rules;
    _item = item.rawData;
    final parent = item.parentId;
    if (parent != null && !_libraryIds.contains(parent)) {
      _libraryIds = {..._libraryIds, parent};
    }
    _plan = ServerUiDetailContentPlan.resolve(
      rules,
      _item,
      libraryIds: _libraryIds,
    );
    if (!_ancestorsAsked && rules.any((r) => r.match.usesLibraryIds)) {
      _ancestorsAsked = true;
      unawaited(_loadLibraries());
    }
    for (final section in _plan.sections) {
      _load(section);
    }
  }

  /// The item's libraries, so `libraryIds` rules can match items that sit
  /// in folders below the library.
  Future<void> _loadLibraries() async {
    try {
      final ancestors = await client.itemsApi.getAncestors(itemId);
      final ids = {
        ..._libraryIds,
        for (final a in ancestors)
          if (a['Type'] == 'CollectionFolder' && a['Id'] != null)
            '${a['Id']}',
      };
      if (_disposed || ids.length == _libraryIds.length) return;
      // The library comes first, for {{libraryId}}.
      final library = ids.difference(_libraryIds);
      _libraryIds = {...library, ..._libraryIds};
      _plan = ServerUiDetailContentPlan.resolve(
        _rules,
        _item,
        libraryIds: _libraryIds,
      );
      for (final section in _plan.sections) {
        _load(section);
      }
      notifyListeners();
    } catch (_) {
      // Offline or unsupported: only the parent folder counts.
    }
  }

  void _load(ServerUiDetailSection section) {
    final template = section.url;
    if (template != null) {
      final url = serverUiTemplate(
        template,
        _item,
        encode: true,
        libraryId: _libraryId,
      );
      if (url == null) return;
      final resolved = serverUiResolve(client, url, {
        'userId': client.userId ?? '',
      });
      final key = '${client.userId}|$resolved';
      final cached = _answers[key];
      if (cached != null) _setBody(section, key, cached.body, notify: false);
      final stale =
          cached == null ||
          !serverUiDetailAnswerFresh(cached.at, DateTime.now(), section.ttl);
      if (stale && _asked.add(key)) {
        unawaited(
          _fetch(client, resolved, key).then((answer) {
            if (answer != null) _setBody(section, key, answer.body);
          }),
        );
      }
      return;
    }
    if (section.type == 'row' && section.variant == 'collection') {
      final id = serverUiTemplate(
        section.prop('id')!,
        _item,
        encode: true,
        libraryId: _libraryId,
      );
      if (id == null) return;
      unawaited(_loadChildren(section, Uri.decodeComponent(id)));
    }
  }

  void _setBody(
    ServerUiDetailSection section,
    String key,
    Object? body, {
    bool notify = true,
  }) {
    if (_disposed) return;
    final same =
        _bodyUrls[section.id] == key && _jsonEquals(_bodies[section.id], body);
    _bodies[section.id] = body;
    _bodyUrls[section.id] = key;
    if (section.type == 'row' || section.type == 'related') {
      final rows = ServerUiEndpointRow.parseAnswer(body);
      final index = section.props['row'] is int ? section.props['row'] as int : 0;
      final ids = index < rows.length ? rows[index].itemIds : const <String>[];
      unawaited(_loadIds(section, ids));
      return;
    }
    if (notify && !same) notifyListeners();
  }

  /// The children of a collection or folder, without this item.
  Future<void> _loadChildren(ServerUiDetailSection section, String id) async {
    final key = 'children:$id';
    if (_itemKeys[section.id] == key) return;
    _itemKeys[section.id] = key;
    try {
      final limit = section.props['limit'];
      final response = await client.itemsApi.getItems(
        parentId: id,
        sortBy: section.prop('sortBy') ?? 'PremiereDate,SortName',
        sortOrder: section.prop('sortOrder') ?? 'Ascending',
        limit: limit is int && limit > 0 ? limit + 1 : 41,
        fields: _fields,
        enableTotalRecordCount: false,
      );
      _setItems(section, key, [
        for (final raw in (response['Items'] as List? ?? const []))
          if (raw is Map<String, dynamic> && '${raw['Id']}' != itemId)
            AggregatedItem(id: '${raw['Id']}', serverId: client.baseUrl, rawData: raw),
      ]);
    } catch (e) {
      // Kept as asked: the next visit tries again, not the next rebuild.
      debugPrint('[ServerUi] detail collection failed: $e');
    }
  }

  /// The library items for [ids], in the endpoint's order.
  Future<void> _loadIds(ServerUiDetailSection section, List<String> ids) async {
    final wanted = [
      for (final id in ids)
        if (id != itemId) id,
    ];
    final key = 'ids:${wanted.join(',')}';
    if (_itemKeys[section.id] == key) return;
    _itemKeys[section.id] = key;
    // Never notify inside the build that started this.
    await Future<void>.value();
    if (wanted.isEmpty) return _setItems(section, key, const []);
    try {
      final response = await client.itemsApi.getItems(
        ids: wanted,
        fields: _fields,
        enableTotalRecordCount: false,
      );
      final byId = <String, AggregatedItem>{
        for (final raw in (response['Items'] as List? ?? const []))
          if (raw is Map<String, dynamic>)
            '${raw['Id']}': AggregatedItem(
              id: '${raw['Id']}',
              serverId: client.baseUrl,
              rawData: raw,
            ),
      };
      _setItems(section, key, [for (final id in wanted) ?byId[id]]);
    } catch (e) {
      debugPrint('[ServerUi] detail row items failed: $e');
    }
  }

  void _setItems(
    ServerUiDetailSection section,
    String key,
    List<AggregatedItem> items,
  ) {
    if (_disposed || _itemKeys[section.id] != key) return;
    final limit = section.props['limit'];
    final kept = withoutBlockedItems(items);
    _items[section.id] = limit is int && limit > 0
        ? kept.take(limit).toList()
        : kept;
    notifyListeners();
  }

  /// The plan's sections that have something to show, in plan order.
  List<ServerUiDetailBlock> get blocks => [
    for (final s in _plan.sections) ?_block(s),
  ];

  ServerUiDetailBlock? _block(ServerUiDetailSection s) {
    final stock = s.stockId;
    if (stock != null) return ServerUiDetailStockBlock(s.id, stock);
    switch (s.type) {
      case 'row':
      case 'related':
        final items = _items[s.id];
        if (items == null || items.isEmpty) return null;
        var title = s.title == null
            ? null
            : serverUiTemplate(s.title!, _item, libraryId: _libraryId);
        if (title == null || title.isEmpty) {
          final rows = ServerUiEndpointRow.parseAnswer(_bodies[s.id]);
          final index = s.props['row'] is int ? s.props['row'] as int : 0;
          title = index < rows.length ? rows[index].title : '';
        }
        return ServerUiDetailItemsBlock(s.id, title, items);
      case 'text':
        final answer = s.url == null ? null : serverUiParseText(_bodies[s.id]);
        final body = answer?.body ?? s.prop('body');
        if (body == null) return null;
        final filled = serverUiTemplate(body, _item, libraryId: _libraryId);
        if (filled == null || filled.trim().isEmpty) return null;
        final title = answer?.title ?? s.title;
        return ServerUiDetailTextBlock(
          s.id,
          title == null
              ? null
              : serverUiTemplate(title, _item, libraryId: _libraryId),
          filled.trim(),
        );
      case 'facts':
        final body = _bodies[s.id];
        final raw = s.url == null
            ? s.props['facts']
            : (body is Map ? body['facts'] : body);
        final facts = serverUiParseFacts(raw, _item, libraryId: _libraryId);
        if (facts.isEmpty) return null;
        return ServerUiDetailFactsBlock(s.id, s.title, facts);
    }
    return null;
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

bool _jsonEquals(Object? a, Object? b) {
  if (identical(a, b)) return true;
  try {
    return jsonEncode(a) == jsonEncode(b);
  } catch (_) {
    return false;
  }
}

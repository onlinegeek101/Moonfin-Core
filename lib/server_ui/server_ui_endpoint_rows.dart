// server-ui: endpoint rows. A page section `{kind:"endpoint", url, title,
// ttlSeconds, row, itemTypes}` asks a URL for `{rows:[{title, itemIds[], tmdb[]}]}` and
// shows the chosen row (index `row`, default 0) as a stock home row of
// library items, in the endpoint's order. `itemTypes` (what the endpoint
// returns, e.g. ["Video"]) lets the loading row take the shape a card rule
// gives those items, so nothing moves when it fills in.
//
// Caching is stale-while-revalidate: inside ttlSeconds the last answer is
// used as is; after it, the last answer is still shown at once and a fresh
// one is fetched in the background for the next Home load (Home's own row
// cache covers cold starts). A failed fetch keeps the last answer.
//
// A row never reorders under the viewer: the order first shown this session
// (Home's cached row, or the first answer) is kept; titles the server adds
// go at the end and ones it drops leave. A new session takes the server's
// order.

import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:get_it/get_it.dart';
import 'package:server_core/server_core.dart';

import '../data/models/aggregated_item.dart';
import '../data/models/home_row.dart';
import '../preference/home_section_config.dart';
import '../data/utils/blocked_ratings.dart';
import 'server_ui_http.dart';

/// The pluginSection that marks an endpoint row's config.
const serverUiEndpointSection = 'server-ui-endpoint';

const _defaultTtl = Duration(minutes: 15);

/// Library fields a home card reads.
const _fields =
    'DateCreated,Type,UserData,Overview,Genres,CommunityRating,CriticRating,'
    'OfficialRating,RunTimeTicks,ProductionYear,SeriesName,ParentIndexNumber,'
    'IndexNumber,Status,ImageTags,BackdropImageTags,ParentBackdropItemId,'
    'ParentBackdropImageTags,ParentThumbItemId,ParentThumbImageTag,SeriesId,'
    'SeriesPrimaryImageTag,ParentLogoItemId,ParentLogoImageTag,'
    'PrimaryImageTag,PrimaryImageAspectRatio';

/// The declarative config an endpoint section maps to.
HomeSectionConfig serverUiEndpointConfig({
  required String serverId,
  required String url,
  String? title,
  int? ttlSeconds,
  int row = 0,
  List<String> itemTypes = const [],
}) => HomeSectionConfig.pluginDynamic(
  serverId: serverId,
  pluginSection: serverUiEndpointSection,
  pluginAdditionalData: jsonEncode({
    'url': url,
    'ttlSeconds': ?ttlSeconds,
    'row': row,
    if (itemTypes.isNotEmpty) 'itemTypes': itemTypes,
  }),
  // Empty, not null, so the loading placeholder isn't titled with the marker.
  pluginDisplayText: title ?? '',
  pluginSource: HomeSectionPluginSource.server,
);

/// The item types an endpoint row declared (`itemTypes`), read back from
/// its row id (the config's stableId, which ends in the section's data), or
/// empty.
List<String> serverUiEndpointItemTypes(String rowId) {
  const marker = ':$serverUiEndpointSection:';
  final at = rowId.indexOf(marker);
  if (at < 0) return const [];
  try {
    final data = jsonDecode(rowId.substring(at + marker.length));
    if (data is Map && data['itemTypes'] is List) {
      return [
        for (final t in data['itemTypes'] as List)
          if (t is String) t,
      ];
    }
  } on FormatException {
    // Not ours.
  }
  return const [];
}

bool serverUiIsEndpointRow(HomeSectionConfig cfg) =>
    cfg.isPluginDynamic && cfg.pluginSection == serverUiEndpointSection;

/// One row of an endpoint answer.
class ServerUiEndpointRow {
  const ServerUiEndpointRow({
    required this.title,
    this.itemIds = const [],
    this.tmdb = const [],
  });

  final String title;
  final List<String> itemIds;

  /// Titles outside the library. Parsed; shown once Seerr-style cards land.
  final List<String> tmdb;

  static List<ServerUiEndpointRow> parseAnswer(Object? json) {
    final rows = json is Map ? json['rows'] : null;
    if (rows is! List) return const [];
    List<String> strings(Object? v) => [
      if (v is List)
        for (final e in v)
          if (e != null && '$e'.isNotEmpty) '$e',
    ];
    return [
      for (final r in rows)
        if (r is Map)
          ServerUiEndpointRow(
            title: r['title'] is String ? r['title'] as String : '',
            itemIds: strings(r['itemIds']),
            tmdb: strings(r['tmdb']),
          ),
    ];
  }
}

class _Answer {
  _Answer(this.rows, this.at);
  final List<ServerUiEndpointRow> rows;
  final DateTime at;
}

final Map<String, _Answer> _answers = {};
final Map<String, Future<_Answer?>> _inFlight = {};

/// Each row's item order as first shown this session, by row id.
final Map<String, List<String>> _sessionOrder = {};

/// [ids] in [order]'s sequence, then the ones [order] lacks, in theirs.
@visibleForTesting
List<String> serverUiKeepOrder(List<String> ids, List<String>? order) {
  if (order == null || order.isEmpty) return ids;
  final rank = {for (final (i, id) in order.indexed) id: i};
  final known = [for (final id in ids) if (rank.containsKey(id)) id]
    ..sort((a, b) => rank[a]!.compareTo(rank[b]!));
  return [...known, for (final id in ids) if (!rank.containsKey(id)) id];
}

/// Forgets every answer, so a test starts cold.
@visibleForTesting
void debugResetServerUiEndpointRows() {
  _answers.clear();
  _inFlight.clear();
  _sessionOrder.clear();
}

/// Loads the row [cfg] describes. Never throws for a bad answer; an empty
/// row is dropped by Home like any other.
Future<List<HomeRow>> serverUiLoadEndpointRow(
  HomeSectionConfig cfg, {
  required String serverId,
  bool forceRefresh = false,
  List<AggregatedItem>? shown,
}) async {
  final getIt = GetIt.instance;
  if (!getIt.isRegistered<MediaServerClient>()) return const [];
  final client = getIt<MediaServerClient>();
  final Map<String, dynamic> data;
  try {
    data = jsonDecode(cfg.pluginAdditionalData ?? '') as Map<String, dynamic>;
  } catch (_) {
    return const [];
  }
  final url = data['url'];
  if (url is! String || url.isEmpty) return const [];
  final ttl = data['ttlSeconds'] is int
      ? Duration(seconds: data['ttlSeconds'] as int)
      : _defaultTtl;
  final index = data['row'] is int ? data['row'] as int : 0;

  final resolved = serverUiResolve(client, url, {
    'userId': client.userId ?? '',
  });
  final key = '${client.userId}|$resolved';
  final cached = _answers[key];
  _Answer? answer = cached;
  final stale =
      cached == null || DateTime.now().difference(cached.at) >= ttl;
  if (forceRefresh || cached == null) {
    answer = await _fetch(client, resolved, key) ?? cached;
  } else if (stale) {
    unawaited(_fetch(client, resolved, key)); // Revalidate in the background.
  }
  if (answer == null || index >= answer.rows.length) return const [];
  final row = answer.rows[index];
  final rowId = cfg.stableId;
  final order = _sessionOrder[rowId] ??= [
    for (final i in shown ?? const <AggregatedItem>[]) i.id,
  ];
  final ids = serverUiKeepOrder(row.itemIds, order);
  _sessionOrder[rowId] = ids;
  final items = await _items(client, ids, serverId);
  final title = cfg.pluginDisplayText ?? row.title;
  return [
    HomeRow(
      id: cfg.stableId,
      title: title.isEmpty ? row.title : title,
      rowType: HomeRowType.pluginDynamic,
      items: items,
      totalCount: items.length,
    ),
  ];
}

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
        final answer = _Answer(
          ServerUiEndpointRow.parseAnswer(body),
          DateTime.now(),
        );
        _answers[key] = answer;
        return answer;
      } catch (e) {
        debugPrint('[ServerUi] endpoint row failed: $e');
        return null;
      } finally {
        unawaited(Future<void>(() => _inFlight.remove(key)));
      }
    }();

/// The library items for [ids], in the endpoint's order.
Future<List<AggregatedItem>> _items(
  MediaServerClient client,
  List<String> ids,
  String serverId,
) async {
  if (ids.isEmpty) return const [];
  final response = await client.itemsApi.getItems(
    ids: ids,
    fields: _fields,
    enableTotalRecordCount: false,
  );
  final byId = <String, AggregatedItem>{
    for (final raw in (response['Items'] as List? ?? const []))
      if (raw is Map<String, dynamic>)
        '${raw['Id']}': AggregatedItem(
          id: '${raw['Id']}',
          serverId: serverId,
          rawData: raw,
        ),
  };
  return withoutBlockedItems([
    for (final id in ids) ?byId[id],
  ]);
}

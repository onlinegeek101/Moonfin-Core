// server-ui: the HTTP side of search answers. Agnostic about what answers: the
// endpoint gets the question and some page context, and whatever agent runs
// behind it (a model, a rules engine, a fixed list) sends typed sections.
//
//   GET  <answerUrl>?q=…&userId=…&page=…&device=tv|mobile|desktop&kids=false
//   POST <answerUrl>  {"q": "…", "userId": "…",
//                      "context": {"page": "…", "device": "tv", "kids": false}}
//
// Relative URLs resolve against the media server; the account token only goes
// to the media server's own origin (server_ui_http.dart).

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:get_it/get_it.dart';
import 'package:server_core/server_core.dart';

import '../../data/models/aggregated_item.dart';
import '../../data/utils/blocked_ratings.dart';
import '../../preference/user_preferences.dart';
import '../../util/platform_detection.dart';
import '../server_ui_controller.dart';
import '../server_ui_http.dart';
import 'server_ui_search_answer.dart';
import 'server_ui_search_answers.dart';
import 'server_ui_search_config.dart';

/// Library fields a search result card reads.
const _fields =
    'PrimaryImageAspectRatio,CanDelete,MediaSourceCount,ProductionYear,'
    'Status,EndDate,ChildCount,RunTimeTicks,UserData,ImageTags,'
    'BackdropImageTags,ParentBackdropItemId,ParentBackdropImageTags,SeriesName,'
    'SeriesId,ParentIndexNumber,IndexNumber,OfficialRating,CommunityRating';

/// Search answers for the search screen, set up from the active manifest.
/// Off (stock search) without a manifest, inside one library's search, and
/// in tests where nothing is registered.
ServerUiSearchAnswers serverUiSearchAnswers({String? scopedLibraryId}) {
  final config = ServerUiSearchConfig.of(ServerUiController.maybe?.manifest);
  final getIt = GetIt.instance;
  if (identical(config, ServerUiSearchConfig.none) ||
      (scopedLibraryId != null && scopedLibraryId.isNotEmpty) ||
      !getIt.isRegistered<MediaServerClient>()) {
    return ServerUiSearchAnswers.off();
  }
  final client = getIt<MediaServerClient>();
  final answerUrl = config.answerUrl;
  final suggestionsUrl = config.suggestionsUrl;
  final answers = ServerUiSearchAnswers(
    config: config,
    fetch: answerUrl == null
        ? null
        : (q, cancel) => _fetch(client, config, answerUrl, q, cancel),
    fetchSuggestions: suggestionsUrl == null
        ? null
        : (q, cancel) => _fetch(client, config, suggestionsUrl, q, cancel),
    cacheScope: '${client.baseUrl}|${client.userId}|$answerUrl',
  );
  answers.loadSuggestions();
  return answers;
}

bool get _kidsMode =>
    GetIt.instance.isRegistered<UserPreferences>() &&
    GetIt.instance<UserPreferences>().get(UserPreferences.kidsModeEnabled);

/// Whether a server answer replaces Moonbase's smart search right now.
bool serverUiSearchAnswersActive() =>
    ServerUiSearchConfig.of(ServerUiController.maybe?.manifest).answersEnabled;

Future<ServerUiSearchResult?> _fetch(
  MediaServerClient client,
  ServerUiSearchConfig config,
  String url,
  String q,
  ServerUiSearchCancel cancel,
) async {
  final page = ServerUiController.maybe?.activePage?.id;
  final context = <String, Object>{
    'page': ?page,
    'device': PlatformDetection.formFactor,
    'kids': _kidsMode,
  };
  final userId = client.userId ?? '';
  final resolved = config.post
      ? serverUiResolve(client, url)
      : serverUiResolve(client, url, {
          'q': q,
          'userId': userId,
          for (final e in context.entries) e.key: '${e.value}',
        });
  final token = CancelToken();
  cancel.onCancel(token.cancel);
  final options = Options(
    method: config.post ? 'POST' : 'GET',
    headers: {
      'Accept': 'application/json',
      ...await serverUiAuthHeaders(client, resolved),
    },
    contentType: config.post ? Headers.jsonContentType : null,
  );
  if (cancel.isCancelled) return null;
  final response = await serverUiDio().request<Object?>(
    resolved.toString(),
    data: config.post ? {'q': q, 'userId': userId, 'context': context} : null,
    options: options,
    cancelToken: token,
  );
  var body = response.data;
  if (body is String) body = jsonDecode(body);
  final answer = ServerUiSearchAnswer.parse(body);
  final ids = answer.itemIds;
  if (ids.isEmpty || cancel.isCancelled) {
    return ServerUiSearchResult(answer);
  }
  final items = await client.itemsApi.getItems(
    ids: ids,
    fields: _fields,
    enableTotalRecordCount: false,
  );
  final found = withoutBlockedItems([
    for (final raw in (items['Items'] as List? ?? const []))
      if (raw is Map<String, dynamic>)
        AggregatedItem(
          id: '${raw['Id']}',
          serverId: raw['ServerId']?.toString() ?? '',
          rawData: raw,
        ),
  ]);
  return ServerUiSearchResult(answer, {for (final i in found) i.id: i});
}

/// Calls an `endpoint` action. Returns the reply's `message`, if any.
Future<String?> serverUiSearchCallEndpoint(ServerUiSearchAction action) async {
  final client = GetIt.instance<MediaServerClient>();
  final resolved = serverUiResolve(client, action.url!);
  final method = action.method ?? 'POST';
  final response = await serverUiDio().request<Object?>(
    resolved.toString(),
    data: method == 'GET' ? null : (action.body ?? const {}),
    options: Options(
      method: method,
      headers: {
        'Accept': 'application/json',
        ...await serverUiAuthHeaders(client, resolved),
      },
      contentType: method == 'GET' ? null : Headers.jsonContentType,
    ),
  );
  var body = response.data;
  if (body is String && body.trim().startsWith('{')) body = jsonDecode(body);
  final message = body is Map ? body['message'] : null;
  return message is String && message.trim().isNotEmpty ? message : null;
}

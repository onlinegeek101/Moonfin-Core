// server-ui: the manifest's `search` block. Pure Dart, no Flutter.
//
//   "search": {
//     "answerUrl": "/Curator/SearchAnswer",   // off when absent: stock search
//     "method": "GET" | "POST",
//     "minChars": 3, "debounceMs": 400, "cacheSeconds": 120, "timeoutMs": 15000,
//     "placement": "above" | "below",          // answer rows vs stock rows
//     "voice": true,                           // false hides the in-app mic
//     "title": "Ask",                          // label while an answer loads
//     "suggestions": [{"label": "Funny tonight", "q": "something funny"}],
//     "suggestionsUrl": "/Curator/SearchAnswer"  // chips sections, q=""
//   }
//
// The top-level `searchAnswerUrl` from slice 1 stays a legacy alias for
// `search.answerUrl`. Parsed from the manifest's raw JSON here, so the
// shared manifest model needs no new fields.

import 'dart:convert';

import '../server_ui_manifest.dart';
import 'server_ui_search_answer.dart';

enum ServerUiSearchPlacement { above, below }

class ServerUiSearchConfig {
  const ServerUiSearchConfig({
    this.answerUrl,
    this.post = false,
    this.minChars = defaultMinChars,
    this.debounce = const Duration(milliseconds: defaultDebounceMs),
    this.cacheTtl = const Duration(seconds: defaultCacheSeconds),
    this.timeout = const Duration(milliseconds: defaultTimeoutMs),
    this.placement = ServerUiSearchPlacement.above,
    this.voice = true,
    this.title,
    this.suggestions = const [],
    this.suggestionsUrl,
  });

  static const defaultMinChars = 3;
  static const defaultDebounceMs = 400;
  static const defaultCacheSeconds = 120;
  static const defaultTimeoutMs = 15000;

  /// No manifest, or a manifest without a `search` block: stock search.
  static const none = ServerUiSearchConfig();

  /// Where questions go. Null keeps stock search (and Moonbase smart search).
  final String? answerUrl;

  /// POST a JSON body instead of GET query parameters.
  final bool post;
  final int minChars;
  final Duration debounce;
  final Duration cacheTtl;
  final Duration timeout;
  final ServerUiSearchPlacement placement;
  final bool voice;
  final String? title;

  /// Chips on the empty search screen.
  final List<ServerUiSearchChip> suggestions;

  /// Answers `{sections:[{type:"chips", ...}]}` for the empty screen.
  final String? suggestionsUrl;

  bool get answersEnabled => answerUrl != null;
  bool get placeAbove => placement == ServerUiSearchPlacement.above;

  static ServerUiSearchConfig parse(Map<String, Object?> manifest) {
    final raw = manifest['search'];
    final search = raw is Map ? raw : const <String, Object?>{};
    final legacy = _str(manifest['searchAnswerUrl']);
    final suggestions = search['suggestions'];
    return ServerUiSearchConfig(
      answerUrl: _str(search['answerUrl']) ?? legacy,
      post: _str(search['method'])?.toUpperCase() == 'POST',
      minChars: _int(search['minChars'], defaultMinChars, min: 1, max: 64),
      debounce: Duration(
        milliseconds: _int(
          search['debounceMs'],
          defaultDebounceMs,
          min: 0,
          max: 5000,
        ),
      ),
      cacheTtl: Duration(
        seconds: _int(
          search['cacheSeconds'],
          defaultCacheSeconds,
          min: 0,
          max: 86400,
        ),
      ),
      timeout: Duration(
        milliseconds: _int(
          search['timeoutMs'],
          defaultTimeoutMs,
          min: 1000,
          max: 60000,
        ),
      ),
      placement: _str(search['placement']) == 'below'
          ? ServerUiSearchPlacement.below
          : ServerUiSearchPlacement.above,
      voice: search['voice'] is bool ? search['voice'] as bool : true,
      title: _str(search['title']),
      suggestions: suggestions is List
          ? [for (final c in suggestions) ?ServerUiSearchChip.parse(c)]
          : const [],
      suggestionsUrl: _str(search['suggestionsUrl']),
    );
  }

  static final Expando<ServerUiSearchConfig> _byManifest = Expando();

  /// The search config of [manifest], decoded once per manifest instance.
  static ServerUiSearchConfig of(ServerUiManifest? manifest) {
    if (manifest == null) return none;
    final cached = _byManifest[manifest];
    if (cached != null) return cached;
    ServerUiSearchConfig config;
    try {
      final json = jsonDecode(manifest.raw);
      config = json is Map
          ? parse(json.map((k, v) => MapEntry(k.toString(), v)))
          : none;
    } catch (_) {
      config = none;
    }
    // A manifest built in code (no raw JSON) still honours the legacy field.
    if (!config.answersEnabled && manifest.searchAnswerUrl != null) {
      config = ServerUiSearchConfig(answerUrl: manifest.searchAnswerUrl);
    }
    return _byManifest[manifest] = config;
  }
}

String? _str(Object? v) {
  if (v is! String) return null;
  final t = v.trim();
  return t.isEmpty ? null : t;
}

int _int(Object? v, int fallback, {required int min, required int max}) =>
    v is num ? v.toInt().clamp(min, max) : fallback;

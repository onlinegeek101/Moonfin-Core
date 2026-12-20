// server-ui: the state behind server search answers, kept apart from the stock
// SearchViewModel so stock results keep their own timing. The screen feeds it
// every query change; it waits `debounceMs`, asks the endpoint, cancels the
// request a newer query makes stale, and caches answers per query for
// `cacheSeconds`. Stock results never wait for it.
//
// No widgets and no HTTP here: the fetch is injected, so the debounce,
// cancel and cache rules are unit tested with fake timers.

import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../../data/models/aggregated_item.dart';
import 'server_ui_search_answer.dart';
import 'server_ui_search_config.dart';

/// Cancellation handed to a fetch. The HTTP fetch maps it to a Dio
/// CancelToken; a cancelled fetch's result is dropped either way.
class ServerUiSearchCancel {
  bool _cancelled = false;
  final List<void Function()> _onCancel = [];

  bool get isCancelled => _cancelled;

  void onCancel(void Function() callback) {
    if (_cancelled) {
      callback();
    } else {
      _onCancel.add(callback);
    }
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final c in _onCancel) {
      c();
    }
    _onCancel.clear();
  }
}

/// An answer with the library items its rows name, ready to draw.
class ServerUiSearchResult {
  const ServerUiSearchResult(this.answer, [this.items = const {}]);

  final ServerUiSearchAnswer answer;

  /// Library items by id. Ids the library doesn't return are left out.
  final Map<String, AggregatedItem> items;

  /// The items of [row], in the row's order.
  List<AggregatedItem> itemsOf(ServerUiSearchRow row) => [
    for (final id in row.itemIds) ?items[id],
  ];
}

typedef ServerUiSearchFetch = Future<ServerUiSearchResult?> Function(
  String q,
  ServerUiSearchCancel cancel,
);

class _Cached {
  _Cached(this.result, this.at);
  final ServerUiSearchResult result;
  final DateTime at;
}

/// Answers by query, shared by every search screen of the session so going
/// back to a question is instant. Least recently used entries go first.
class ServerUiSearchCache {
  ServerUiSearchCache({this.capacity = 32});

  static final shared = ServerUiSearchCache();

  final int capacity;
  final LinkedHashMap<String, _Cached> _entries = LinkedHashMap();

  ServerUiSearchResult? get(String key, Duration ttl, DateTime now) {
    final hit = _entries.remove(key);
    if (hit == null) return null;
    if (now.difference(hit.at) >= ttl) return null;
    _entries[key] = hit;
    return hit.result;
  }

  void put(String key, ServerUiSearchResult result, DateTime now) {
    _entries.remove(key);
    _entries[key] = _Cached(result, now);
    while (_entries.length > capacity) {
      _entries.remove(_entries.keys.first);
    }
  }

  void clear() => _entries.clear();
}

class ServerUiSearchAnswers extends ChangeNotifier {
  ServerUiSearchAnswers({
    this.config = ServerUiSearchConfig.none,
    ServerUiSearchFetch? fetch,
    ServerUiSearchFetch? fetchSuggestions,
    ServerUiSearchCache? cache,
    this.cacheScope = '',
    DateTime Function()? now,
  }) : _fetch = fetch,
       _fetchSuggestions = fetchSuggestions,
       _cache = cache ?? ServerUiSearchCache.shared,
       _now = now ?? DateTime.now,
       _suggestions = config.suggestions;

  /// Inert: no answers, no suggestions. For stock search.
  factory ServerUiSearchAnswers.off() => ServerUiSearchAnswers();

  final ServerUiSearchConfig config;
  final ServerUiSearchFetch? _fetch;
  final ServerUiSearchFetch? _fetchSuggestions;
  final ServerUiSearchCache _cache;
  final DateTime Function() _now;

  /// Keeps one user's or one endpoint's answers apart from another's.
  final String cacheScope;

  String _query = '';
  ServerUiSearchResult? _result;
  bool _pending = false;
  Timer? _timer;
  ServerUiSearchCancel? _inFlight;
  String? _inFlightQuery;
  List<ServerUiSearchChip> _suggestions;
  bool _disposed = false;

  bool get enabled => config.answersEnabled && _fetch != null;

  /// The query the screen last gave, trimmed.
  String get query => _query;

  /// The answer to [query], or null while there is none (yet).
  ServerUiSearchResult? get result => _result;

  /// Waiting on the debounce or the endpoint for [query].
  bool get pending => _pending;

  bool get hasContent => !(_result?.answer.isEmpty ?? true);

  /// Chips for the empty screen: the endpoint's once they arrive, else the
  /// manifest's.
  List<ServerUiSearchChip> get suggestions => _suggestions;

  /// Cards the answer draws, for the All tab's count.
  int get cardCount {
    final result = _result;
    if (result == null) return 0;
    var n = 0;
    for (final s in result.answer.sections) {
      if (s is ServerUiSearchRow) n += result.itemsOf(s).length + s.tmdb.length;
    }
    return n;
  }

  String _key(String q) => '$cacheScope|${q.toLowerCase()}';

  /// Every keystroke. Debounced; a cached answer shows at once.
  void setQuery(String raw) {
    final q = raw.trim();
    if (q == _query) return;
    _query = q;
    _start(q, debounced: true);
  }

  /// Search pressed (or a chip): skips the debounce. A request already out
  /// for the same query is kept.
  void submit(String raw) {
    final q = raw.trim();
    final same = q == _query;
    _query = q;
    if (same && _inFlightQuery == q) {
      _timer?.cancel();
      return;
    }
    if (same && _result != null) return;
    _start(q, debounced: false);
  }

  void _start(String q, {required bool debounced}) {
    _cancel();
    if (!enabled || q.length < config.minChars) {
      _set(null, pending: false);
      return;
    }
    final hit = _cache.get(_key(q), config.cacheTtl, _now());
    if (hit != null) {
      _set(hit, pending: false);
      return;
    }
    // The last answer was to another question, so it goes.
    _set(null, pending: true);
    if (debounced && config.debounce > Duration.zero) {
      _timer = Timer(config.debounce, () => _run(q));
    } else {
      _run(q);
    }
  }

  Future<void> _run(String q) async {
    _timer = null;
    final cancel = ServerUiSearchCancel();
    _inFlight = cancel;
    _inFlightQuery = q;
    ServerUiSearchResult? result;
    try {
      result = await _fetch!(q, cancel).timeout(config.timeout);
    } catch (e) {
      if (!cancel.isCancelled) debugPrint('[ServerUi] search answer: $e');
    }
    if (cancel.isCancelled || _disposed || q != _query) return;
    _inFlight = null;
    _inFlightQuery = null;
    if (result != null) _cache.put(_key(q), result, _now());
    _set(result, pending: false);
  }

  /// Asks `suggestionsUrl` once; its chips replace the manifest's.
  Future<void> loadSuggestions() async {
    final fetch = _fetchSuggestions;
    if (fetch == null) return;
    const key = '\u0000suggestions';
    var result = _cache.get(_key(key), config.cacheTtl, _now());
    if (result == null) {
      try {
        result = await fetch(
          '',
          ServerUiSearchCancel(),
        ).timeout(config.timeout);
      } catch (e) {
        debugPrint('[ServerUi] search suggestions: $e');
      }
      if (result != null) _cache.put(_key(key), result, _now());
    }
    final chips = result?.answer.chips.toList() ?? const [];
    if (_disposed || chips.isEmpty) return;
    _suggestions = chips;
    notifyListeners();
  }

  void _cancel() {
    _timer?.cancel();
    _timer = null;
    _inFlight?.cancel();
    _inFlight = null;
    _inFlightQuery = null;
  }

  void _set(ServerUiSearchResult? result, {required bool pending}) {
    if (identical(result, _result) && pending == _pending) return;
    _result = result;
    _pending = pending;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _cancel();
    super.dispose();
  }
}

// server-ui: the on-device copy of the last good manifest, per server and
// user, so the app paints the server's layout on the very first frame and
// keeps it offline. Backed by the app's synchronous PreferenceStore
// (SharedPreferences), which is already loaded before runApp, so a read
// costs no async gap and no flicker.

import 'server_ui_manifest.dart';

/// The few store calls the cache needs, so tests can pass a map.
abstract interface class ServerUiKeyValueStore {
  String? getString(String key);
  Future<bool> setString(String key, String value);
  Future<bool> remove(String key);
}

/// A cached manifest and the validators needed to revalidate it.
class ServerUiCacheEntry {
  const ServerUiCacheEntry({
    required this.manifest,
    required this.url,
    required this.fetchedAt,
    this.etag,
  });

  final ServerUiManifest manifest;

  /// The resolved URL it came from. A different URL never reuses the ETag.
  final String url;
  final String? etag;
  final DateTime fetchedAt;

  /// Whether the copy is still inside the server's `ttlSeconds`. Without a
  /// TTL it is always revalidated on the triggers (launch, resume, events).
  bool isFresh(DateTime now) {
    final ttl = manifest.ttl;
    return ttl != null && now.difference(fetchedAt) < ttl;
  }
}

class ServerUiCache {
  ServerUiCache(this._store);

  final ServerUiKeyValueStore _store;

  static const _prefix = 'server_ui_manifest';

  static String _key(String scope, String field) => '${_prefix}_${field}_$scope';

  /// The stored entry for [scope] (`<serverId>_<userId>`), or null when there
  /// is none or it no longer parses (for example after a client downgrade).
  ServerUiCacheEntry? read(String scope) {
    final raw = _store.getString(_key(scope, 'json'));
    if (raw == null || raw.isEmpty) return null;
    final manifest = ServerUiManifest.tryParse(raw);
    if (manifest == null) return null;
    final fetched = int.tryParse(_store.getString(_key(scope, 'at')) ?? '');
    final etag = _store.getString(_key(scope, 'etag'));
    return ServerUiCacheEntry(
      manifest: manifest,
      url: _store.getString(_key(scope, 'url')) ?? '',
      etag: etag == null || etag.isEmpty ? null : etag,
      fetchedAt: DateTime.fromMillisecondsSinceEpoch(fetched ?? 0),
    );
  }

  Future<void> write(String scope, ServerUiCacheEntry entry) async {
    // The body goes last so a crash part way leaves the old validators with
    // the old body rather than new validators on an old body.
    await _store.setString(_key(scope, 'url'), entry.url);
    await _store.setString(_key(scope, 'etag'), entry.etag ?? '');
    await _store.setString(
      _key(scope, 'at'),
      entry.fetchedAt.millisecondsSinceEpoch.toString(),
    );
    await _store.setString(_key(scope, 'json'), entry.manifest.raw);
  }

  /// Records a 304: same body, new fetch time.
  Future<void> touch(String scope, DateTime at) => _store.setString(
    _key(scope, 'at'),
    at.millisecondsSinceEpoch.toString(),
  );

  Future<void> clear(String scope) async {
    for (final f in const ['json', 'url', 'etag', 'at']) {
      await _store.remove(_key(scope, f));
    }
  }
}

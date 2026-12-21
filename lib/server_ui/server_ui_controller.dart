// server-ui: owns the active manifest. Paints from the on-device cache first,
// then revalidates (ETag / If-None-Match) on launch, app resume, the
// manifest's ttlSeconds, and every Moonbase settings sync (the
// `settingsUpdated` event on its settings stream ends in a PluginSyncService
// notification, which is the early-invalidation channel).
//
// The manifest URL lives in the user's Jellyfin DisplayPreferences
// (`id=moonfin-ui`, `client=moonfin`, CustomPrefs.manifestUrl), because
// Moonbase drops settings keys it doesn't know. No URL means the feature is
// off and every hook falls through to stock behaviour.
//
// Everything screens read from here is derived (pure getters over the
// immutable manifest and the current route); the only mutable state is which
// manifest is active and for which account.

import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show setEquals, visibleForTesting;
import 'package:flutter/widgets.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:server_core/server_core.dart';

import '../auth/repositories/session_repository.dart';
import '../data/services/plugin_sync_service.dart';
import '../preference/home_section_config.dart';
import '../preference/user_preferences.dart';
import '../ui/navigation/app_router.dart';
import '../ui/navigation/destinations.dart';
import '../util/platform_detection.dart';
import 'actions/server_ui_apps.dart';
import 'actions/server_ui_detail.dart';
import 'motion/motion_tokens.dart';
import 'server_ui_cache.dart';
import 'server_ui_http.dart';
import 'signin/signin_look.dart';
import 'server_ui_manifest.dart';
import 'server_ui_sections.dart';
import 'theme/server_ui_theme.dart';

/// DisplayPreferences id and key holding the manifest URL.
const serverUiDisplayPreferencesId = 'moonfin-ui';
const serverUiManifestUrlKey = 'manifestUrl';

class _PreferenceStoreAdapter implements ServerUiKeyValueStore {
  _PreferenceStoreAdapter(this._store);
  final PreferenceStore _store;
  @override
  String? getString(String key) => _store.getString(key);
  @override
  Future<bool> setString(String key, String value) =>
      _store.setString(key, value);
  @override
  Future<bool> remove(String key) => _store.remove(key);
}

class ServerUiController extends ChangeNotifier with WidgetsBindingObserver {
  ServerUiController._();

  static ServerUiController? _instance;

  /// Created on first use, which is the first top bar or Home build, by when
  /// dependency injection is done.
  static ServerUiController get instance =>
      _instance ??= (ServerUiController._().._start());

  /// The controller if the shell has created it, for hooks in code that also
  /// runs in tests (home view model, media bar) and must stay inert there.
  static ServerUiController? get maybe => _instance;

  ServerUiCache? _cache;
  String? _scope;
  ServerUiCacheEntry? _entry;
  String? _pageId;
  Timer? _ttlTimer;
  Timer? _syncDebounce;
  bool _revalidating = false;
  StreamSubscription<Object?>? _sessionSub;

  ServerUiManifest? get manifest => _entry?.manifest;

  void _start() {
    final getIt = GetIt.instance;
    if (getIt.isRegistered<PreferenceStore>()) {
      _cache = ServerUiCache(_PreferenceStoreAdapter(getIt<PreferenceStore>()));
    }
    WidgetsBinding.instance.addObserver(this);
    appRouter.routerDelegate.addListener(_onRouteChanged);
    if (getIt.isRegistered<PluginSyncService>()) {
      getIt<PluginSyncService>().addListener(_onSettingsSynced);
    }
    if (getIt.isRegistered<SessionRepository>()) {
      _sessionSub = getIt<SessionRepository>().stateStream.listen(
        (_) => _onAccountMaybeChanged(),
      );
    }
    _onAccountMaybeChanged();
  }

  // ---- account scope and cache --------------------------------------------

  String? _currentScope() {
    if (!GetIt.instance.isRegistered<SessionRepository>()) return null;
    final session = GetIt.instance<SessionRepository>();
    final server = session.activeServerId;
    final user = session.activeUserId;
    if (server == null || user == null) return null;
    return '${server}_$user';
  }

  void _onAccountMaybeChanged() {
    if (_pinned) return;
    final scope = _currentScope();
    if (scope == _scope) return;
    _scope = scope;
    _refetchedForApps = false;
    // Synchronous: the cached layout is on screen before the first fetch.
    _setEntry(scope == null ? null : _cache?.read(scope), force: true);
    if (scope != null) unawaited(revalidate());
  }

  void _setEntry(ServerUiCacheEntry? entry, {bool force = false}) {
    final changed = force || entry?.manifest.raw != _entry?.manifest.raw;
    _entry = entry;
    // The manifest's motion tokens, or the calm defaults without one.
    if (changed) {
      MotionTokens.active.value = entry == null
          ? MotionTokens.defaults
          : MotionTokens.fromTheme(entry.manifest.theme);
      // Tokens and component styles over the user's theme, or none.
      // server-ui: signed out, the screens before Home wear the last
      // server's theme (or the app's bundled one).
      serverUiApplyTheme(
        entry?.manifest.theme ?? (_scope == null ? serverUiSignInTheme() : null),
      );
      if (entry != null && _scope != null) {
        final server = GetIt.instance<SessionRepository>().activeServerId;
        if (server != null) {
          serverUiRememberSignInTheme(server, entry.manifest.theme);
        }
      }
    }
    _scheduleTtl();
    if (changed) {
      _pageId = _routePageId();
      notifyListeners();
    }
  }

  void _scheduleTtl() {
    _ttlTimer?.cancel();
    if (_pinned) return;
    final entry = _entry;
    final ttl = entry?.manifest.ttl;
    if (entry == null || ttl == null) return;
    final due = entry.fetchedAt.add(ttl).difference(DateTime.now());
    _ttlTimer = Timer(
      due.isNegative ? Duration.zero : due,
      () => unawaited(revalidate()),
    );
  }

  // ---- triggers -------------------------------------------------------------

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(revalidate());
  }

  /// PluginSyncService notifies after every settings pull, including the
  /// one Moonbase's `settingsUpdated` event triggers. Debounced, since a
  /// sign-in notifies several times in a row. A 304 makes this cheap.
  void _onSettingsSynced() {
    _onAccountMaybeChanged();
    _syncDebounce?.cancel();
    _syncDebounce = Timer(
      const Duration(seconds: 2),
      () => unawaited(revalidate()),
    );
  }

  void _onRouteChanged() {
    // Offline no settings sync runs, and the session can settle its account
    // after its last state event: the first route after sign-in picks the
    // cached manifest up, so its top bar shows instead of the stock tabs.
    if (_scope == null) _onAccountMaybeChanged();
    final id = _routePageId();
    if (id == _pageId) return;
    _pageId = id;
    _pageSwitched = true;
    notifyListeners();
  }

  bool _pageSwitched = false;

  /// Whether Home switched page since the last call.
  bool takePageSwitch() {
    final switched = _pageSwitched;
    _pageSwitched = false;
    return switched;
  }

  // ---- fetching -------------------------------------------------------------

  /// Re-reads the manifest URL and revalidates the manifest. Safe to call
  /// any time: failures keep the cached copy, so offline is never blank.
  Future<void> revalidate() async {
    final scope = _scope;
    final getIt = GetIt.instance;
    if (_pinned ||
        scope == null ||
        _revalidating ||
        !getIt.isRegistered<MediaServerClient>()) {
      return;
    }
    _revalidating = true;
    try {
      final client = getIt<MediaServerClient>();
      final String? configured;
      try {
        final dp = await client.displayPreferencesApi.getDisplayPreferences(
          serverUiDisplayPreferencesId,
          client: 'moonfin',
        );
        configured = dp.customPrefs[serverUiManifestUrlKey]?.trim();
      } catch (_) {
        return; // Offline or unsupported: keep whatever is cached.
      }
      if (scope != _scope) return;
      if (configured == null || configured.isEmpty) {
        // Switched off on the server: back to stock.
        if (_entry != null) {
          await _cache?.clear(scope);
          _setEntry(null);
        }
        return;
      }
      await _fetch(client, scope, configured);
    } finally {
      _revalidating = false;
    }
  }

  Future<void> _fetch(
    MediaServerClient client,
    String scope,
    String configured,
  ) async {
    final resolved = serverUiResolve(client, configured, {
      'userId': client.userId ?? '',
      'device': PlatformDetection.formFactor,
      if (GetIt.instance.isRegistered<PluginSyncService>())
        'profile': GetIt.instance<PluginSyncService>().syncProfile,
      'schemaVersion': '$serverUiSchemaVersion',
    });
    final url = resolved.toString();
    // Which of the (cached) manifest's provider apps are on the device, so
    // the server can tailor detail actions. Rechecked every fetch, since
    // apps come and go; a new manifest naming other apps refetches once.
    final candidates = _entry?.manifest.detailConfig.candidatePackages ?? {};
    await ServerUiInstalledApps.instance.check(candidates, force: true);
    if (scope != _scope) return;
    final headers = <String, String>{
      'Accept': 'application/json',
      'X-Moonfin-UI-Capabilities': jsonEncode(
        serverUiCapabilities(
          _entry?.manifest,
          builtinRowVariants: builtinRowVariants(),
        ),
      ),
      ...await serverUiAuthHeaders(client, resolved),
    };
    final cached = _entry;
    final etag = cached?.etag;
    if (cached != null && cached.url == url && etag != null) {
      headers['If-None-Match'] = etag;
    }

    final Response<String> response;
    try {
      response = await serverUiDio().get<String>(
        url,
        options: Options(
          headers: headers,
          responseType: ResponseType.plain,
          validateStatus: (s) =>
              s != null && (s == 304 || (s >= 200 && s < 300)),
        ),
      );
    } catch (e) {
      debugPrint('[ServerUi] manifest fetch failed: $e');
      return;
    }
    if (scope != _scope) return;
    final now = DateTime.now();
    if (response.statusCode == 304 && cached != null) {
      await _cache?.touch(scope, now);
      _entry = ServerUiCacheEntry(
        manifest: cached.manifest,
        url: cached.url,
        etag: cached.etag,
        fetchedAt: now,
      );
      _scheduleTtl();
      return;
    }
    final manifest = ServerUiManifest.tryParse(response.data ?? '');
    if (manifest == null) {
      debugPrint('[ServerUi] manifest rejected (invalid or newer schema)');
      return;
    }
    final entry = ServerUiCacheEntry(
      manifest: manifest,
      url: url,
      etag: response.headers.value('etag'),
      fetchedAt: now,
    );
    await _cache?.write(scope, entry);
    _setEntry(entry);
    final asked = manifest.detailConfig.candidatePackages;
    if (!_refetchedForApps && !setEquals(asked, candidates)) {
      // Report the new manifest's apps too. Once, so a server that varies
      // its provider list by what's installed can't loop.
      _refetchedForApps = true;
      Timer.run(() => unawaited(revalidate()));
    }
  }

  bool _refetchedForApps = false;

  bool _pinned = false;

  /// Tests: shows [manifest] as though it had just been fetched, and stops
  /// every revalidation, so a screen renders against a fixed manifest. Null
  /// goes back to stock and lets the controller fetch again.
  @visibleForTesting
  void debugUseManifest(ServerUiManifest? manifest) {
    _pinned = manifest != null;
    _setEntry(
      manifest == null
          ? null
          : ServerUiCacheEntry(
              manifest: manifest,
              url: 'test:',
              fetchedAt: DateTime.now(),
            ),
      force: true,
    );
  }

  // ---- derived state read by the hooks -------------------------------------

  String? _routePageId() {
    final manifest = this.manifest;
    if (manifest == null) return null;
    final uri = appRouter.routerDelegate.currentConfiguration.uri;
    // Off Home the last page stays selected, so going back restores it.
    if (uri.path != Destinations.home) return _pageId;
    return manifest.page(uri.queryParameters['page'])?.id ??
        manifest.startPage?.id;
  }

  /// The page `/home` is showing, or null for the user's own Home.
  ServerUiPage? get activePage => manifest?.page(_pageId);

  /// The route that shows [pageId].
  String pageRoute(String pageId) => pageId == manifest?.startPage?.id
      ? Destinations.home
      : '${Destinations.home}?page=${Uri.encodeQueryComponent(pageId)}';

  /// Changes whenever Home has to reload its rows.
  String get homeSignature =>
      '${manifest?.raw.hashCode ?? 0}:${activePage?.id ?? ''}';

  /// Changes whenever the banner has to load different titles.
  String get mediaBarSignature {
    final bar = activePage?.mediaBar;
    return bar != null && bar.hasContent ? bar.contentKey : '';
  }

  /// Rows for Home, or null to use the user's own. Kids Mode keeps its own
  /// allow-listed rows.
  List<HomeSectionConfig>? homeSections(String serverId) {
    final page = activePage;
    if (page == null) return null;
    if (GetIt.instance.isRegistered<UserPreferences>() &&
        GetIt.instance<UserPreferences>().get(
          UserPreferences.kidsModeEnabled,
        )) {
      return null;
    }
    return homeSectionsForPage(page, serverId: serverId);
  }

  /// false hides the media bar on the active page; null follows the user.
  bool? get heroEnabled => activePage?.heroEnabled;

  /// The media bar's share of the screen while a page is active.
  double? get heroHeightFraction => activePage?.mediaBar.heightFraction;

  /// Whether the first row peeks over the media bar while a page is active.
  bool? get heroPeek => activePage?.mediaBar.peek;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    appRouter.routerDelegate.removeListener(_onRouteChanged);
    if (GetIt.instance.isRegistered<PluginSyncService>()) {
      GetIt.instance<PluginSyncService>().removeListener(_onSettingsSynced);
    }
    _sessionSub?.cancel();
    _ttlTimer?.cancel();
    _syncDebounce?.cancel();
    super.dispose();
  }
}

/// Calls [onChanged] when the manifest or the active page changes, so
/// `_HomeShell` reloads its rows like it does for its other refresh triggers.
/// `mediaBar` is true when the banner's titles change too.
class ServerUiHomeWatcher {
  ServerUiHomeWatcher(this.onChanged) {
    _last = _controller.homeSignature;
    _lastBar = _controller.mediaBarSignature;
    _controller.addListener(_check);
  }

  final void Function({required bool mediaBar}) onChanged;
  final _controller = ServerUiController.instance;
  late String _last;
  late String _lastBar;

  void _check() {
    final next = _controller.homeSignature;
    if (next == _last) return;
    final bar = _controller.mediaBarSignature;
    final barChanged = bar != _lastBar;
    _last = next;
    _lastBar = bar;
    onChanged(mediaBar: barChanged);
  }

  void dispose() => _controller.removeListener(_check);
}

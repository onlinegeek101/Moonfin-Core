// server-ui: what the detail page reads. Evaluates the manifest's detail
// rules for the open item (detail_rules.dart), keeps the facts that arrive
// late (installed apps, the item's libraries, server-supplied provider
// links), and runs the actions that don't need the detail screen itself.
// Every entry point returns the empty plan without a manifest, so the stock
// detail page is untouched.

import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:server_core/server_core.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/models/aggregated_item.dart';
import '../../preference/user_preferences.dart';
import '../../util/platform_detection.dart';
import '../server_ui_controller.dart';
import '../server_ui_http.dart';
import '../server_ui_manifest.dart';
import '../server_ui_sections.dart';
import '../server_ui_top_bar.dart';
import '../theme/server_ui_style.dart';
import 'detail_rules.dart';
import 'server_ui_apps.dart';

export 'detail_rules.dart' show ServerUiDetailPlan, ServerUiResolvedAction;

/// Holds the per-item facts that load after the page opens and notifies
/// when one lands, so the action row rebuilds.
class ServerUiDetail extends ChangeNotifier {
  ServerUiDetail._() {
    ServerUiInstalledApps.instance.addListener(notifyListeners);
  }

  static final instance = ServerUiDetail._();

  static const _maxCached = 64;
  final _libraries = <String, List<String>>{};
  final _links = <String, List<ServerUiProviderLink>>{};
  final _loading = <String>{};
  ServerUiDetailConfig? _config;

  /// The plan for [item], or the empty plan. Starts whatever lookups the
  /// rules need; the row rebuilds when they land.
  ServerUiDetailPlan plan(AggregatedItem? item) {
    final manifest = ServerUiController.maybe?.manifest;
    if (item == null || manifest == null) return ServerUiDetailPlan.empty;
    // Kids Mode keeps its own allow-listed row, as it keeps its own Home.
    if (GetIt.instance.isRegistered<UserPreferences>() &&
        GetIt.instance<UserPreferences>().get(
          UserPreferences.kidsModeEnabled,
        )) {
      return ServerUiDetailPlan.empty;
    }
    final config = manifest.detailConfig;
    if (config.isEmpty) return ServerUiDetailPlan.empty;
    if (!identical(config, _config)) {
      // A new manifest may answer differently.
      _config = config;
      _libraries.clear();
      _links.clear();
    }

    final apps = ServerUiInstalledApps.instance;
    final candidates = config.candidatePackages;
    if (!apps.knows(candidates)) unawaited(apps.check(candidates));
    if (config.needsLibrary) _loadLibraries(item);
    if (config.providerLinksUrl != null) _loadLinks(item, config);

    final facts = ServerUiItemFacts(
      item.rawData,
      libraryIds: _libraries[item.id],
      extra: _extraFacts(item),
    );
    return resolveDetailPlan(
      config,
      facts,
      isInstalled: apps.isInstalled,
      links: _links[item.id] ?? const [],
    );
  }

  Map<String, Object?> _extraFacts(AggregatedItem item) => {
    'serverId': item.serverId,
    'device': PlatformDetection.formFactor,
    'userId': ?_client?.userId,
  };

  MediaServerClient? get _client =>
      GetIt.instance.isRegistered<MediaServerClient>()
      ? GetIt.instance<MediaServerClient>()
      : null;

  void _remember<T>(Map<String, T> cache, String key, T value) {
    if (cache.length >= _maxCached) cache.remove(cache.keys.first);
    cache[key] = value;
    notifyListeners();
  }

  void _loadLibraries(AggregatedItem item) {
    final key = 'lib:${item.id}';
    final client = _client;
    if (_libraries.containsKey(item.id) || client == null) return;
    if (!_loading.add(key)) return;
    unawaited(() async {
      var ids = <String>[?item.parentId];
      try {
        final ancestors = await client.itemsApi.getAncestors(item.id);
        ids = [
          for (final a in ancestors)
            if (a['Type'] == 'CollectionFolder') ?a['Id']?.toString(),
          ...ids,
        ];
      } catch (_) {}
      _loading.remove(key);
      _remember(_libraries, item.id, ids);
    }());
  }

  void _loadLinks(AggregatedItem item, ServerUiDetailConfig config) {
    final key = 'links:${item.id}';
    final client = _client;
    final url = config.providerLinksUrl;
    if (_links.containsKey(item.id) || client == null || url == null) return;
    if (!_loading.add(key)) return;
    unawaited(() async {
      var links = const <ServerUiProviderLink>[];
      try {
        final uri = serverUiResolve(client, url, {
          'itemId': item.id,
          'userId': client.userId ?? '',
          'device': PlatformDetection.formFactor,
        });
        final response = await serverUiDio().getUri<Object?>(
          uri,
          options: Options(
            headers: {
              'Accept': 'application/json',
              ...serverUiCapabilityHeaders(),
              ...await serverUiAuthHeaders(client, uri),
            },
          ),
        );
        var data = response.data;
        if (data is String) data = jsonDecode(data);
        links = ServerUiProviderLink.parseAnswer(data);
      } catch (e) {
        debugPrint('[ServerUi] provider links failed: $e');
      }
      _loading.remove(key);
      _remember(_links, item.id, links);
    }());
  }
}

// ---- hooks the detail screen calls ------------------------------------------

/// Rebuilds the action row when the manifest or a late fact changes.
Listenable get serverUiDetailListenable {
  final controller = ServerUiController.maybe;
  if (controller == null) return ServerUiDetail.instance;
  return _merged ??= Listenable.merge([ServerUiDetail.instance, controller]);
}

Listenable? _merged;

ServerUiDetailPlan serverUiDetailPlan(AggregatedItem? item) =>
    ServerUiDetail.instance.plan(item);

/// Stock DetailButton ids the manifest hides for [item].
Set<String> serverUiDetailHidden(AggregatedItem? item) =>
    serverUiDetailPlan(item).hidden;

/// [action]'s look as a style ref for the theme resolver: its variant
/// (`button.<variant>`, e.g. `button.provider`) and its inline overrides.
/// The detail button faces draw it like any other `button` style. Null when
/// the action names no style.
ServerUiStyleRef? serverUiActionStyleRef(ServerUiResolvedAction action) {
  final overrides = <String, Object?>{
    for (final e in action.style.entries)
      if (e.key != 'variant') e.key: e.value,
  };
  // Slice 2 spelled the tint `color` / `accent`; the resolver's is
  // `foreground`.
  final tint = overrides.remove('color') ?? overrides.remove('accent');
  if (tint != null) overrides.putIfAbsent('foreground', () => tint);
  final ref = ServerUiStyleRef(
    variant: action.styleVariant,
    overrides: overrides,
  );
  return ref.isEmpty ? null : ref;
}

/// Whether [action] draws as the stock primary button: the variant
/// `primary`, or `primary: true` / `emphasis: "primary"` on the variant
/// (`theme.components["button.<variant>"]`) or the action's own style.
bool serverUiActionIsPrimary(
  ServerUiResolvedAction action, [
  ServerUiStyleResolver? resolver,
]) {
  final variant = action.styleVariant;
  if (variant == 'primary' || variant == 'button.primary') return true;
  bool says(Map<String, Object?>? m) =>
      m != null && (m['primary'] == true || m['emphasis'] == 'primary');
  if (says(action.style)) return true;
  if (variant == null) return false;
  final components = (resolver ?? ServerUiStyle.current.resolver).components;
  return says(
    components['button.$variant'] ??
        (variant.startsWith('button.') ? components[variant] : null),
  );
}

IconData serverUiActionIcon(ServerUiResolvedAction action) {
  final name = action.icon;
  if (name != null && serverUiIcons.containsKey(name)) {
    return serverUiIcons[name]!;
  }
  return switch (action.type) {
    'play' || 'playVersion' => Icons.play_arrow_rounded,
    'launch' || 'openUrl' => Icons.open_in_new_rounded,
    'openPage' => Icons.arrow_forward_rounded,
    _ => Icons.circle_outlined,
  };
}

/// The capability header for calls that let the server tailor actions.
Map<String, String> serverUiCapabilityHeaders() {
  final manifest = ServerUiController.maybe?.manifest;
  return {
    'X-Moonfin-UI-Capabilities': jsonEncode(
      serverUiCapabilities(manifest, builtinRowVariants: builtinRowVariants()),
    ),
  };
}

/// [ServerUiCapabilities.describe] with what's installed among [manifest]'s
/// providers.
Map<String, Object> serverUiCapabilities(
  ServerUiManifest? manifest, {
  required Iterable<String> builtinRowVariants,
}) {
  final apps = ServerUiInstalledApps.instance;
  final config = manifest?.detailConfig ?? ServerUiDetailConfig.empty;
  final installed = apps.packages.where(config.candidatePackages.contains);
  return ServerUiCapabilities.describe(
    builtinRowVariants,
    installedPackages: installed,
    installedProviders: [
      for (final p in config.providers)
        if (p.packages.any(apps.isInstalled)) p.id,
    ],
  );
}

/// Runs the actions that need nothing from the detail screen: launch,
/// openUrl, openPage, endpoint. Play and playVersion stay with the screen.
Future<void> runServerUiDetailAction(
  BuildContext context,
  ServerUiResolvedAction action,
  AggregatedItem item,
) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  void toast(String? text) {
    if (text != null && text.isNotEmpty) {
      messenger?.showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<bool> openUrl(String? url) async {
    final uri = url == null ? null : Uri.tryParse(url);
    if (uri == null) return false;
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }

  switch (action.type) {
    case 'launch':
      final launch = action.launch!;
      if (await serverUiLaunchIntent(launch)) return;
      // No channel (not Android) or nothing handles the intent.
      if (await openUrl(launch.fallbackUri ?? launch.data)) return;
      toast(
        action.errorMessage ?? "Couldn't open ${action.label ?? 'the app'}",
      );
    case 'openUrl':
      if (!await openUrl(action.url)) {
        toast(action.errorMessage ?? "Couldn't open ${action.label ?? 'link'}");
      }
    case 'openPage':
      final controller = ServerUiController.maybe;
      final page = action.page;
      if (controller == null || page == null) return;
      if (controller.manifest?.page(page) == null) return;
      context.go(controller.pageRoute(page));
    case 'endpoint':
      toast(await _callEndpoint(action, item));
  }
}

/// Calls an endpoint action and returns the message to show: the answer's
/// `message`, else the action's success or error text.
Future<String?> _callEndpoint(
  ServerUiResolvedAction action,
  AggregatedItem item,
) async {
  final client = GetIt.instance.isRegistered<MediaServerClient>()
      ? GetIt.instance<MediaServerClient>()
      : null;
  final url = action.url;
  if (client == null || url == null) return action.errorMessage;
  try {
    final uri = serverUiResolve(client, url);
    final response = await serverUiDio().requestUri<Object?>(
      uri,
      data: action.method == 'GET'
          ? null
          : {
              'actionId': action.id,
              'itemId': item.id,
              'userId': client.userId,
              ...?action.body,
            },
      options: Options(
        method: action.method,
        headers: {
          'Accept': 'application/json',
          ...serverUiCapabilityHeaders(),
          ...await serverUiAuthHeaders(client, uri),
        },
      ),
    );
    var data = response.data;
    if (data is String && data.trim().startsWith('{')) data = jsonDecode(data);
    final message = data is Map ? data['message'] : null;
    return message is String && message.isNotEmpty
        ? message
        : action.successMessage ?? 'Done';
  } catch (e) {
    debugPrint('[ServerUi] endpoint action failed: $e');
    if (e is DioException) {
      final data = e.response?.data;
      final message = data is Map ? data['message'] : null;
      if (message is String && message.isNotEmpty) return message;
    }
    return action.errorMessage ?? "Couldn't reach the server";
  }
}

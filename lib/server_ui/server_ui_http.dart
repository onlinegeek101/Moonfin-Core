// server-ui: one way to call a manifest-configured URL. Relative URLs resolve
// against the media server; the account's token is only attached when the
// URL is on the media server's own origin, so a third-party manifest or row
// endpoint never sees it.

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:server_core/server_core.dart';

import '../data/services/moonbase_endpoint.dart';
import '../data/services/plugin_sync_service.dart';
import 'web/roxy_web.dart' show roxyWebUiUri;

Dio? _dio;

/// The shared client for manifest and endpoint calls, set up like the
/// plugin's (certificates, user agent, self-signed rules).
Dio serverUiDio() {
  final existing = _dio;
  if (existing != null) return existing;
  final dio = Dio(pluginRequestOptions());
  configureServerDio(dio);
  return _dio = dio;
}

/// Tests: the client [serverUiDio] hands out, e.g. one with a fake adapter.
/// Null builds the real one again.
@visibleForTesting
set debugServerUiDio(Dio? dio) => _dio = dio;

/// [configured] resolved against [client]'s server, with [query] added.
Uri serverUiResolve(
  MediaServerClient client,
  String configured, [
  Map<String, String> query = const {},
]) {
  final base = Uri.parse(
    client.baseUrl.endsWith('/') ? client.baseUrl : '${client.baseUrl}/',
  );
  final resolved = base.resolve(
    configured.startsWith('/') ? configured.substring(1) : configured,
  );
  final withQuery = query.isEmpty
      ? resolved
      : resolved.replace(
          queryParameters: {...resolved.queryParameters, ...query},
        );
  // In a browser, the UI server is reached through the page's own origin.
  return roxyWebUiUri(withQuery, base);
}

/// The media server's auth headers when [url] is on its origin, else none.
Future<Map<String, String>> serverUiAuthHeaders(
  MediaServerClient client,
  Uri url,
) async {
  final base = Uri.parse(client.baseUrl);
  if (url.origin != base.origin) return const {};
  // Same origin isn't enough when the media server sits under a path beside
  // other services (the PWA's /jf next to /ui): only its own path gets them.
  final root = base.path.endsWith('/')
      ? base.path.substring(0, base.path.length - 1)
      : base.path;
  if (root.isNotEmpty && url.path != root && !url.path.startsWith('$root/')) {
    return const {};
  }
  final ep = await moonbaseEndpoint(client, serverUiDio());
  return ep?.headers ?? const {};
}

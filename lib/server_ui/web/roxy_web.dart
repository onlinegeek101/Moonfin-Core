// server-ui: Roxy in a browser (the PWA). Two build-time settings, both
// optional, and both may be paths relative to the page's own origin, so one
// build serves any host that proxies the media server and the UI server
// under it:
//
//   --dart-define=ROXY_DEFAULT_SERVER=/jf
//       The media server a fresh browser connects to on its own, skipping
//       Add Server and landing on Sign In. A `?server=` query parameter on
//       the page overrides it. Absolute URLs work too.
//
//   --dart-define=ROXY_UI_PROXY=/ui
//       Where the page's origin proxies the UI (manifest) server. A manifest
//       URL, or an endpoint it names, on any origin other than the page's or
//       the media server's is fetched through it instead, path and query
//       kept: http://ui-host:8097/layout.json becomes <page>/ui/layout.json.
//       A browser can't reach the UI server directly from an https page
//       (mixed content, CORS).
//
// Off the web both are ignored.

import 'package:flutter/foundation.dart';

const _defaultServer = String.fromEnvironment('ROXY_DEFAULT_SERVER');
const _uiProxy = String.fromEnvironment('ROXY_UI_PROXY');

final _scheme = RegExp(r'^[a-z][a-z0-9+.-]*://', caseSensitive: false);

/// [raw] as an address: a path ("/jf", "./jf") resolves against [page]
/// (default the app's own URL), without its query; anything else is returned
/// as written. Null when empty.
String? roxyWebResolveAddress(String? raw, {Uri? page}) {
  final value = raw?.trim();
  if (value == null || value.isEmpty) return null;
  if (_scheme.hasMatch(value)) return value;
  if (!value.startsWith('/') && !value.startsWith('.')) return value;
  final u = (page ?? Uri.base).resolve(value);
  final address = Uri(
    scheme: u.scheme,
    host: u.host,
    port: u.hasPort ? u.port : null,
    path: u.path,
  ).toString();
  return address.endsWith('/')
      ? address.substring(0, address.length - 1)
      : address;
}

/// The media server a fresh browser connects to, or null.
String? roxyWebDefaultServer({Uri? page, String define = _defaultServer}) {
  if (!kIsWeb && page == null) return null;
  final base = page ?? Uri.base;
  return roxyWebResolveAddress(
    base.queryParameters['server'] ?? define,
    page: base,
  );
}

bool _autoConnected = false;

/// True once per page load: the default server is connected to on its own
/// only the first time the server list shows, so Back to the list stays
/// there.
bool roxyWebTakeAutoConnect() {
  if (_autoConnected) return false;
  _autoConnected = true;
  return true;
}

@visibleForTesting
void debugResetRoxyWebAutoConnect() => _autoConnected = false;

String? _origin(Uri u) =>
    (u.scheme == 'http' || u.scheme == 'https') && u.host.isNotEmpty
    ? u.origin
    : null;

/// [url] through the page's UI proxy when it lives on neither the page's nor
/// [server]'s origin; otherwise [url].
Uri roxyWebUiUri(Uri url, Uri server, {Uri? page, String proxy = _uiProxy}) {
  if ((!kIsWeb && page == null) || proxy.isEmpty) return url;
  final base = page ?? Uri.base;
  final origin = _origin(url);
  if (origin == null || origin == _origin(base) || origin == _origin(server)) {
    return url;
  }
  final prefix = proxy.endsWith('/') ? proxy : '$proxy/';
  final path = url.path.startsWith('/') ? url.path.substring(1) : url.path;
  final proxied = base.resolve('$prefix$path');
  return proxied.replace(query: url.hasQuery ? url.query : null);
}

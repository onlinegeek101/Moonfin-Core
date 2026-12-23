/// The second of the two links that set Roxy up away from home: it carries a
/// one-time Tailscale key and a one-time sign-in token, and the app turns them
/// into a lasting tailnet node and a signed-in profile.
///
/// Forms (all values live in the fragment, which browsers never send to a
/// server, so the key never lands in a web log):
///
///   https://<join host>/join#v=1&k=<authkey>&u=<server url>&m=<token>&n=<name>
///   roxy://join#v=1&k=...           (same, for testing with adb)
///
/// Fields:
///   k   Tailscale auth key (single use, short-lived, tag:roxy). Required.
///   u   The server URL as seen on the tailnet, e.g. http://100.90.31.76:8462.
///       Required; its host:port is what the tunnel forwards to.
///   m   One-time sign-in token, exchanged at [magicPath]. Optional: without
///       it the app opens the normal sign-in screen for the server.
///   mp  Path template for the exchange, default /m/{token}.
///   n   Who the link is for, shown on the confirm screen ("Pop").
///   c   Custom control server (Headscale). Optional.
///   ar  1 to accept subnet routes. Optional.
library;

/// Hosts whose https links are setup links. Set at build time with
/// --dart-define=ROXY_JOIN_HOSTS=host1,host2 (the Android manifest's App Link
/// host comes from the Gradle property roxyJoinHost; keep them in step).
const _joinHostsDefine = String.fromEnvironment(
  'ROXY_JOIN_HOSTS',
  defaultValue: 'roxy-holonet.pages.dev',
);

/// The path setup links live under on those hosts.
const joinPath = String.fromEnvironment(
  'ROXY_JOIN_PATH',
  defaultValue: '/join',
);

Set<String> get joinHosts => _joinHostsDefine
    .split(',')
    .map((h) => h.trim().toLowerCase())
    .where((h) => h.isNotEmpty)
    .toSet();

class RoxySetupLink {
  const RoxySetupLink({
    required this.authKey,
    required this.serverUrl,
    this.magicToken,
    this.magicPath = '/m/{token}',
    this.name,
    this.controlUrl = '',
    this.acceptRoutes = false,
  });

  final String authKey;
  final Uri serverUrl;
  final String? magicToken;
  final String magicPath;
  final String? name;
  final String controlUrl;
  final bool acceptRoutes;

  /// host:port the tunnel forwards to.
  String get target {
    final port = serverUrl.hasPort
        ? serverUrl.port
        : (serverUrl.scheme == 'https' ? 443 : 80);
    return '${serverUrl.host}:$port';
  }

  /// The server's base URL without a trailing slash.
  String get serverBase {
    final s = serverUrl.toString();
    return s.endsWith('/') ? s.substring(0, s.length - 1) : s;
  }

  /// Whether [uri] looks like a setup link at all (so callers can route it
  /// here even when it turns out malformed).
  static bool isSetupLink(Uri uri, {Set<String>? hosts}) {
    if (uri.scheme == 'roxy' && uri.host == 'join') return true;
    final h = hosts ?? joinHosts;
    return uri.scheme == 'https' &&
        h.contains(uri.host.toLowerCase()) &&
        (uri.path == joinPath || uri.path.startsWith('$joinPath/'));
  }

  /// The link's contents, or null when it isn't a usable setup link.
  static RoxySetupLink? parse(Uri uri, {Set<String>? hosts}) {
    if (!isSetupLink(uri, hosts: hosts)) return null;
    // The fragment is the real carrier; a query works too, for adb testing.
    final raw = uri.fragment.isNotEmpty ? uri.fragment : uri.query;
    if (raw.isEmpty) return null;
    final Map<String, String> p;
    try {
      p = Uri.splitQueryString(raw);
    } catch (_) {
      return null;
    }
    final version = p['v'] ?? '1';
    if (version != '1') return null;
    final key = p['k']?.trim() ?? '';
    final server = Uri.tryParse(p['u']?.trim() ?? '');
    if (key.isEmpty ||
        server == null ||
        server.host.isEmpty ||
        (server.scheme != 'http' && server.scheme != 'https')) {
      return null;
    }
    final token = p['m']?.trim();
    final mp = p['mp']?.trim();
    return RoxySetupLink(
      authKey: key,
      serverUrl: server,
      magicToken: token == null || token.isEmpty ? null : token,
      magicPath: mp == null || mp.isEmpty || !mp.contains('{token}')
          ? '/m/{token}'
          : mp,
      name: p['n']?.trim().isEmpty ?? true ? null : p['n']!.trim(),
      controlUrl: p['c']?.trim() ?? '',
      acceptRoutes: p['ar'] == '1',
    );
  }
}

/// A setup link that arrived before the app could show it. The setup screen
/// takes it (once) when it opens.
class PendingSetupLink {
  PendingSetupLink._();
  static RoxySetupLink? _link;
  static bool _malformed = false;

  static void put(RoxySetupLink? link) {
    _link = link;
    _malformed = link == null;
  }

  static ({RoxySetupLink? link, bool malformed}) take() {
    final out = (link: _link, malformed: _malformed);
    _link = null;
    _malformed = false;
    return out;
  }

  static bool get waiting => _link != null || _malformed;
}

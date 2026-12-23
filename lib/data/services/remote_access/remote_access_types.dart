/// What the server's Tailscale Access plugin reports.
class RemoteAccessServerInfo {
  const RemoteAccessServerInfo({
    required this.configured,
    required this.allowed,
    required this.target,
    required this.clients,
  });

  final bool configured;
  final bool allowed;
  final String target;

  /// ABI -> (sha256, size, path relative to the server).
  final Map<String, ({String sha256, int size, String path})> clients;

  static RemoteAccessServerInfo? fromJson(Object? json) {
    if (json is! Map) return null;
    final clients = <String, ({String sha256, int size, String path})>{};
    final raw = json['clients'];
    if (raw is Map) {
      raw.forEach((abi, v) {
        if (v is Map && v['sha256'] is String && v['path'] is String) {
          clients['$abi'] = (
            sha256: (v['sha256'] as String).toLowerCase(),
            size: (v['size'] as num?)?.toInt() ?? 0,
            path: v['path'] as String,
          );
        }
      });
    }
    return RemoteAccessServerInfo(
      configured: json['configured'] == true,
      allowed: json['allowed'] != false,
      target: json['target'] as String? ?? '',
      clients: clients,
    );
  }
}

/// A server this device joined the tailnet for.
class RemoteAccessEnrollment {
  const RemoteAccessEnrollment({
    required this.serverId,
    required this.target,
    required this.acceptRoutes,
    required this.controlUrl,
    required this.librarySha256,
    this.hostname = 'roxy',
    this.routes = const {},
    this.basePath = '',
  });

  /// The media server's path on the tunnel's target (`/jf` behind a proxy).
  /// Replaces the saved address's path when going through the tunnel, since
  /// a home address like `http://192.168.1.5:8096` has none.
  final String basePath;

  /// Other home services the app talks to besides the media server, such as
  /// the UI manifest server: home origin (`http://192.168.1.5:8097`) to the
  /// tailnet address that reaches it (`scarif:8097`). Used only while the
  /// tunnel is in use.
  final Map<String, String> routes;

  final String serverId;
  final String target;
  final bool acceptRoutes;
  final String controlUrl;
  final String librarySha256;

  /// This device's name on the tailnet.
  final String hostname;

  RemoteAccessEnrollment copyWithServer(String id) => RemoteAccessEnrollment(
    serverId: id,
    target: target,
    acceptRoutes: acceptRoutes,
    controlUrl: controlUrl,
    librarySha256: librarySha256,
    hostname: hostname,
    routes: routes,
    basePath: basePath,
  );

  Map<String, dynamic> toJson() => {
    'serverId': serverId,
    'target': target,
    'acceptRoutes': acceptRoutes,
    'controlUrl': controlUrl,
    'librarySha256': librarySha256,
    'hostname': hostname,
    'routes': routes,
    'basePath': basePath,
  };

  /// Reads the server's `routes` answer: a map of origin to target, or a
  /// list of {from, to}.
  static Map<String, String> parseRoutes(Object? raw) {
    final out = <String, String>{};
    void add(Object? from, Object? to) {
      if (from is! String || to is! String || to.isEmpty) return;
      final uri = Uri.tryParse(from.trim());
      if (uri == null || !uri.hasScheme || uri.host.isEmpty) return;
      out[uri.origin] = to.trim();
    }
    if (raw is Map) {
      raw.forEach(add);
    } else if (raw is List) {
      for (final r in raw) {
        if (r is Map) add(r['from'], r['to']);
      }
    }
    return out;
  }

  static RemoteAccessEnrollment? fromJson(Object? json) {
    if (json is! Map) return null;
    final serverId = json['serverId'];
    final target = json['target'];
    if (serverId is! String || target is! String) return null;
    return RemoteAccessEnrollment(
      serverId: serverId,
      target: target,
      acceptRoutes: json['acceptRoutes'] == true,
      controlUrl: json['controlUrl'] as String? ?? '',
      librarySha256: json['librarySha256'] as String? ?? '',
      hostname: json['hostname'] as String? ?? 'roxy',
      routes: parseRoutes(json['routes']),
      basePath: json['basePath'] as String? ?? '',
    );
  }
}

class RemoteAccessException implements Exception {
  const RemoteAccessException(this.message);
  final String message;
  @override
  String toString() => message;
}

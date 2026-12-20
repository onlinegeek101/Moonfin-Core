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
  });

  final String serverId;
  final String target;
  final bool acceptRoutes;
  final String controlUrl;
  final String librarySha256;

  /// This device's name on the tailnet.
  final String hostname;

  Map<String, dynamic> toJson() => {
    'serverId': serverId,
    'target': target,
    'acceptRoutes': acceptRoutes,
    'controlUrl': controlUrl,
    'librarySha256': librarySha256,
    'hostname': hostname,
  };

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
    );
  }
}

class RemoteAccessException implements Exception {
  const RemoteAccessException(this.message);
  final String message;
  @override
  String toString() => message;
}

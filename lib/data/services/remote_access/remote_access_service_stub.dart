import 'package:flutter/foundation.dart';
import 'package:server_core/server_core.dart';

import 'remote_access_types.dart';

export 'remote_access_types.dart';

/// Web and other builds: no built-in Tailscale.
class RemoteAccessService extends ChangeNotifier {
  RemoteAccessService._();
  static final RemoteAccessService instance = RemoteAccessService._();

  bool get supported => false;
  RemoteAccessEnrollment? enrollmentFor(String serverId) => null;
  String? get activeTunnelUrl => null;

  /// [url] unchanged: no tunnel here.
  Uri rewrite(Uri url) => url;

  Future<void> init() async {}

  Future<RemoteAccessServerInfo?> serverInfo(MediaServerClient client) async =>
      null;

  Future<void> enable({
    required String serverId,
    required MediaServerClient client,
    void Function(String step)? onStep,
  }) async => throw const RemoteAccessException('Not available on this device');

  Future<void> disable(String serverId) async {}

  Future<String> routeFor(String serverId, String address) async => address;

  Future<Map<String, dynamic>> status() async => const {};

  static bool get bundledEngine => false;

  Future<String> joinWithKey({
    required String authKey,
    required String serverUrl,
    required String target,
    required String deviceName,
    String controlUrl = '',
    bool acceptRoutes = false,
  }) async => throw const RemoteAccessException('Not available on this device');

  Future<void> bindServer(String serverId) async {}
}

// server-ui: which third-party apps are on this device, and launching into
// them. A small Android method channel (ServerUiApps.kt): `installed` checks
// packages, `launch` sends an explicit intent (url_launcher can't target a
// package). Only the packages a manifest names are ever asked about, and the
// answer goes to the server in the capability header so it can tailor the
// manifest. Everywhere else (iOS, desktop, web, tests) nothing is installed
// and launches fall back to opening the URL.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'detail_rules.dart';

const _channel = MethodChannel('roxy/apps');

bool get _isAndroid =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// Installed state of the packages manifests have asked about.
class ServerUiInstalledApps extends ChangeNotifier {
  ServerUiInstalledApps._();

  static final instance = ServerUiInstalledApps._();

  final Set<String> _checked = {};
  final Set<String> _installed = {};
  Future<void>? _pending;

  /// Installed packages among those checked.
  Set<String> get packages => Set.unmodifiable(_installed);

  bool isInstalled(String package) => _installed.contains(package);

  /// Whether every one of [packages] has been checked.
  bool knows(Iterable<String> packages) => packages.every(_checked.contains);

  /// Checks [candidates]: only unchecked ones, or all with [force] (on
  /// resume and before each manifest fetch, since apps come and go).
  /// Notifies when the installed set changed.
  Future<Set<String>> check(Iterable<String> candidates, {bool force = false}) {
    final todo = {
      for (final p in candidates)
        if (force || !_checked.contains(p)) p,
    };
    if (todo.isEmpty) return Future.value(packages);
    final run = (_pending ?? Future<void>.value()).then((_) => _check(todo));
    _pending = run.catchError((_) {});
    return run.then((_) => packages);
  }

  Future<void> _check(Set<String> todo) async {
    var found = <String>{};
    if (_isAndroid) {
      try {
        final result = await _channel.invokeListMethod<String>(
          'installed',
          todo.toList(),
        );
        found = {...?result};
      } on MissingPluginException {
        found = {};
      } on PlatformException catch (e) {
        debugPrint('[ServerUi] installed-app check failed: $e');
        return;
      }
    }
    final before = {..._installed};
    _checked.addAll(todo);
    _installed
      ..removeAll(todo)
      ..addAll(found);
    if (!setEquals(before, _installed)) notifyListeners();
  }
}

/// Sends [launch] as an Android intent. False when there is no channel or
/// nothing on the device handles it; the caller then opens the fallback.
Future<bool> serverUiLaunchIntent(ServerUiLaunch launch) async {
  if (!_isAndroid) return false;
  try {
    return await _channel.invokeMethod<bool>('launch', launch.toChannel()) ??
        false;
  } on MissingPluginException {
    return false;
  } on PlatformException catch (e) {
    debugPrint('[ServerUi] launch failed: $e');
    return false;
  }
}

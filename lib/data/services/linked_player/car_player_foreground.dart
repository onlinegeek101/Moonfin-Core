import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:get_it/get_it.dart';

import '../../../preference/user_preferences.dart';
import '../../../util/platform_detection.dart';

/// A car player only plays video, and only reaches the rear screen, with
/// Roxy on screen. When it's sent something while in the background it
/// opens itself, which Android allows with "Display over other apps".
class CarPlayerForeground {
  CarPlayerForeground._();

  static const _channel = MethodChannel('roxy/foreground');

  static bool get _isCarPlayer {
    if (!PlatformDetection.isAndroid) return false;
    final getIt = GetIt.instance;
    if (!getIt.isRegistered<UserPreferences>()) return false;
    return getIt<UserPreferences>().get(
      UserPreferences.linkedPlayerReceiverEnabled,
    );
  }

  /// Opens Roxy if this is a car player and it isn't on screen. Never throws.
  static Future<void> ensureOnScreen({AppLifecycleState? state}) async {
    if (!_isCarPlayer) return;
    final current = state ?? WidgetsBinding.instance.lifecycleState;
    if (current == AppLifecycleState.resumed) return;
    try {
      await _channel.invokeMethod<bool>('bringToFront');
    } catch (_) {}
  }

  /// Keeps a car player's process, and so its server connection, alive
  /// while it's set up as one; otherwise Android caches the app a minute
  /// after it leaves the screen and nothing sent to it arrives.
  static Future<void> keepAlive(bool on) async {
    if (!PlatformDetection.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('keepAlive', {'on': on});
    } catch (_) {}
  }

  /// Whether Android lets Roxy open itself from the background.
  static Future<bool> canOpenFromBackground() async {
    if (!PlatformDetection.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('canOpenFromBackground') ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Opens Android's "Display over other apps" page for Roxy.
  static Future<void> requestOpenFromBackground() async {
    try {
      await _channel.invokeMethod<bool>('requestOpenFromBackground');
    } catch (_) {}
  }
}

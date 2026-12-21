// server-ui: the look of the screens before Home (server list, adding a
// server, Who's watching, Sign In).
//
// Nothing has been fetched for a server yet when they show, so their theme
// comes from, in order: the theme of the last manifest this device saw for
// that server, then for any server, then the app's bundled default
// (assets/server_ui/signin-theme.json, a manifest `theme` block in the same
// schema, so a server's own theme can replace it). With none of those the
// screens keep the stock look.
//
// The theme is applied like a manifest's (tokens, component styles) while
// nobody is signed in. Its `components.signIn` block styles the pages
// themselves; every value is optional:
//
//   "signIn": {
//     "background": {"gradient": ["#74162B", "#3A0714"]},
//     "art": true,              // the last banner art, blurred, behind it all
//     "blur": 36, "dim": 0.55,  // how soft and how dark that art is
//     "title": {"size": 34},    // the large page title
//     "marquee": {"height": 44},// the app's wordmark above it
//     "code": {"color": "#F3E6C8", "size": 60, "spacing": 14},
//     "primary": {"background": "#F3E6C8", "foreground": "#3A0714"},
//     "error": "#F2C6B4"         // friendly error text (no red)
//   }

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin_design/moonfin_design.dart' show tryParseThemeColor;

import '../../auth/repositories/session_repository.dart';
import '../theme/server_ui_style.dart';
import '../theme/server_ui_theme.dart';

/// A theme the tests use in place of the cached and bundled ones.
@visibleForTesting
Map<String, Object?>? debugSignInThemeOverride;

const _asset = 'assets/server_ui/signin-theme.json';
const _key = 'server_ui_signin_theme';
const _artKey = 'server_ui_signin_art';

Map<String, Object?>? _bundled;

/// Reads the bundled default theme and, signed out, puts the sign-in look on.
/// Called once before the first frame; an app without the asset has none.
Future<void> serverUiLoadSignInDefault() async {
  try {
    final json = jsonDecode(await rootBundle.loadString(_asset));
    if (json is Map && json['theme'] is Map) {
      _bundled = (json['theme'] as Map).cast<String, Object?>();
    }
  } catch (_) {
    _bundled = null;
  }
  // Signed out at launch, the first screen is already one of these; signing
  // in or out later is the controller's to follow.
  final getIt = GetIt.instance;
  if (getIt.isRegistered<SessionRepository>() &&
      getIt<SessionRepository>().activeUserId == null) {
    serverUiApplyTheme(serverUiSignInTheme());
  }
}

PreferenceStore? get _store => GetIt.instance.isRegistered<PreferenceStore>()
    ? GetIt.instance<PreferenceStore>()
    : null;

Map<String, Object?>? _decode(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  try {
    final json = jsonDecode(raw);
    return json is Map ? json.cast<String, Object?>() : null;
  } catch (_) {
    return null;
  }
}

/// The theme the screens before Home wear for [serverId] (or the last
/// server), or null for the stock look.
Map<String, Object?>? serverUiSignInTheme({String? serverId}) {
  if (debugSignInThemeOverride case final theme?) return theme;
  final store = _store;
  return (serverId == null
          ? null
          : _decode(store?.getString('${_key}_$serverId'))) ??
      _decode(store?.getString(_key)) ??
      _bundled;
}

/// Keeps [theme], a manifest's, for the next time the device is signed out.
void serverUiRememberSignInTheme(String serverId, Map<String, Object?> theme) {
  final store = _store;
  if (store == null || theme.isEmpty) return;
  final raw = jsonEncode(theme);
  if (store.getString(_key) == raw) return;
  store.setString(_key, raw);
  store.setString('${_key}_$serverId', raw);
}

/// Drops the remembered theme and art (tests start from the bundled one).
@visibleForTesting
void debugForgetSignInLook() {
  final store = _store;
  _lastArt = null;
  if (store == null) return;
  for (final key in store.keys.where((k) => k.startsWith(_key))) {
    store.remove(key);
  }
  store.remove(_artKey);
}

String? _lastArt;

/// Keeps the banner's art [url] for the sign-in backdrop.
void serverUiRememberSignInArt(String? url) {
  if (url == null || url.isEmpty || url == _lastArt) return;
  _lastArt = url;
  _store?.setString(_artKey, url);
}

/// The sign-in pages' look, from the applied theme. Null while no theme is
/// applied: the stock pages.
class ServerUiSignInLook {
  const ServerUiSignInLook({
    required this.gradient,
    required this.text,
    required this.muted,
    required this.accent,
    required this.primary,
    required this.onPrimary,
    required this.surface,
    required this.error,
    required this.code,
    required this.codeSize,
    required this.codeSpacing,
    required this.titleSize,
    required this.marqueeHeight,
    required this.art,
    required this.blur,
    required this.dim,
  });

  final List<Color> gradient;
  final Color text;
  final Color muted;
  final Color accent;
  final Color primary;
  final Color onPrimary;

  /// Fields, tiles and the segmented control's track.
  final Color surface;
  final Color error;
  final Color code;
  final double codeSize;
  final double codeSpacing;
  final double titleSize;
  final double marqueeHeight;

  /// The last banner art, or null.
  final String? art;
  final double blur;
  final double dim;

  /// The look of the applied theme, or null without one.
  static ServerUiSignInLook? current() {
    final r = ServerUiStyle.active.value;
    final raw = r.components['signIn'];
    if (r.tokens.isEmpty && raw == null) return null;
    final s = raw ?? const <String, Object?>{};
    Map<String, Object?> m(Object? v) =>
        v is Map ? v.cast<String, Object?>() : const {};
    Color? c(Object? v) => v is String ? tryParseThemeColor(v) : null;
    double n(Object? v, double fallback, double lo, double hi) =>
        v is num ? v.toDouble().clamp(lo, hi) : fallback;
    final t = r.tokens;
    final background = t.color('background') ?? const Color(0xFF0A0A0C);
    final surface = t.color('surface') ?? const Color(0xFF161618);
    final text = t.color('text') ?? const Color(0xFFF5F5F7);
    final accent = t.color('accent') ?? text;
    final stops = [
      for (final v
          in (m(s['background'])['gradient'] is List
              ? m(s['background'])['gradient'] as List
              : const []))
        ?c(v),
    ];
    final primary = m(s['primary']);
    final code = m(s['code']);
    return ServerUiSignInLook(
      gradient: stops.length >= 2 ? stops : [surface, background],
      text: text,
      muted: t.color('textMuted') ?? text.withValues(alpha: 0.6),
      accent: accent,
      primary: c(primary['background']) ?? accent,
      onPrimary:
          c(primary['foreground']) ??
          t.color('onAccent') ??
          const Color(0xFF111111),
      surface: Color.lerp(surface, text, 0.08)!.withValues(alpha: 0.72),
      error: c(s['error']) ?? const Color(0xFFF2C6B4),
      code: c(code['color']) ?? text,
      codeSize: n(code['size'], 56, 32, 96),
      codeSpacing: n(code['spacing'], 12, 0, 32),
      titleSize: n(m(s['title'])['size'], 34, 22, 56),
      marqueeHeight: n(m(s['marquee'])['height'], 40, 0, 96),
      art: s['art'] == false ? null : _store?.getString(_artKey),
      blur: n(s['blur'], 36, 0, 80),
      dim: n(s['dim'], 0.55, 0, 1),
    );
  }
}

/// The look's colour for a sign-in page's ink, or null for stock.
Color? serverUiSignInInk() => ServerUiSignInLook.current()?.text;

// server-ui: the manifest's design tokens (`theme.tokens`), parsed into one
// immutable value. Colours, radii, a spacing scale, a type scale and the
// focus ring. Everything is optional: a missing or bad value is simply not
// set, so whatever reads it keeps the stock look.
//
// Written by a server as
//   "theme": {"tokens": {
//     "colors": {"background": "#120509", "accent": "#D4A24C", ...},
//     "radius": {"card": 10, "button": 999, "pill": 999},
//     "spacing": {"xs": 4, "sm": 8, "md": 16, "lg": 24, "xl": 40},
//     "typography": {"rowTitle": {"size": 18, "weight": 600}, ...},
//     "focus": {"ringWidth": 2, "ringColor": "colors.accent", "scale": 1.05}}}
// or, for a tvOS lift with no ring (server_ui_focus.dart),
//     "focus": {"ring": "none", "lift": {"scale": 1.09,
//               "shadow": {"blur": 30, "y": 16, "color": "#66000000"}, "sheen": 0.1}}
// The slice 1 shorthand (colors / radii / spacing / typeScale / focus right
// under `theme`) still reads; `tokens` wins where both are given.

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter/painting.dart';
import 'package:moonfin_design/moonfin_design.dart' show tryParseThemeColor;

import '../../util/platform_detection.dart';
import 'server_ui_focus.dart';

/// A font size and weight for one step of the type scale.
@immutable
class ServerUiTextToken {
  const ServerUiTextToken({this.size, this.weight, this.letterSpacing});

  final double? size;
  final FontWeight? weight;
  final double? letterSpacing;

  bool get isEmpty => size == null && weight == null && letterSpacing == null;

  /// [base] with this step's size and weight.
  TextStyle? apply(TextStyle? base) => isEmpty
      ? base
      : (base ?? const TextStyle()).copyWith(
          fontSize: size,
          fontWeight: weight,
          letterSpacing: letterSpacing,
        );

  /// `18`, or `{"size": 18, "weight": 600, "letterSpacing": 0.2}`.
  static ServerUiTextToken? parse(Object? raw) {
    if (raw is num) {
      final size = serverUiFontSize(raw);
      return size == null ? null : ServerUiTextToken(size: size);
    }
    if (raw is! Map) return null;
    final spacing = raw['letterSpacing'];
    final token = ServerUiTextToken(
      size: serverUiFontSize(raw['size'] ?? raw['fontSize']),
      weight: serverUiFontWeight(raw['weight'] ?? raw['fontWeight']),
      letterSpacing: spacing is num && spacing.abs() <= 4
          ? spacing.toDouble()
          : null,
    );
    return token.isEmpty ? null : token;
  }

  @override
  bool operator ==(Object other) =>
      other is ServerUiTextToken &&
      other.size == size &&
      other.weight == weight &&
      other.letterSpacing == letterSpacing;

  @override
  int get hashCode => Object.hash(size, weight, letterSpacing);
}

@immutable
class ServerUiTokens {
  const ServerUiTokens({
    this.colors = const {},
    this.radius = const {},
    this.spacing = defaultSpacing,
    this.typography = const {},
    this.focusRingWidth,
    this.focusRingColor,
    this.focusScale,
    this.focusRingOff = false,
    this.focusLift,
    this.typeScale = 1,
  });

  static const none = ServerUiTokens();

  /// The spacing steps a style can name when the server sends none.
  static const Map<String, double> defaultSpacing = {
    'xs': 4,
    'sm': 8,
    'md': 16,
    'lg': 24,
    'xl': 40,
  };

  /// background, surface, accent, onAccent, text, textMuted, focusRing, and
  /// any other name a component style wants to reference.
  final Map<String, Color> colors;

  /// card, button, pill, and any other name.
  final Map<String, double> radius;
  final Map<String, double> spacing;

  /// title, rowTitle, body, caption.
  final Map<String, ServerUiTextToken> typography;

  final double? focusRingWidth;

  /// `focus.ringColor`, else `colors.focusRing`.
  final Color? focusRingColor;

  /// How much a focused card grows (1.0 to 1.15). Motion has its own.
  final double? focusScale;

  /// `focus.ring: "none"` or `focus.ringWidth: 0`: cards draw no ring.
  final bool focusRingOff;

  /// `focus.lift`: the tvOS lift (scale, shadow, sheen).
  final ServerUiFocusLift? focusLift;

  /// `typography.scale`: every text in the app drawn this much larger (0.8
  /// to 1.6), on top of the user's own text size. 1: stock.
  final double typeScale;

  bool get isEmpty =>
      colors.isEmpty &&
      radius.isEmpty &&
      identical(spacing, defaultSpacing) &&
      typography.isEmpty &&
      focusRingWidth == null &&
      focusRingColor == null &&
      focusScale == null &&
      !focusRingOff &&
      focusLift == null &&
      typeScale == 1;

  Color? color(String name) => colors[name];
  ServerUiTextToken? text(String name) => typography[name];

  /// A token by path: `colors.accent`, `radius.button` (or `radii.button`),
  /// `spacing.md`, `typography.rowTitle` (or `type.rowTitle`),
  /// `focus.ringColor`, `focus.ringWidth`. Null for anything else.
  Object? lookup(String path) {
    final dot = path.indexOf('.');
    if (dot <= 0) return null;
    final group = path.substring(0, dot);
    final name = path.substring(dot + 1);
    return switch (group) {
      'colors' || 'color' => colors[name],
      'radius' || 'radii' => radius[name],
      'spacing' || 'space' => spacing[name],
      'typography' || 'typeScale' || 'type' => typography[name],
      'focus' => switch (name) {
        'ringColor' || 'color' => focusRingColor,
        'ringWidth' || 'width' => focusRingWidth,
        'scale' => focusScale,
        _ => null,
      },
      _ => null,
    };
  }

  /// Reads a whole manifest `theme` object.
  factory ServerUiTokens.fromTheme(Object? theme) {
    if (theme is! Map) return none;
    final tokens = theme['tokens'];
    // The slice 1 shorthand sits right under `theme`; `tokens` wins.
    Object? pick(List<String> keys) {
      for (final source in [if (tokens is Map) tokens, theme]) {
        for (final k in keys) {
          if (source[k] is Map) return source[k];
        }
      }
      return null;
    }

    Map<String, Object?> merged(List<String> keys) => {
      for (final source in [theme, if (tokens is Map) tokens])
        for (final k in keys)
          if (source[k] case final Map m)
            for (final e in m.entries) e.key.toString(): e.value,
    };

    final rawColors = merged(const ['colors']);
    final colors = <String, Color>{};
    // Two passes, so a colour can name another (`"focusRing": "colors.accent"`).
    for (final e in rawColors.entries) {
      final c = serverUiParseColor(e.value);
      if (c != null) colors[e.key] = c;
    }
    for (final e in rawColors.entries) {
      final v = e.value;
      if (colors.containsKey(e.key) || v is! String) continue;
      final ref = v.startsWith('colors.') ? colors[v.substring(7)] : null;
      if (ref != null) colors[e.key] = ref;
    }

    final radius = <String, double>{
      for (final e in merged(const ['radii', 'radius']).entries)
        e.key: ?_number(e.value, 0, 999),
    };
    final spacingRaw = merged(const ['spacing']);
    final spacing = spacingRaw.isEmpty
        ? defaultSpacing
        : <String, double>{
            ...defaultSpacing,
            for (final e in spacingRaw.entries)
              e.key: ?_number(e.value, 0, 400),
          };
    final typographyRaw = merged(const ['typeScale', 'typography']);
    final typography = <String, ServerUiTextToken>{
      for (final e in typographyRaw.entries)
        if (e.key != 'scale') e.key: ?ServerUiTextToken.parse(e.value),
    };
    // One number, or one per form factor ({"tv": 1.15}); a device it doesn't
    // name keeps 1.
    final scaleRaw = typographyRaw['scale'];
    final typeScale =
        _number(
          scaleRaw is Map ? scaleRaw[PlatformDetection.formFactor] : scaleRaw,
          0.8,
          1.6,
        ) ??
        1;

    final focus = pick(const ['focus']) as Map?;
    final ringRaw = focus?['ringColor'];
    final ringColor =
        serverUiParseColor(ringRaw) ??
        (ringRaw is String && ringRaw.startsWith('colors.')
            ? colors[ringRaw.substring(7)]
            : null) ??
        colors['focusRing'];
    final lift = ServerUiFocusLift.parse(focus?['lift']);
    final scale = focus?['scale'] ?? lift?.scale;
    final ringWidth = _number(focus?['ringWidth'], 0, 8);
    return ServerUiTokens(
      colors: colors,
      radius: radius,
      spacing: spacing,
      typography: typography,
      focusRingWidth: ringWidth,
      focusRingOff: focus?['ring'] == 'none' || ringWidth == 0,
      focusLift: lift,
      typeScale: typeScale,
      focusRingColor: ringColor,
      focusScale: scale is num && scale >= 1.0 && scale <= 1.15
          ? scale.toDouble()
          : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ServerUiTokens &&
      _mapEq(other.colors, colors) &&
      _mapEq(other.radius, radius) &&
      _mapEq(other.spacing, spacing) &&
      _mapEq(other.typography, typography) &&
      other.focusRingWidth == focusRingWidth &&
      other.focusRingColor == focusRingColor &&
      other.focusScale == focusScale &&
      other.focusRingOff == focusRingOff &&
      other.focusLift == focusLift &&
      other.typeScale == typeScale;

  @override
  int get hashCode => Object.hash(
    Object.hashAllUnordered(colors.entries.map((e) => (e.key, e.value))),
    Object.hashAllUnordered(radius.entries.map((e) => (e.key, e.value))),
    Object.hashAllUnordered(typography.entries.map((e) => (e.key, e.value))),
    focusRingWidth,
    focusRingColor,
    focusScale,
    focusRingOff,
    focusLift,
    typeScale,
  );
}

bool _mapEq<K, V>(Map<K, V> a, Map<K, V> b) =>
    a.length == b.length &&
    a.entries.every((e) => b.containsKey(e.key) && b[e.key] == e.value);

double? _number(Object? v, double min, double max) =>
    v is num && v >= min && v <= max ? v.toDouble() : null;

/// `#RGB`, `#RRGGBB`, `#AARRGGBB` or `transparent`. Null otherwise.
Color? serverUiParseColor(Object? v) {
  if (v is! String) return null;
  if (v.trim() == 'transparent') return const Color(0x00000000);
  return v.trim().startsWith('#') ? tryParseThemeColor(v) : null;
}

/// A font size from 8 to 96, else null.
double? serverUiFontSize(Object? v) => _number(v, 8, 96);

/// `600`, `"600"`, `"w600"`, `"bold"`, `"normal"`. Null otherwise.
FontWeight? serverUiFontWeight(Object? v) {
  if (v == 'bold') return FontWeight.bold;
  if (v == 'normal' || v == 'regular') return FontWeight.normal;
  if (v == 'medium') return FontWeight.w500;
  if (v == 'semibold') return FontWeight.w600;
  final n = v is num
      ? v.toInt()
      : v is String
      ? int.tryParse(v.startsWith('w') ? v.substring(1) : v)
      : null;
  if (n == null || n < 100 || n > 900 || n % 100 != 0) return null;
  return FontWeight.values[n ~/ 100 - 1];
}

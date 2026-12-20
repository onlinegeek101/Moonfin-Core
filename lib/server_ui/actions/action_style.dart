// server-ui: the small slice of styling detail actions need now. An action's
// `style` names a variant; `theme.components["button.<variant>"]` says what
// it looks like, with values that are tokens by path ("colors.accent") or
// literal hex colours. The full token system (ThemeExtension, radii, type
// scale) lands on the styling branch, which can replace this one function.
//
// Pure Dart: colours are ARGB ints.

/// How a stock detail button should draw a manifest action.
class ServerUiButtonStyle {
  const ServerUiButtonStyle({this.primary = false, this.color});

  static const none = ServerUiButtonStyle();

  /// Drawn as the stock primary (Play) button.
  final bool primary;

  /// Icon and label tint, ARGB.
  final int? color;
}

/// Resolves [variant] (and per-instance [overrides]) against [theme].
///
/// - `primary: true` / `emphasis: "primary"`, or the variant name `primary`,
///   draws the stock primary button.
/// - `color` (or `accent`) tints the icon.
ServerUiButtonStyle resolveServerUiButtonStyle(
  Map<String, Object?> theme,
  String? variant, [
  Map<String, Object?> overrides = const {},
]) {
  final components = theme['components'];
  final base = variant != null && components is Map
      ? components['button.$variant']
      : null;
  final spec = <String, Object?>{
    if (base is Map)
      for (final e in base.entries) '${e.key}': e.value,
    ...overrides,
  };
  final primary =
      variant == 'primary' ||
      spec['primary'] == true ||
      spec['emphasis'] == 'primary';
  final color = _color(theme, spec['color'] ?? spec['accent']);
  return ServerUiButtonStyle(primary: primary, color: color);
}

int? _color(Map<String, Object?> theme, Object? value, [int depth = 0]) {
  if (value is! String || depth > 4) return null;
  final v = value.trim();
  if (v.startsWith('#')) {
    final hex = v.substring(1);
    final parsed = int.tryParse(hex, radix: 16);
    if (parsed == null) return null;
    if (hex.length == 6) return 0xFF000000 | parsed;
    if (hex.length == 8) return parsed;
    return null;
  }
  // A token path, e.g. colors.accent.
  Object? node = theme;
  for (final part in v.split('.')) {
    if (node is! Map) return null;
    node = node[part];
  }
  return _color(theme, node, depth + 1);
}

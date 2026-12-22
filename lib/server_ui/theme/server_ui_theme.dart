// server-ui: the one adapter from a manifest theme onto the app's own theme
// system. Nothing here edits widgets; it derives.
//
// 1. Tokens → ThemeSpec. The user's picked built-in (or custom) theme stays
//    the base; the server's tokens override its colours, radii and focus
//    ring through `ThemeRegistry.setOverlay`, before OLED Mode. Everything
//    that reads `ThemeRegistry.active` / `AppColorScheme` follows.
// 2. Tokens → ThemeData. `serverUiThemeData` adds the type scale, button and
//    pill shapes, the muted text colour and the [ServerUiThemeExtension]
//    that carries component styles to `ServerUiStyle.of(context)`.
//
// No manifest theme: no overlay, no extension, the stock look.

import 'package:flutter/material.dart';
import 'package:moonfin_design/moonfin_design.dart';

import 'server_ui_style.dart';
import 'server_ui_tokens.dart';

/// ThemeColorTokens fields a server may also set by their own name, on top
/// of the semantic names (background, surface, accent, onAccent, text,
/// textMuted, focusRing).
const _specColorNames = {
  'onBackground',
  'onSurface',
  'surfaceVariant',
  'scrim',
  'buttonNormal',
  'buttonFocused',
  'buttonDisabled',
  'buttonActive',
  'onButtonNormal',
  'onButtonFocused',
  'onButtonDisabled',
  'inputBackground',
  'inputFocused',
  'inputBorder',
  'inputBorderFocused',
  'rangeTrack',
  'rangeProgress',
  'rangeThumb',
  'badgeBackground',
  'onBadge',
  'badgeUnplayed',
  'card',
  'accentSecondary',
};

double _contrast(Color a, Color b) {
  final la = a.withAlpha(255).computeLuminance();
  final lb = b.withAlpha(255).computeLuminance();
  return ((la > lb ? la : lb) + 0.05) / ((la > lb ? lb : la) + 0.05);
}

String _hex(Color c) =>
    '#${c.toARGB32().toRadixString(16).padLeft(8, '0').toUpperCase()}';

/// [base] with [tokens] laid over it. Pure. Returns [base] itself when the
/// tokens change nothing it draws.
ThemeSpec serverUiDeriveSpec(ThemeSpec base, ServerUiTokens tokens) {
  final t = tokens;
  final hasColors = t.colors.isNotEmpty || t.focusRingColor != null;
  final hasBorders =
      t.radius.containsKey('card') ||
      t.radius.containsKey('pill') ||
      t.focusRingColor != null ||
      t.focusRingWidth != null;
  if (!hasColors && !hasBorders && t.focusScale == null) return base;

  var colors = base.colors;
  if (hasColors) {
    final json = colors.toJson();
    final oldAccent = colors.accent;
    void set(String key, Color? c) {
      if (c != null) json[key] = _hex(c);
    }

    // A new accent takes every slot that wore the old one (badges, sliders,
    // the focused ink, ...), the way the built-in themes pair them.
    final accent = t.color('accent');
    if (accent != null) {
      for (final e in colors.toJson().entries) {
        if (tryParseThemeColor(e.value) == oldAccent) {
          json[e.key] = _hex(accent);
        }
      }
    }
    set('background', t.color('background'));
    set('surface', t.color('surface'));
    set('accent', accent);
    set('onAccent', t.color('onAccent'));
    final text = t.color('text');
    set('onSurface', text);
    set('onBackground', text);
    set('onButtonNormal', text);
    set('inputBorderFocused', t.focusRingColor);
    for (final name in _specColorNames) {
      set(name, t.color(name));
    }
    // Each fill's own ink, per state: a new accent can turn a fill and the
    // text on it the same colour (a white focused chip with white text). An
    // ink the server didn't set that no longer reads on its fill becomes
    // onAccent, or black or white.
    for (final (fill, ink) in const [
      ('buttonFocused', 'onButtonFocused'),
      ('accent', 'onAccent'),
      ('buttonNormal', 'onButtonNormal'),
    ]) {
      if (t.color(ink) != null) continue;
      final f = tryParseThemeColor(json[fill]);
      final i = tryParseThemeColor(json[ink]);
      if (f == null || i == null || _contrast(f, i) >= 3) continue;
      final onAccent = tryParseThemeColor(json['onAccent']);
      json[ink] = _hex(
        onAccent != null && _contrast(f, onAccent) >= 3
            ? onAccent
            : (f.computeLuminance() > 0.4
                  ? const Color(0xFF111111)
                  : const Color(0xFFFFFFFF)),
      );
    }
    try {
      colors = ThemeColorTokens.fromJson(json);
    } on ThemeSpecParseException {
      // Unreachable with colours we encoded ourselves; keep the base.
    }
  }

  var borders = base.borders;
  if (hasBorders) {
    final json = borders.toJson();
    final old = borders.focusBorder;
    if (t.radius['card'] case final r?) json['cardRadius'] = r;
    if (t.radius['pill'] case final r?) json['chipRadius'] = r;
    json['focusBorder'] = {
      'color': _hex(t.focusRingColor ?? old.color),
      'width': t.focusRingWidth ?? old.width,
    };
    try {
      borders = ThemeBorderTokens.fromJson(json);
    } on ThemeSpecParseException {
      // Keep the base.
    }
  }

  return ThemeSpec(
    id: base.id,
    displayName: base.displayName,
    description: base.description,
    author: base.author,
    colors: colors,
    borders: borders,
    semantic: base.semantic,
    book: base.book,
    fontFamily: base.fontFamily,
    bodyFontFamily: base.bodyFontFamily,
    textGlow: base.textGlow,
    navColorCycle: base.navColorCycle,
    navSurface: base.navSurface,
    isGlass: base.isGlass,
    isPixel: base.isPixel,
    accentTitles: base.accentTitles,
    edgeGlow: base.edgeGlow,
    outlinePanels: base.outlinePanels,
    cardFocusScale: t.focusScale ?? base.cardFocusScale,
    cardFocusEffect: base.cardFocusEffect,
    layout: base.layout,
    screens: base.screens,
  );
}

/// [base] (built by `AppTheme.buildTheme`) with the active server theme's
/// type scale, shapes and component styles. [base] itself without one.
ThemeData serverUiThemeData(ThemeData base, [ServerUiStyleResolver? resolver]) {
  final r = resolver ?? ServerUiStyle.active.value;
  if (r.isEmpty) return base;
  final t = r.tokens;

  TextStyle? step(String name, TextStyle? style) =>
      t.text(name)?.apply(style) ?? style;
  final tt = base.textTheme;
  final textTheme = tt.copyWith(
    headlineSmall: step('title', tt.headlineSmall),
    titleLarge: step('title', tt.titleLarge),
    bodyLarge: step('body', tt.bodyLarge),
    bodyMedium: step('body', tt.bodyMedium),
    bodySmall: step('caption', tt.bodySmall),
    labelSmall: step('caption', tt.labelSmall),
  );

  final buttonRadius = t.radius['button'];
  final buttonShape = buttonRadius == null
      ? null
      : RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(buttonRadius),
        );
  final pill = t.radius['pill'];
  final muted = t.color('textMuted');

  // One focus look for every Material button (dialogs, the Watch Party
  // lobby, ...): `button.secondary`'s focused fill and ink, no outline, so
  // they focus like the detail buttons. Absent: stock.
  final focus = r.resolve('button', variant: 'secondary').focused;
  final focusFill = focus?.background;
  final focusInk = focus?.foreground;
  ButtonStyle? styled(ButtonStyle? style) {
    if (buttonShape == null && focusFill == null) return null;
    var s = style ?? const ButtonStyle();
    if (buttonShape != null) {
      s = s.copyWith(shape: WidgetStatePropertyAll(buttonShape));
    }
    if (focusFill == null) return s;
    WidgetStateProperty<T?> onFocus<T>(T? focused, WidgetStateProperty<T?>? old) =>
        WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.focused)
              ? focused
              : old?.resolve(states),
        );
    return s.copyWith(
      backgroundColor: onFocus(focusFill, s.backgroundColor),
      foregroundColor: onFocus(focusInk, s.foregroundColor),
      iconColor: onFocus(focusInk, s.iconColor),
      overlayColor: onFocus<Color>(Colors.transparent, s.overlayColor),
      side: onFocus<BorderSide>(BorderSide.none, s.side),
      shadowColor: onFocus<Color>(focus?.shadow?.color, s.shadowColor),
      elevation: onFocus<double>(focus?.shadow == null ? null : 6, s.elevation),
    );
  }

  ButtonStyle? filled = styled(base.filledButtonTheme.style);
  ButtonStyle? outlined = styled(base.outlinedButtonTheme.style);
  ButtonStyle? text = focusFill == null ? null : styled(base.textButtonTheme.style);
  ButtonStyle? elevated = focusFill == null ? null : styled(base.elevatedButtonTheme.style);

  return base.copyWith(
    textTheme: textTheme,
    colorScheme: muted == null
        ? null
        : base.colorScheme.copyWith(onSurfaceVariant: muted),
    filledButtonTheme: filled == null ? null : FilledButtonThemeData(style: filled),
    outlinedButtonTheme: outlined == null ? null : OutlinedButtonThemeData(style: outlined),
    textButtonTheme: text == null ? null : TextButtonThemeData(style: text),
    elevatedButtonTheme: elevated == null ? null : ElevatedButtonThemeData(style: elevated),
    chipTheme: pill == null
        ? null
        : base.chipTheme.copyWith(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(pill),
            ),
          ),
    extensions: [...base.extensions.values, ServerUiThemeExtension(r)],
  );
}

/// Makes [theme] (a manifest's `theme` object, or null for none) the app's
/// server theme. Called by the server UI controller whenever the manifest
/// changes. A no-op when nothing changed.
void serverUiApplyTheme(Object? theme) {
  final resolver = theme == null
      ? ServerUiStyleResolver.none
      : ServerUiStyleResolver.fromTheme(theme);
  if (resolver == ServerUiStyle.active.value) return;
  ServerUiStyle.active.value = resolver;
  final tokens = resolver.tokens;
  ThemeRegistry.setOverlay(
    tokens.isEmpty ? null : (base) => serverUiDeriveSpec(base, tokens),
  );
}

/// The focus ring colour: the server theme's, when it sets one, else the
/// user's Focus Border Color.
Color serverUiFocusColor(Color user) =>
    ServerUiStyle.active.value.tokens.focusRingColor ?? user;

/// The theme's `typography.scale` (1 without one), for the app's text scaler.
double serverUiTypeScale() => ServerUiStyle.active.value.tokens.typeScale;

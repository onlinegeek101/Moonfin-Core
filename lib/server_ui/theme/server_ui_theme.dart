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

  return base.copyWith(
    textTheme: textTheme,
    colorScheme: muted == null
        ? null
        : base.colorScheme.copyWith(onSurfaceVariant: muted),
    filledButtonTheme: buttonShape == null
        ? null
        : FilledButtonThemeData(
            style: (base.filledButtonTheme.style ?? const ButtonStyle())
                .copyWith(shape: WidgetStatePropertyAll(buttonShape)),
          ),
    outlinedButtonTheme: buttonShape == null
        ? null
        : OutlinedButtonThemeData(
            style: (base.outlinedButtonTheme.style ?? const ButtonStyle())
                .copyWith(shape: WidgetStatePropertyAll(buttonShape)),
          ),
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

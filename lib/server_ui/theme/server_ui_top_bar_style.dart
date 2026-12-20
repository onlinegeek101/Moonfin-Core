// server-ui: the top bar's look as a server-chosen preset. Typed, not a
// widget tree: an enum preset plus a few overridable props, written under
// `theme.components.topBar`:
//
//   "topBar": {"preset": "appleTv"}
//   "topBar": {"preset": "fireTv", "showIcons": true, "indicator": "underline"}
//   "topBar": {"preset": "roxy", "pillBackground": "#66120509"}
//
// - roxy:    today's look. Labels open on focus, the current page gets a
//            subtle tint and a full-strength icon.
// - fireTv:  text labels always shown, no pill behind the bar; the current
//            page is bold with an accent underline, focus turns text white.
// - appleTv: labels only, centered on a translucent pill bar; the focused
//            entry is a white pill with dark text, lifted slightly; the
//            current page, unfocused, is brighter text.
//
// Colours can still be tuned per state with `topBar.pill`
// ({background, foreground, focused: {...}, selected: {...}}), and each
// manifest top bar entry may carry its own `style` / `styleOverrides`.
// Without `topBar` the stock (roxy) look stays and nothing here runs.

import 'package:flutter/material.dart';

import '../server_ui_manifest.dart';
import 'server_ui_style.dart';

enum ServerUiTopBarPreset { roxy, fireTv, appleTv }

/// How the current page is marked.
enum ServerUiNavIndicator { tint, underline, pill, none }

@immutable
class ServerUiTopBarLook {
  const ServerUiTopBarLook({
    this.preset = ServerUiTopBarPreset.roxy,
    this.showIcons = true,
    this.showLabels,
    this.indicator = ServerUiNavIndicator.tint,
    this.pillBackground,
    this.centered = false,
  });

  final ServerUiTopBarPreset preset;
  final bool showIcons;

  /// true: always; false: never (icon only); null: on focus, as stock.
  final bool? showLabels;
  final ServerUiNavIndicator indicator;

  /// The bar's own fill. Null keeps the stock bar, transparent drops it.
  final Color? pillBackground;

  /// Entries sit in the middle of the screen.
  final bool centered;

  static const roxy = ServerUiTopBarLook();
  static const fireTv = ServerUiTopBarLook(
    preset: ServerUiTopBarPreset.fireTv,
    showIcons: false,
    showLabels: true,
    indicator: ServerUiNavIndicator.underline,
    pillBackground: Color(0x00000000),
  );
  static const appleTv = ServerUiTopBarLook(
    preset: ServerUiTopBarPreset.appleTv,
    showIcons: false,
    showLabels: true,
    indicator: ServerUiNavIndicator.pill,
    pillBackground: Color(0x33FFFFFF),
    centered: true,
  );

  static ServerUiTopBarLook forPreset(ServerUiTopBarPreset p) => switch (p) {
    ServerUiTopBarPreset.roxy => roxy,
    ServerUiTopBarPreset.fireTv => fireTv,
    ServerUiTopBarPreset.appleTv => appleTv,
  };

  /// `components.topBar` with an instance's overrides on top, or null when
  /// the theme has no `topBar` (stock look).
  static ServerUiTopBarLook? fromResolver(
    ServerUiStyleResolver resolver, {
    ServerUiStyleRef? instance,
  }) {
    final raw = resolver.components['topBar'];
    if (raw == null) return null;
    final p = {...raw, ...?instance?.overrides};
    final preset = ServerUiTopBarPreset.values
        .where((v) => v.name == p['preset'])
        .firstOrNull;
    final base = forPreset(preset ?? ServerUiTopBarPreset.roxy);
    final icons = p['showIcons'];
    final labels = p['showLabels'];
    final indicator = ServerUiNavIndicator.values
        .where((v) => v.name == p['indicator'])
        .firstOrNull;
    final centered = p['centered'];
    return ServerUiTopBarLook(
      preset: base.preset,
      showIcons: icons is bool ? icons : base.showIcons,
      showLabels: labels is bool ? labels : base.showLabels,
      indicator: indicator ?? base.indicator,
      pillBackground: resolver.color(p['pillBackground']) ?? base.pillBackground,
      centered: centered is bool ? centered : base.centered,
    );
  }

  /// A top bar entry's face in one state. Pure, for tests. [text] and
  /// [accent] are the theme's; [pill] is `topBar.pill` for this entry.
  ServerUiNavFace face({
    required bool focused,
    required bool selected,
    required bool stockShowsLabel,
    required Color text,
    required Color accent,
    ServerUiComponentStyle pill = ServerUiComponentStyle.none,
  }) {
    const white = Color(0xFFFFFFFF);
    Color? background;
    Color? foreground;
    FontWeight? weight;
    Decoration? marker;
    var lift = 1.0;
    switch (indicator) {
      case ServerUiNavIndicator.tint:
        break; // Stock colours.
      case ServerUiNavIndicator.underline:
        background = const Color(0x00000000);
        foreground = focused
            ? white
            : text.withValues(alpha: selected ? 1 : 0.7);
        if (selected) {
          weight = FontWeight.w700;
          marker = UnderlineTabIndicator(
            borderSide: BorderSide(color: accent, width: 3),
            insets: const EdgeInsets.symmetric(horizontal: 14),
          );
        }
      case ServerUiNavIndicator.pill:
        background = focused ? white : const Color(0x00000000);
        foreground = focused
            ? const Color(0xFF111111)
            : text.withValues(alpha: selected ? 1 : 0.6);
        if (focused) lift = 1.06;
      case ServerUiNavIndicator.none:
        background = const Color(0x00000000);
        foreground = focused
            ? white
            : text.withValues(alpha: selected ? 1 : 0.7);
    }
    final s = pill.forState(focused: focused, selected: selected);
    final showLabel = s.showsLabel(
      stock: showLabels ?? stockShowsLabel,
      focused: focused,
    );
    return ServerUiNavFace(
      background: s.background ?? background,
      foreground: s.foreground ?? foreground,
      // An entry always keeps one of the two.
      showIcon: s.iconOnly == true || showIcons || !showLabel,
      showLabel: showLabel,
      weight: s.text?.weight ?? weight,
      marker: marker,
      lift: lift,
    );
  }
}

/// What an [ExpandableIconButton] draws differently. Nulls keep stock.
@immutable
class ServerUiNavFace {
  const ServerUiNavFace({
    this.background,
    this.foreground,
    this.showIcon = true,
    this.showLabel = false,
    this.weight,
    this.marker,
    this.lift = 1,
  });

  final Color? background;
  final Color? foreground;
  final bool showIcon;
  final bool showLabel;
  final FontWeight? weight;

  /// Drawn over the entry, e.g. an underline.
  final Decoration? marker;

  /// Scale while focused.
  final double lift;

  /// For AnimatedContainer.transform, null when there is no lift.
  Matrix4? get transform =>
      lift == 1 ? null : Matrix4.diagonal3Values(lift, lift, 1);
}

ServerUiTopBarLook? _look(BuildContext context) {
  final style = ServerUiStyle.of(context);
  return ServerUiTopBarLook.fromResolver(
    style.resolver,
    instance: ServerUiStyleScope.of(context, 'topBar'),
  );
}

/// The hook ExpandableIconButton calls: this entry's face, or null for the
/// stock look (no `topBar` in the theme).
ServerUiNavFace? serverUiNavFace(
  BuildContext context, {
  required bool focused,
  required bool selected,
  required bool expanded,
  required Color text,
  required Color accent,
}) => _look(context)?.face(
  focused: focused,
  selected: selected,
  stockShowsLabel: expanded,
  text: text,
  accent: accent,
  pill: ServerUiStyle.of(context).topBarPill(),
);

/// The hook the top toolbar's `_wrapPill` calls: the preset's bar around
/// [child], or null for the stock bar.
Widget? serverUiTopBarSurface(BuildContext context, Widget child) {
  final fill = _look(context)?.pillBackground;
  if (fill == null) return null;
  if (fill.a == 0) return child;
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: fill,
      borderRadius: BorderRadius.circular(999),
    ),
    child: child,
  );
}

/// Where the top toolbar puts its entries, or null for stock.
AlignmentGeometry? serverUiTopBarAlignment(BuildContext context) =>
    (_look(context)?.centered ?? false) ? Alignment.center : null;

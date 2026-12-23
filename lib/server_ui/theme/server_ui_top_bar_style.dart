// server-ui: the top bar's look as plain style properties. The server sends
// what to draw; the app has no named looks of its own. Written under
// `theme.components.topBar`:
//
//   "topBar": {
//     "bar":  {"background": "#33FFFFFF", "radius": 999, "padding": [4, 8],
//              "blur": 20, "alignment": "center"},
//     "item": {"showIcon": false, "showLabel": true, "gap": 8,
//              "padding": [0, 24], "radius": 999, "fontWeight": 600,
//              "normal":   {"foreground": "#99FFFFFF"},
//              "selected": {"foreground": "#FFFFFFFF",
//                           "underline": {"height": 3, "color": "colors.accent", "inset": 14}},
//              "focused":  {"background": "#FFFFFFFF", "foreground": "#FF111111",
//                           "scale": 1.06, "elevation": 6},
//              "focusedSelected": {...}}
//   }
//
// State blocks stack: normal, then selected, then focused, then
// focusedSelected; a later block's props win. Each holds background,
// foreground, iconColor, border, underline {height, color, inset}, scale,
// elevation and fontWeight. Any prop left out keeps the stock look, so no
// `topBar` at all is today's bar: labels open on focus and the current page
// gets a subtle tint and a full-strength icon.
//
// A top bar entry's own `style` / `styleOverrides` is an `item` block laid
// over this one for that entry. `preset` (roxy, fireTv, appleTv) is a
// deprecated alias that expands to the example blocks in
// docs/server-driven-ui/example-manifest.json; the server's own props win.

import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../server_ui_manifest.dart';
import 'server_ui_style.dart';

/// One state's look. Nulls keep the stock value.
@immutable
class ServerUiNavStateStyle {
  const ServerUiNavStateStyle({
    this.background,
    this.foreground,
    this.iconColor,
    this.borderColor,
    this.borderWidth,
    this.underlineHeight,
    this.underlineColor,
    this.underlineInset,
    this.scale,
    this.elevation,
    this.fontWeight,
  });

  static const none = ServerUiNavStateStyle();

  final Color? background;
  final Color? foreground;

  /// Defaults to [foreground].
  final Color? iconColor;
  final Color? borderColor;
  final double? borderWidth;

  /// An underline under the entry, drawn when its height is over 0.
  final double? underlineHeight;

  /// Defaults to the foreground.
  final Color? underlineColor;

  /// Horizontal inset from the entry's edges.
  final double? underlineInset;
  final double? scale;

  /// Shadow depth, as Material elevation.
  final double? elevation;
  final FontWeight? fontWeight;

  /// [o]'s props over these.
  ServerUiNavStateStyle over(ServerUiNavStateStyle o) => ServerUiNavStateStyle(
    background: o.background ?? background,
    foreground: o.foreground ?? foreground,
    iconColor: o.iconColor ?? iconColor,
    borderColor: o.borderColor ?? borderColor,
    borderWidth: o.borderWidth ?? borderWidth,
    underlineHeight: o.underlineHeight ?? underlineHeight,
    underlineColor: o.underlineColor ?? underlineColor,
    underlineInset: o.underlineInset ?? underlineInset,
    scale: o.scale ?? scale,
    elevation: o.elevation ?? elevation,
    fontWeight: o.fontWeight ?? fontWeight,
  );

  static ServerUiNavStateStyle parse(ServerUiStyleResolver r, Object? raw) {
    if (raw is! Map) return none;
    final p = {for (final e in raw.entries) '${e.key}': e.value};
    // Colours, border and weight read the way every component style does.
    final typed = _typed(r, {
      for (final k in const [
        'background',
        'foreground',
        'border',
        'borderColor',
        'borderWidth',
        'fontWeight',
      ])
        if (p.containsKey(k)) k: p[k],
    });
    final underline = p['underline'];
    final u = underline is Map ? underline : const {};
    return ServerUiNavStateStyle(
      background: typed.background,
      foreground: typed.foreground,
      iconColor: r.color(p['iconColor']),
      borderColor: typed.borderColor,
      borderWidth: typed.borderWidth,
      underlineHeight: underline == 'none' ? 0 : r.number(u['height'], 0, 16),
      underlineColor: r.color(u['color']),
      underlineInset: r.number(u['inset'], 0, 200),
      scale: r.number(p['scale'], 0.5, 1.5),
      elevation: r.number(p['elevation'], 0, 24),
      fontWeight: typed.text?.weight,
    );
  }
}

/// `topBar.bar`: the bar behind the entries.
@immutable
class ServerUiTopBarBarStyle {
  const ServerUiTopBarBarStyle({
    this.background,
    this.radius,
    this.padding,
    this.blur,
    this.alignment,
  });

  /// Null keeps the stock bar; a fully transparent colour drops it.
  final Color? background;
  final double? radius;
  final EdgeInsets? padding;

  /// Backdrop blur sigma.
  final double? blur;

  /// Where the entries sit: start, center or end.
  final AlignmentGeometry? alignment;

  static ServerUiTopBarBarStyle parse(ServerUiStyleResolver r, Object? raw) {
    if (raw is! Map) return const ServerUiTopBarBarStyle();
    return ServerUiTopBarBarStyle(
      background: r.color(raw['background']),
      radius: r.number(raw['radius'], 0, 999),
      padding: r.padding(raw['padding']),
      blur: r.number(raw['blur'], 0, 100),
      alignment: switch (raw['alignment']) {
        'start' || 'left' => AlignmentDirectional.centerStart,
        'center' => Alignment.center,
        'end' || 'right' => AlignmentDirectional.centerEnd,
        _ => null,
      },
    );
  }
}

/// `topBar.item`: each entry.
@immutable
class ServerUiTopBarItemStyle {
  const ServerUiTopBarItemStyle({
    this.showIcon,
    this.showLabel = ServerUiLabelVisibility.auto,
    this.gap,
    this.padding,
    this.radius,
    this.fontSize,
    this.fontWeight,
    this.letterSpacing,
    this.normal = ServerUiNavStateStyle.none,
    this.selected = ServerUiNavStateStyle.none,
    this.focused = ServerUiNavStateStyle.none,
    this.focusedSelected = ServerUiNavStateStyle.none,
  });

  final bool? showIcon;

  /// true (always), false (never), "focused"; absent: stock (on focus).
  final ServerUiLabelVisibility showLabel;

  /// Space between icon and label.
  final double? gap;
  final EdgeInsets? padding;
  final double? radius;
  final double? fontSize;
  final FontWeight? fontWeight;
  final double? letterSpacing;
  final ServerUiNavStateStyle normal;
  final ServerUiNavStateStyle selected;
  final ServerUiNavStateStyle focused;
  final ServerUiNavStateStyle focusedSelected;

  static ServerUiTopBarItemStyle parse(ServerUiStyleResolver r, Object? raw) {
    if (raw is! Map) return const ServerUiTopBarItemStyle();
    final p = {for (final e in raw.entries) '${e.key}': e.value};
    final text = _typed(r, {
      for (final k in const ['typography', 'text', 'fontSize', 'fontWeight'])
        if (p.containsKey(k)) k: p[k],
    }).text;
    final icon = p['showIcon'];
    return ServerUiTopBarItemStyle(
      showIcon: icon is bool ? icon : null,
      showLabel: switch (p['showLabel']) {
        true || 'always' => ServerUiLabelVisibility.always,
        false || 'never' => ServerUiLabelVisibility.never,
        'focused' || 'focus' => ServerUiLabelVisibility.focused,
        _ => ServerUiLabelVisibility.auto,
      },
      gap: r.number(p['gap'], 0, 100),
      padding: r.padding(p['padding']),
      radius: r.number(p['radius'], 0, 999),
      fontSize: text?.size,
      fontWeight: text?.weight,
      letterSpacing: text?.letterSpacing,
      normal: ServerUiNavStateStyle.parse(r, p['normal']),
      selected: ServerUiNavStateStyle.parse(r, p['selected']),
      focused: ServerUiNavStateStyle.parse(r, p['focused']),
      focusedSelected: ServerUiNavStateStyle.parse(r, p['focusedSelected']),
    );
  }

  /// The blocks for this state, stacked.
  ServerUiNavStateStyle forState({
    required bool focused,
    required bool selected,
  }) {
    var s = normal;
    if (selected) s = s.over(this.selected);
    if (focused) s = s.over(this.focused);
    if (focused && selected) s = s.over(focusedSelected);
    return s;
  }
}

/// `theme.components.topBar`, read.
@immutable
class ServerUiTopBarLook {
  const ServerUiTopBarLook({
    this.bar = const ServerUiTopBarBarStyle(),
    this.item = const ServerUiTopBarItemStyle(),
  });

  final ServerUiTopBarBarStyle bar;
  final ServerUiTopBarItemStyle item;

  /// The old named looks, now only an alias for these blocks (the same ones
  /// the example manifest shows). Deprecated: send the blocks.
  static const presets = <String, Map<String, Object?>>{
    'roxy': {
      'item': {
        'selected': {'background': '#29FFFFFF'},
      },
    },
    'fireTv': {
      'bar': {'background': 'transparent'},
      'item': {
        'showIcon': false,
        'showLabel': true,
        'normal': {'background': 'transparent', 'foreground': '#B3FFFFFF'},
        'selected': {
          'foreground': '#FFFFFFFF',
          'fontWeight': 700,
          'underline': {'height': 3, 'color': 'colors.accent', 'inset': 14},
        },
        'focused': {'foreground': '#FFFFFFFF'},
      },
    },
    'appleTv': {
      'bar': {
        'background': '#33FFFFFF',
        'radius': 999,
        'padding': [4, 8],
        'blur': 20,
        'alignment': 'center',
      },
      'item': {
        'showIcon': false,
        'showLabel': true,
        'normal': {'background': 'transparent', 'foreground': '#99FFFFFF'},
        'selected': {'foreground': '#FFFFFFFF'},
        'focused': {
          'background': '#FFFFFFFF',
          'foreground': '#FF111111',
          'scale': 1.06,
          'elevation': 6,
        },
      },
    },
  };

  /// `components.topBar` with an entry's [instance] (an `item` block) on top,
  /// or null when neither says anything (stock look).
  static ServerUiTopBarLook? fromResolver(
    ServerUiStyleResolver resolver, {
    ServerUiStyleRef? instance,
  }) {
    final raw = resolver.components['topBar'];
    final entry = instance?.overrides ?? const <String, Object?>{};
    if (raw == null && entry.isEmpty) return null;
    final preset = presets[raw?['preset']];
    var merged = _deepMerge(preset ?? const {}, raw ?? const {});
    if (entry.isNotEmpty) {
      merged = _deepMerge(merged, {'item': entry});
    }
    return ServerUiTopBarLook(
      bar: ServerUiTopBarBarStyle.parse(resolver, merged['bar']),
      item: ServerUiTopBarItemStyle.parse(resolver, merged['item']),
    );
  }

  /// A top bar entry's face in one state. Pure, for tests.
  /// [stockShowsLabel] is whether the stock button shows its label now.
  ServerUiNavFace face({
    required bool focused,
    required bool selected,
    required bool stockShowsLabel,
  }) {
    final s = item.forState(focused: focused, selected: selected);
    final showLabel = switch (item.showLabel) {
      ServerUiLabelVisibility.auto => stockShowsLabel,
      ServerUiLabelVisibility.always => true,
      ServerUiLabelVisibility.focused => focused,
      ServerUiLabelVisibility.never => false,
    };
    final underline = s.underlineHeight ?? 0;
    final underlineColor = s.underlineColor ?? s.foreground;
    return ServerUiNavFace(
      background: s.background,
      foreground: s.foreground,
      iconColor: s.iconColor ?? s.foreground,
      border: s.borderColor == null && s.borderWidth == null
          ? null
          : Border.all(
              color: s.borderColor ?? const Color(0x00000000),
              width: s.borderWidth ?? 1,
            ),
      // An entry always keeps one of the two.
      showIcon: (item.showIcon ?? true) || !showLabel,
      showLabel: showLabel,
      gap: item.gap,
      padding: item.padding,
      radius: item.radius,
      fontSize: item.fontSize,
      weight: s.fontWeight ?? item.fontWeight,
      letterSpacing: item.letterSpacing,
      marker: underline > 0 && underlineColor != null
          ? UnderlineTabIndicator(
              borderSide: BorderSide(color: underlineColor, width: underline),
              insets: EdgeInsets.symmetric(horizontal: s.underlineInset ?? 0),
            )
          : null,
      lift: s.scale ?? 1,
      elevation: s.elevation,
    );
  }
}

/// What an [ExpandableIconButton] draws differently. Nulls keep stock.
@immutable
class ServerUiNavFace {
  const ServerUiNavFace({
    this.background,
    this.foreground,
    this.iconColor,
    this.border,
    this.showIcon = true,
    this.showLabel = false,
    this.gap,
    this.padding,
    this.radius,
    this.fontSize,
    this.weight,
    this.letterSpacing,
    this.marker,
    this.lift = 1,
    this.elevation,
  });

  final Color? background;
  final Color? foreground;
  final Color? iconColor;
  final BoxBorder? border;
  final bool showIcon;
  final bool showLabel;
  final double? gap;
  final EdgeInsets? padding;
  final double? radius;
  final double? fontSize;
  final FontWeight? weight;
  final double? letterSpacing;

  /// Drawn over the entry, e.g. an underline.
  final Decoration? marker;

  /// Scale in this state.
  final double lift;
  final double? elevation;

  /// For AnimatedContainer.transform, null when there is no lift.
  Matrix4? get transform =>
      lift == 1 ? null : Matrix4.diagonal3Values(lift, lift, 1);

  /// Shadows for [elevation], null for none.
  List<BoxShadow>? get shadows {
    final e = elevation;
    if (e == null || e <= 0) return null;
    return [
      BoxShadow(
        color: const Color(0x66000000),
        blurRadius: e * 2,
        offset: Offset(0, e / 2),
      ),
    ];
  }

  /// [stock] with this face's fill, radius, border and shadow on top.
  BoxDecoration decorate(BoxDecoration stock) => stock.copyWith(
    color: background ?? stock.color,
    borderRadius: radius == null ? null : BorderRadius.circular(radius!),
    border: border ?? stock.border,
    boxShadow: shadows ?? stock.boxShadow,
  );
}

ServerUiTopBarLook? _look(BuildContext context) =>
    ServerUiTopBarLook.fromResolver(
      ServerUiStyle.of(context).resolver,
      instance: ServerUiStyleScope.of(context, 'topBar'),
    );

/// The hook ExpandableIconButton calls: this entry's face, or null for the
/// stock look (no `topBar` style).
ServerUiNavFace? serverUiNavFace(
  BuildContext context, {
  required bool focused,
  required bool selected,
  required bool expanded,
}) =>
    _look(context)
        ?.face(focused: focused, selected: selected, stockShowsLabel: expanded);

/// The hook the top toolbar's `_wrapPill` calls: the server's bar around
/// [child], or null for the stock bar.
Widget? serverUiTopBarSurface(BuildContext context, Widget child) {
  final bar = _look(context)?.bar;
  final fill = bar?.background;
  if (bar == null || fill == null) return null;
  if (fill.a == 0) {
    return bar.padding == null
        ? child
        : Padding(padding: bar.padding!, child: child);
  }
  final radius = BorderRadius.circular(bar.radius ?? 999);
  Widget surface = Container(
    padding:
        bar.padding ?? const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(color: fill, borderRadius: radius),
    child: child,
  );
  final blur = bar.blur ?? 0;
  if (blur > 0) {
    // Its own layer, so the bar's blur is composited apart from the page and
    // the labels repaint without the page. A blur re-samples what's behind it
    // every frame that changes; a dense `background` alone is far cheaper on
    // TV GPUs (the Apple TV example uses no blur).
    surface = RepaintBoundary(
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
          child: RepaintBoundary(child: surface),
        ),
      ),
    );
  }
  return surface;
}

/// Where the top toolbar puts its entries, or null for stock.
AlignmentGeometry? serverUiTopBarAlignment(BuildContext context) =>
    _look(context)?.bar.alignment;

ServerUiComponentStyle _typed(
  ServerUiStyleResolver r,
  Map<String, Object?> props,
) => props.isEmpty
    ? ServerUiComponentStyle.none
    : ServerUiStyleResolver(
        tokens: r.tokens,
        components: {'_': props},
      ).resolve('_');

Map<String, Object?> _deepMerge(
  Map<Object?, Object?> a,
  Map<Object?, Object?> b,
) {
  final out = <String, Object?>{for (final e in a.entries) '${e.key}': e.value};
  for (final e in b.entries) {
    final k = '${e.key}';
    final old = out[k];
    out[k] = old is Map && e.value is Map
        ? _deepMerge(old, e.value as Map)
        : e.value;
  }
  return out;
}

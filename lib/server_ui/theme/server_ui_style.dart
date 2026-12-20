// server-ui: component style variants and the resolver widgets call.
//
// A manifest names looks, never widget trees (Airbnb Ghost style): the theme
// keeps variants by `<component>.<variant>` key, any component instance picks
// one with `style` and may override props inline, and the client's own
// widgets read the resolved, typed props. Unknown props are ignored; a prop
// that doesn't resolve is left null, which every caller reads as "stock".
//
//   "components": {
//     "button":           {"radius": "radius.button"},          // all buttons
//     "button.primary":   {"background": "colors.accent",
//                          "foreground": "colors.onAccent",
//                          "focused": {"background": "colors.text"}},
//     "button.ghost":     {"background": "transparent",
//                          "border": {"color": "colors.textMuted", "width": 1}},
//     "mediaBar.infoCard":{"position": "bottomStart", "maxWidth": 720,
//                          "opacity": 0.55, "radius": "radius.card"}
//   }
//
// Merge order, later wins: `<component>` → `<component>.<variant>` →
// instance overrides. `focused` / `selected` blocks merge the same way and
// apply on top for that state.
//
// Slice 2 (detail actions) calls, for example:
//   ServerUiStyle.of(context).button('primary', instance: action.style)
// or wraps a stock button in ServerUiStyleScope(component: 'button', ...).

import 'package:flutter/material.dart';

import '../server_ui_manifest.dart';
import 'server_ui_tokens.dart';

/// When a button shows its label.
enum ServerUiLabelVisibility {
  /// Stock: whatever the button does today (usually on focus).
  auto,
  always,
  focused,
  never,
}

/// The typed props of one resolved component style. Every field is
/// optional; null means "keep the stock value".
@immutable
class ServerUiComponentStyle {
  const ServerUiComponentStyle({
    this.background,
    this.foreground,
    this.borderColor,
    this.borderWidth,
    this.radius,
    this.padding,
    this.height,
    this.minWidth,
    this.maxWidth,
    this.opacity,
    this.iconOnly,
    this.labelVisibility = ServerUiLabelVisibility.auto,
    this.text,
    this.position,
    this.focused,
    this.selected,
    this.scale,
    this.shadow,
    this.monochrome,
  });

  static const none = ServerUiComponentStyle();

  final Color? background;
  final Color? foreground;
  final Color? borderColor;
  final double? borderWidth;
  final double? radius;
  final EdgeInsets? padding;
  final double? height;
  final double? minWidth;
  final double? maxWidth;

  /// 0 to 1. For the info card, the fill's opacity.
  final double? opacity;
  final bool? iconOnly;
  final ServerUiLabelVisibility labelVisibility;

  /// Font size, weight and spacing, from `typography` (a token path or an
  /// inline `{size, weight}`) and `fontSize` / `fontWeight`.
  final ServerUiTextToken? text;

  /// For placed components (the info card): bottomStart, bottomCenter,
  /// bottomEnd.
  final String? position;

  /// How much the component grows (focused: about 1.05), 0.8 to 1.3.
  final double? scale;

  /// `shadow {blur, y, color}`: a soft shadow under the component.
  final BoxShadow? shadow;

  /// true: icons draw in the foreground colour, active ones too (no red
  /// heart).
  final bool? monochrome;

  /// Applied on top while focused (or hovered).
  final ServerUiComponentStyle? focused;

  /// Applied on top while selected (the active top bar entry).
  final ServerUiComponentStyle? selected;

  bool get isEmpty => this == none;

  /// Whether the label shows, given the stock answer and focus.
  bool showsLabel({required bool stock, required bool focused}) {
    if (iconOnly == true) return false;
    return switch (labelVisibility) {
      ServerUiLabelVisibility.auto => stock,
      ServerUiLabelVisibility.always => true,
      ServerUiLabelVisibility.never => false,
      ServerUiLabelVisibility.focused => focused,
    };
  }

  /// This style with the `selected` and then `focused` blocks laid on top.
  ServerUiComponentStyle forState({
    bool focused = false,
    bool selected = false,
  }) {
    var s = this;
    if (selected && this.selected != null) s = s._over(this.selected!);
    if (focused && this.focused != null) s = s._over(this.focused!);
    return s;
  }

  ServerUiComponentStyle _over(ServerUiComponentStyle o) =>
      ServerUiComponentStyle(
        background: o.background ?? background,
        foreground: o.foreground ?? foreground,
        borderColor: o.borderColor ?? borderColor,
        borderWidth: o.borderWidth ?? borderWidth,
        radius: o.radius ?? radius,
        padding: o.padding ?? padding,
        height: o.height ?? height,
        minWidth: o.minWidth ?? minWidth,
        maxWidth: o.maxWidth ?? maxWidth,
        opacity: o.opacity ?? opacity,
        iconOnly: o.iconOnly ?? iconOnly,
        labelVisibility: o.labelVisibility == ServerUiLabelVisibility.auto
            ? labelVisibility
            : o.labelVisibility,
        text: o.text ?? text,
        position: o.position ?? position,
        scale: o.scale ?? scale,
        shadow: o.shadow ?? shadow,
        monochrome: o.monochrome ?? monochrome,
      );

  ServerUiComponentStyle _withoutText() => ServerUiComponentStyle(
    background: background,
    foreground: foreground,
    borderColor: borderColor,
    borderWidth: borderWidth,
    radius: radius,
    padding: padding,
    height: height,
    minWidth: minWidth,
    maxWidth: maxWidth,
    opacity: opacity,
    iconOnly: iconOnly,
    labelVisibility: labelVisibility,
    position: position,
    scale: scale,
    shadow: shadow,
    monochrome: monochrome,
  );

  /// [base] with this style's text props.
  TextStyle? textStyle(TextStyle? base) {
    final t = text?.apply(base) ?? base;
    return foreground == null
        ? t
        : (t ?? const TextStyle()).copyWith(color: foreground);
  }

  /// The border, or null when the style sets neither colour nor width.
  Border? border({Color? stockColor, double? stockWidth}) {
    if (borderColor == null && borderWidth == null) return null;
    final color = borderColor ?? stockColor;
    final width = borderWidth ?? stockWidth ?? 1;
    if (color == null || width <= 0) return null;
    return Border.all(color: color, width: width);
  }

  /// Where a placed component sits, or null for stock.
  AlignmentGeometry? get alignment => switch (position) {
    'bottomStart' || 'start' => AlignmentDirectional.bottomStart,
    'bottomCenter' || 'center' => Alignment.bottomCenter,
    'bottomEnd' || 'end' => AlignmentDirectional.bottomEnd,
    _ => null,
  };

  @override
  bool operator ==(Object other) =>
      other is ServerUiComponentStyle &&
      other.background == background &&
      other.foreground == foreground &&
      other.borderColor == borderColor &&
      other.borderWidth == borderWidth &&
      other.radius == radius &&
      other.padding == padding &&
      other.height == height &&
      other.minWidth == minWidth &&
      other.maxWidth == maxWidth &&
      other.opacity == opacity &&
      other.iconOnly == iconOnly &&
      other.labelVisibility == labelVisibility &&
      other.text == text &&
      other.position == position &&
      other.focused == focused &&
      other.selected == selected &&
      other.scale == scale &&
      other.shadow == shadow &&
      other.monochrome == monochrome;

  @override
  int get hashCode => Object.hash(
    background,
    foreground,
    borderColor,
    borderWidth,
    radius,
    padding,
    height,
    minWidth,
    maxWidth,
    opacity,
    iconOnly,
    labelVisibility,
    text,
    position,
    focused,
    selected,
    Object.hash(scale, shadow, monochrome),
  );
}

/// Resolves component styles against the tokens. Pure: same theme and
/// arguments in, same style out.
@immutable
class ServerUiStyleResolver {
  const ServerUiStyleResolver({
    this.tokens = ServerUiTokens.none,
    this.components = const {},
  });

  static const none = ServerUiStyleResolver();

  final ServerUiTokens tokens;

  /// `theme.components` as sent, keyed `<component>` or
  /// `<component>.<variant>`.
  final Map<String, Map<String, Object?>> components;

  bool get isEmpty => tokens.isEmpty && components.isEmpty;

  factory ServerUiStyleResolver.fromTheme(Object? theme) {
    final raw = theme is Map ? theme['components'] : null;
    return ServerUiStyleResolver(
      tokens: ServerUiTokens.fromTheme(theme),
      components: {
        if (raw is Map)
          for (final e in raw.entries)
            if (e.value is Map)
              e.key.toString(): {
                for (final p in (e.value as Map).entries)
                  p.key.toString(): p.value,
              },
      },
    );
  }

  /// The style for [component] (`button`, `card`, `row`, `mediaBar`,
  /// `topBar`, ...) in [variant], with an instance's [instance] ref on top.
  /// The instance's own variant, when it names one, replaces [variant].
  ServerUiComponentStyle resolve(
    String component, {
    String? variant,
    ServerUiStyleRef? instance,
  }) {
    final v = instance?.variant ?? variant;
    final props = <String, Object?>{};
    void add(Map<String, Object?>? m) {
      if (m == null) return;
      for (final e in m.entries) {
        final old = props[e.key];
        // focused / selected blocks merge rather than replace.
        props[e.key] = old is Map && e.value is Map
            ? {...old, ...(e.value as Map)}
            : e.value;
      }
    }

    add(components[component]);
    if (v != null) {
      // `ghost`, or a full key like `button.ghost`.
      add(components['$component.$v'] ??
          (v.startsWith('$component.') ? components[v] : null));
    }
    add(instance?.overrides);
    return props.isEmpty ? ServerUiComponentStyle.none : _typed(props);
  }

  ServerUiComponentStyle _typed(Map<String, Object?> p, {int depth = 0}) {
    final border = p['border'];
    Color? borderColor = color(p['borderColor']);
    double? borderWidth = number(p['borderWidth'], 0, 16);
    if (border is Map) {
      borderColor ??= color(border['color']);
      borderWidth ??= number(border['width'], 0, 16);
    } else if (border != null) {
      borderColor ??= color(border);
      if (border == 'none') borderWidth = 0;
    }
    ServerUiComponentStyle? state(String key) {
      final m = p[key];
      if (m is! Map || depth > 0) return null;
      final s = _typed({
        for (final e in m.entries) e.key.toString(): e.value,
      }, depth: depth + 1);
      return s.isEmpty ? null : s;
    }

    final typo = p['typography'] ?? p['text'];
    final baseText = typo is String
        ? switch (tokens.lookup(typo)) {
            final ServerUiTextToken t => t,
            _ => tokens.text(typo),
          }
        : ServerUiTextToken.parse(typo);
    final size = serverUiFontSize(_ref(p['fontSize']));
    final weight = serverUiFontWeight(p['fontWeight']);
    final text = size == null && weight == null
        ? baseText
        : ServerUiTextToken(
            size: size ?? baseText?.size,
            weight: weight ?? baseText?.weight,
            letterSpacing: baseText?.letterSpacing,
          );
    final opacity = number(p['opacity'], 0, 1);
    final iconOnly = p['iconOnly'];
    final position = p['position'];
    return ServerUiComponentStyle(
      background: color(p['background']),
      foreground: color(p['foreground']),
      borderColor: borderColor,
      borderWidth: borderWidth,
      radius: number(p['radius'], 0, 999),
      padding: padding(p['padding']),
      height: number(p['height'], 0, 400),
      minWidth: number(p['minWidth'], 0, 4000),
      maxWidth: number(p['maxWidth'], 0, 4000),
      opacity: opacity,
      iconOnly: iconOnly is bool ? iconOnly : null,
      labelVisibility: switch (p['labelVisibility']) {
        'always' => ServerUiLabelVisibility.always,
        'focused' || 'focus' => ServerUiLabelVisibility.focused,
        'never' || 'hidden' => ServerUiLabelVisibility.never,
        _ => ServerUiLabelVisibility.auto,
      },
      text: text,
      position: position is String ? position : null,
      focused: state('focused'),
      selected: state('selected'),
      scale: number(p['scale'], 0.8, 1.3),
      shadow: shadow(p['shadow']),
      monochrome: p['monochrome'] is bool ? p['monochrome']! as bool : null,
    );
  }

  /// `{blur, y, color}` (or `opacity` for black), or null.
  BoxShadow? shadow(Object? v) {
    if (v is! Map) return null;
    final opacity = number(v['opacity'], 0, 1);
    final c =
        color(v['color']) ??
        (opacity == null ? null : Color.fromRGBO(0, 0, 0, opacity));
    if (c == null) return null;
    return BoxShadow(
      color: c,
      blurRadius: number(v['blur'], 0, 120) ?? 20,
      offset: Offset(0, number(v['y'], -60, 60) ?? 0),
    );
  }

  /// A token path is looked up; anything else is returned as is.
  Object? _ref(Object? v) =>
      v is String && !v.startsWith('#') ? (tokens.lookup(v) ?? v) : v;

  /// A colour literal or a token path (`colors.accent`).
  Color? color(Object? v) {
    final r = _ref(v);
    return r is Color ? r : serverUiParseColor(r);
  }

  /// A number or a token path (`radius.button`, `spacing.md`), in range.
  double? number(Object? v, double min, double max) {
    final r = _ref(v);
    return r is num && r >= min && r <= max ? r.toDouble() : null;
  }

  /// `12`, `"spacing.md"`, `[vertical, horizontal]`, or
  /// `{horizontal, vertical, top, bottom, start, end}`.
  EdgeInsets? padding(Object? v) {
    double? n(Object? x) => number(x, 0, 400);
    if (v is List && v.length == 2) {
      final vert = n(v[0]);
      final horiz = n(v[1]);
      return vert == null || horiz == null
          ? null
          : EdgeInsets.symmetric(vertical: vert, horizontal: horiz);
    }
    if (v is Map) {
      final h = n(v['horizontal']) ?? 0;
      final vert = n(v['vertical']) ?? 0;
      return EdgeInsets.fromLTRB(
        n(v['start']) ?? n(v['left']) ?? h,
        n(v['top']) ?? vert,
        n(v['end']) ?? n(v['right']) ?? h,
        n(v['bottom']) ?? vert,
      );
    }
    final all = n(v);
    return all == null ? null : EdgeInsets.all(all);
  }

  @override
  bool operator ==(Object other) =>
      other is ServerUiStyleResolver &&
      other.tokens == tokens &&
      _deepEq(other.components, components);

  @override
  int get hashCode => Object.hash(tokens, components.length);
}

bool _deepEq(Object? a, Object? b) {
  if (a is Map && b is Map) {
    return a.length == b.length &&
        a.entries.every(
          (e) => b.containsKey(e.key) && _deepEq(e.value, b[e.key]),
        );
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_deepEq(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

/// An instance's style for the subtree, so a stock widget deep inside it
/// (a detail action button, a top bar pill) draws that instance's look
/// without a new constructor parameter.
class ServerUiStyleScope extends InheritedWidget {
  const ServerUiStyleScope({
    super.key,
    required this.component,
    required this.style,
    required super.child,
  });

  /// `button`, `topBar`, ... The scope only answers for this component.
  final String component;
  final ServerUiStyleRef? style;

  static ServerUiStyleRef? of(BuildContext context, String component) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<ServerUiStyleScope>();
    return scope != null && scope.component == component ? scope.style : null;
  }

  @override
  bool updateShouldNotify(ServerUiStyleScope oldWidget) =>
      oldWidget.component != component ||
      oldWidget.style?.variant != style?.variant ||
      !_deepEq(oldWidget.style?.overrides, style?.overrides);
}

/// Carries the active resolver in [ThemeData], so a manifest theme change
/// rebuilds whatever read it, like any other theme change.
class ServerUiThemeExtension extends ThemeExtension<ServerUiThemeExtension> {
  const ServerUiThemeExtension(this.resolver);

  final ServerUiStyleResolver resolver;

  @override
  ServerUiThemeExtension copyWith({ServerUiStyleResolver? resolver}) =>
      ServerUiThemeExtension(resolver ?? this.resolver);

  @override
  ServerUiThemeExtension lerp(ServerUiThemeExtension? other, double t) =>
      t < 0.5 || other == null ? this : other;
}

/// The entry point widgets call: `ServerUiStyle.of(context).button('primary')`.
/// With no manifest theme every call returns [ServerUiComponentStyle.none],
/// so callers keep their stock look.
class ServerUiStyle {
  const ServerUiStyle._(this.resolver, this._context);

  final ServerUiStyleResolver resolver;
  final BuildContext? _context;

  /// The app-wide resolver, set by the server UI controller. Mirrors
  /// `MotionTokens.active`, for code with no theme in reach.
  static final ValueNotifier<ServerUiStyleResolver> active = ValueNotifier(
    ServerUiStyleResolver.none,
  );

  /// The theme's resolver (rebuilds on change), else [active].
  static ServerUiStyle of(BuildContext context) => ServerUiStyle._(
    Theme.of(context).extension<ServerUiThemeExtension>()?.resolver ??
        active.value,
    context,
  );

  /// Without a context, from [active]. No instance scopes.
  static ServerUiStyle get current => ServerUiStyle._(active.value, null);

  ServerUiTokens get tokens => resolver.tokens;
  bool get isEmpty => resolver.isEmpty;

  ServerUiComponentStyle component(
    String component, {
    String? variant,
    ServerUiStyleRef? instance,
  }) {
    if (resolver.isEmpty) return ServerUiComponentStyle.none;
    final scoped = _context == null
        ? null
        : ServerUiStyleScope.of(_context, component);
    return resolver.resolve(
      component,
      variant: variant,
      instance: instance ?? scoped,
    );
  }

  /// `button.primary`, `button.secondary`, `button.ghost`, ...
  ServerUiComponentStyle button(String variant, {ServerUiStyleRef? instance}) =>
      component('button', variant: variant, instance: instance);

  /// `card.poster`, `card.landscape`.
  ServerUiComponentStyle card(String variant, {ServerUiStyleRef? instance}) =>
      component('card', variant: variant, instance: instance);

  /// `row.title`, with `typography.rowTitle` under it.
  ServerUiComponentStyle rowTitle({ServerUiStyleRef? instance}) {
    final s = component('row', variant: 'title', instance: instance);
    final token = tokens.text('rowTitle');
    final styled = token == null || s.text != null
        ? s
        // The type scale's step, under anything row.title sets.
        : ServerUiComponentStyle(text: token)._over(s);
    // Home sizes its row headers for about 16 px titles; past 24 they spill.
    final size = styled.text?.size;
    if (size == null || size <= maxRowTitleSize) return styled;
    return ServerUiComponentStyle(
      text: ServerUiTextToken(
        size: maxRowTitleSize,
        weight: styled.text?.weight,
        letterSpacing: styled.text?.letterSpacing,
      ),
    )._over(styled._withoutText());
  }

  static const maxRowTitleSize = 24.0;

  /// `mediaBar.infoCard`, with the page's own `mediaBar.infoCard` on top.
  ServerUiComponentStyle mediaBarInfoCard({ServerUiStyleRef? page}) =>
      component('mediaBar', variant: 'infoCard', instance: page);
}

/// Places [child] by [style]'s `position` and `maxWidth` (the media bar's
/// info card). [child] itself when the style sets neither.
Widget serverUiPlace(ServerUiComponentStyle style, Widget child) {
  final align = style.alignment;
  final maxWidth = style.maxWidth;
  if (align == null && maxWidth == null) return child;
  return Align(
    alignment: align ?? AlignmentDirectional.bottomStart,
    child: maxWidth == null
        ? child
        : ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: child,
          ),
  );
}

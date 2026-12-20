// server-ui: how a focused card is lifted, as plain values under
// `theme.tokens.focus`:
//
//   "focus": {
//     "ring": "none",                       // or ringWidth / ringColor
//     "lift": {
//       "scale": 1.09,                      // 1.0 to 1.15
//       "shadow": {"blur": 30, "y": 16, "color": "#66000000"},
//       "sheen": 0.12                       // 0 to 0.5, a soft top light
//     }
//   }
//
// tvOS lifts the focused poster towards the viewer: it grows, casts a soft,
// large shadow and catches a little light, with no outline. Nothing here
// moves layout: the scale is a transform, the shadow and sheen are painted in
// the card's own repaint boundary and fade with the focus. Without a `lift`
// cards keep their stock focus (ring, theme glow).

import 'package:flutter/material.dart';

import 'server_ui_style.dart';
import 'server_ui_tokens.dart';

/// `focus.lift`. Every field is optional; a lift with none set is ignored.
@immutable
class ServerUiFocusLift {
  const ServerUiFocusLift({
    this.scale,
    this.shadowBlur = 0,
    this.shadowY = 0,
    this.shadowColor,
    this.sheen = 0,
  });

  final double? scale;
  final double shadowBlur;
  final double shadowY;
  final Color? shadowColor;

  /// Opacity of the light across the top of the artwork.
  final double sheen;

  bool get hasShadow => shadowColor != null && shadowBlur > 0;

  /// The shadow a focused card casts, or null.
  List<BoxShadow>? get shadows => hasShadow
      ? [
          BoxShadow(
            color: shadowColor!,
            blurRadius: shadowBlur,
            offset: Offset(0, shadowY),
          ),
        ]
      : null;

  static ServerUiFocusLift? parse(Object? raw) {
    if (raw is! Map) return null;
    double? n(Object? v, double min, double max) =>
        v is num && v >= min && v <= max ? v.toDouble() : null;
    final shadow = raw['shadow'];
    final s = shadow is Map ? shadow : const {};
    // `opacity` is shorthand for a black shadow.
    final opacity = n(s['opacity'], 0, 1);
    final color =
        serverUiParseColor(s['color']) ??
        (opacity == null ? null : Colors.black.withValues(alpha: opacity));
    final lift = ServerUiFocusLift(
      scale: n(raw['scale'], 1.0, 1.15),
      shadowBlur: n(s['blur'], 0, 120) ?? (color == null ? 0 : 30),
      shadowY: n(s['y'], -60, 60) ?? 0,
      shadowColor: color,
      sheen: n(raw['sheen'], 0, 0.5) ?? 0,
    );
    return lift.scale == null && !lift.hasShadow && lift.sheen == 0
        ? null
        : lift;
  }

  @override
  bool operator ==(Object other) =>
      other is ServerUiFocusLift &&
      other.scale == scale &&
      other.shadowBlur == shadowBlur &&
      other.shadowY == shadowY &&
      other.shadowColor == shadowColor &&
      other.sheen == sheen;

  @override
  int get hashCode =>
      Object.hash(scale, shadowBlur, shadowY, shadowColor, sheen);
}

/// The active theme's lift, or null for the stock focus.
ServerUiFocusLift? serverUiFocusLift() =>
    ServerUiStyle.active.value.tokens.focusLift;

/// Whether the active theme turned the focus ring off (`"ring": "none"` or
/// `"ringWidth": 0`).
bool serverUiFocusRingOff() => ServerUiStyle.active.value.tokens.focusRingOff;

/// The lift's shadow and sheen around a card's artwork, faded in with
/// [focused]. [child] is the artwork; [radius] its corners. Without a lift,
/// [child] as it is.
Widget serverUiFocusLiftLayers({
  required bool focused,
  required BorderRadius radius,
  required Duration duration,
  required Curve curve,
  required Widget child,
}) {
  final lift = serverUiFocusLift();
  if (lift == null || (!lift.hasShadow && lift.sheen == 0)) return child;
  return Stack(
    fit: StackFit.expand,
    clipBehavior: Clip.none,
    children: [
      if (lift.hasShadow)
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedOpacity(
              opacity: focused ? 1 : 0,
              duration: duration,
              curve: curve,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: radius,
                  boxShadow: lift.shadows,
                ),
              ),
            ),
          ),
        ),
      child,
      if (lift.sheen > 0)
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedOpacity(
              opacity: focused ? 1 : 0,
              duration: duration,
              curve: curve,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: radius,
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.center,
                    colors: [
                      Colors.white.withValues(alpha: lift.sheen),
                      Colors.white.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
    ],
  );
}

/// A card's title or subtitle under its artwork, shown as the theme's
/// `card.poster` / `card.landscape` `labelVisibility` says: `focused` fades
/// it in on focus only, `never` hides it. The room stays either way, so a
/// row never changes height or reflows when focus moves.
Widget serverUiCardLabel(
  BuildContext context, {
  required bool focused,
  required bool landscape,
  required Widget child,
}) {
  final style = ServerUiStyle.of(context)
      .card(landscape ? 'landscape' : 'poster');
  if (style.isEmpty ||
      style.labelVisibility == ServerUiLabelVisibility.auto ||
      style.labelVisibility == ServerUiLabelVisibility.always) {
    return child;
  }
  return AnimatedOpacity(
    opacity: style.showsLabel(stock: true, focused: focused) ? 1 : 0,
    duration: const Duration(milliseconds: 180),
    curve: Curves.easeOutCubic,
    child: child,
  );
}

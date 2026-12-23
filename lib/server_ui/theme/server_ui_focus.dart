// server-ui: how a focused card is lifted, as plain values under
// `theme.tokens.focus`:
//
//   "focus": {
//     "ring": "none",                       // or ringWidth / ringColor
//     "lift": {
//       "scale": 1.09,                      // 1.0 to 1.15
//       "shadow": {"blur": 30, "y": 16, "color": "#66000000"},
//       "sheen": 0.12,                      // 0 to 0.5, a soft top light
//       "ring": {"width": 2, "color": "#B3FFFFFF"}, // a thin edge, tight
//                                           // to the artwork and lifted with
//                                           // it: the focused card reads on
//                                           // dark artwork and a dark page
//       "glow": {"blur": 24, "color": "#40FFFFFF"}, // a soft light around it
//       "press": {"scale": 0.96, "brighten": 0.12}  // OK pressed: the card
//                                           // dips and brightens for a beat
//     }
//   }
//
// tvOS lifts the focused poster towards the viewer: it grows, casts a soft,
// large shadow and catches a little light, with no outline. Nothing here
// moves layout: the scale is a transform, the shadow and sheen are painted in
// the card's own repaint boundary and fade with the focus. Without a `lift`
// cards keep their stock focus (ring, theme glow).

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../layout/card_rules.dart';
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
    this.ringWidth = 0,
    this.ringColor,
    this.glowBlur = 0,
    this.glowColor,
    this.pressScale,
    this.pressBrighten = 0,
  });

  /// `press.scale`: the focused card's size while OK is held (0.85 to 1).
  final double? pressScale;

  /// `press.brighten`: white laid over it while pressed (0 to 0.4).
  final double pressBrighten;

  bool get hasPress => pressScale != null || pressBrighten > 0;

  final double? scale;
  final double shadowBlur;
  final double shadowY;
  final Color? shadowColor;

  /// Opacity of the light across the top of the artwork.
  final double sheen;

  /// A thin edge drawn on the artwork while focused (0: none).
  final double ringWidth;
  final Color? ringColor;

  /// A soft light around the focused card (blur 0: none).
  final double glowBlur;
  final Color? glowColor;

  bool get hasRing => ringWidth > 0 && ringColor != null;
  bool get hasGlow => glowBlur > 0 && glowColor != null;

  bool get hasShadow => shadowColor != null && shadowBlur > 0;

  /// The shadow a focused card casts, or null.
  List<BoxShadow>? get shadows => hasShadow || hasGlow
      ? [
          if (hasShadow)
            BoxShadow(
              color: shadowColor!,
              blurRadius: shadowBlur,
              offset: Offset(0, shadowY),
            ),
          if (hasGlow) BoxShadow(color: glowColor!, blurRadius: glowBlur),
        ]
      : null;

  static ServerUiFocusLift? parse(Object? raw) {
    if (raw is! Map) return null;
    double? n(Object? v, double min, double max) =>
        v is num && v >= min && v <= max ? v.toDouble() : null;
    final shadow = raw['shadow'];
    final s = shadow is Map ? shadow : const {};
    final ring = raw['ring'] is Map ? raw['ring'] as Map : const {};
    final glow = raw['glow'] is Map ? raw['glow'] as Map : const {};
    final press = raw['press'] is Map ? raw['press'] as Map : const {};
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
      ringWidth: n(ring['width'], 0, 6) ?? 0,
      ringColor: serverUiParseColor(ring['color']),
      glowBlur: n(glow['blur'], 0, 80) ?? 0,
      glowColor: serverUiParseColor(glow['color']),
      pressScale: n(press['scale'], 0.85, 1),
      pressBrighten: n(press['brighten'], 0, 0.4) ?? 0,
    );
    return lift.scale == null &&
            !lift.hasShadow &&
            lift.sheen == 0 &&
            !lift.hasRing &&
            !lift.hasGlow &&
            !lift.hasPress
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
      other.sheen == sheen &&
      other.ringWidth == ringWidth &&
      other.ringColor == ringColor &&
      other.glowBlur == glowBlur &&
      other.glowColor == glowColor &&
      other.pressScale == pressScale &&
      other.pressBrighten == pressBrighten;

  @override
  int get hashCode => Object.hash(
    scale,
    shadowBlur,
    shadowY,
    shadowColor,
    sheen,
    ringWidth,
    ringColor,
    glowBlur,
    glowColor,
    pressScale,
    pressBrighten,
  );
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
  if (lift == null ||
      (!lift.hasShadow && lift.sheen == 0 && !lift.hasRing && !lift.hasGlow)) {
    return child;
  }
  return Stack(
    fit: StackFit.expand,
    clipBehavior: Clip.none,
    children: [
      if (lift.hasShadow || lift.hasGlow)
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
      if (lift.hasRing)
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedOpacity(
              opacity: focused ? 1 : 0,
              duration: duration,
              curve: curve,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: radius,
                  border: Border.all(
                    color: lift.ringColor!,
                    width: lift.ringWidth,
                    strokeAlign: BorderSide.strokeAlignOutside,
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
///
/// With `focused` and the line's [text] and [style], the line is drawn by
/// this hook: it may run past the card's [width], up to [overhang] times it,
/// fading out at its end if it's longer still, the way tvOS shows a focused
/// title. It overhangs in paint only (an [OverflowBox]), so nothing in the
/// row lays out again. [drop] moves it down by as much as the focused
/// artwork grows past its bottom edge, so a centred lift never covers it,
/// over [dropDuration] (the card's own focus time, so they move as one).
Widget serverUiCardLabel(
  BuildContext context, {
  required bool focused,
  required bool landscape,
  required Widget child,
  String? itemType,
  String? text,
  TextStyle? style,
  double? width,
  double drop = 0,
  Duration dropDuration = const Duration(milliseconds: 180),
  double overhang = 1.6,
}) {
  final cardStyle = ServerUiStyle.of(context)
      .card(landscape ? 'landscape' : 'poster');
  // A card.rules entry for the item's type (home videos: always) wins.
  final visibility = switch (serverUiCardRuleFor(itemType)?.labelVisibility) {
    'always' => ServerUiLabelVisibility.always,
    'focused' => ServerUiLabelVisibility.focused,
    'never' => ServerUiLabelVisibility.never,
    _ => cardStyle.labelVisibility,
  };
  if (visibility == ServerUiLabelVisibility.auto) return child;
  const duration = Duration(milliseconds: 180);
  const curve = Curves.easeOutCubic;
  if (visibility == ServerUiLabelVisibility.always) {
    // Always there; it only steps down out of the lifted artwork's way.
    return TweenAnimationBuilder<double>(
      tween: Tween(end: focused ? drop : 0),
      duration: dropDuration,
      curve: curve,
      builder: (context, dy, child) =>
          Transform.translate(offset: Offset(0, dy), child: child),
      child: child,
    );
  }
  final shown = visibility == ServerUiLabelVisibility.focused && focused;
  Widget line = child;
  if (visibility == ServerUiLabelVisibility.focused &&
      text != null &&
      width != null &&
      width.isFinite) {
    line = _OverhangingLine(
      text: text,
      style: style,
      width: width,
      overhang: overhang,
    );
  }
  return TweenAnimationBuilder<double>(
    tween: Tween(end: shown ? drop : 0),
    duration: dropDuration,
    curve: curve,
    builder: (context, dy, child) => Transform.translate(
      offset: Offset(0, dy),
      child: child,
    ),
    child: AnimatedOpacity(
      opacity: shown ? 1 : 0,
      duration: duration,
      curve: curve,
      child: line,
    ),
  );
}

/// One line of text starting at the card's leading edge, allowed past the
/// card up to `width * overhang`, faded at its end when even that is short.
class _OverhangingLine extends StatelessWidget {
  const _OverhangingLine({
    required this.text,
    required this.style,
    required this.width,
    required this.overhang,
  });

  final String text;
  final TextStyle? style;
  final double width;
  final double overhang;

  @override
  Widget build(BuildContext context) {
    final max = width * overhang;
    final painter = TextPainter(
      text: TextSpan(text: text, style: DefaultTextStyle.of(context).style.merge(style)),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final fits = painter.width <= max;
    painter.dispose();
    Widget label = Text(
      text,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.clip,
      style: style,
    );
    if (!fits) {
      label = ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (bounds) => LinearGradient(
          begin: AlignmentDirectional.centerStart,
          end: AlignmentDirectional.centerEnd,
          colors: const [Colors.white, Colors.white, Colors.transparent],
          stops: const [0, 0.82, 1],
        ).createShader(bounds, textDirection: Directionality.of(context)),
        child: SizedBox(width: max, child: label),
      );
    }
    return OverflowBox(
      alignment: AlignmentDirectional.centerStart,
      minWidth: 0,
      maxWidth: max,
      child: Align(alignment: AlignmentDirectional.centerStart, child: label),
    );
  }
}


/// The lift's press: while OK (Select, Enter, gamepad A) is down on the
/// focused card ([active]), [child] (the artwork) dips to `press.scale` and
/// brightens by `press.brighten`, then springs back. It only listens to the
/// keyboard: the key still reaches the card. Without a press, [child] as it
/// is.
class ServerUiPress extends StatefulWidget {
  const ServerUiPress({
    super.key,
    required this.active,
    required this.radius,
    required this.child,
  });

  final bool active;
  final BorderRadius radius;
  final Widget child;

  @override
  State<ServerUiPress> createState() => _ServerUiPressState();
}

class _ServerUiPressState extends State<ServerUiPress> {
  bool _down = false;
  bool _listening = false;

  static bool _isOk(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.select ||
      key == LogicalKeyboardKey.enter ||
      key == LogicalKeyboardKey.numpadEnter ||
      key == LogicalKeyboardKey.gameButtonA;

  bool _onKey(KeyEvent event) {
    if (!_isOk(event.logicalKey)) return false;
    final down = widget.active && event is! KeyUpEvent;
    if (down != _down && mounted) setState(() => _down = down);
    return false;
  }

  void _listen(bool on) {
    if (on == _listening) return;
    _listening = on;
    if (on) {
      HardwareKeyboard.instance.addHandler(_onKey);
    } else {
      HardwareKeyboard.instance.removeHandler(_onKey);
      _down = false;
    }
  }

  @override
  void dispose() {
    _listen(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lift = serverUiFocusLift();
    final on = widget.active && lift != null && lift.hasPress;
    _listen(on);
    if (lift == null || !lift.hasPress) return widget.child;
    final down = on && _down;
    const duration = Duration(milliseconds: 90);
    return AnimatedScale(
      scale: down ? lift.pressScale ?? 1 : 1,
      duration: duration,
      curve: Curves.easeOut,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          widget.child,
          if (lift.pressBrighten > 0)
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: down ? 1 : 0,
                  duration: duration,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: widget.radius,
                      color: Colors.white.withValues(
                        alpha: lift.pressBrighten,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

import 'package:flutter/widgets.dart';

/// How the media bar moves from one slide to the next.
enum MediaBarTransition {
  /// Every per-slide block fades in place over [MotionTokens.standard],
  /// anchored so nothing shifts while two slides overlap.
  crossfade,

  /// Upstream Moonfin's own switchers, untouched. `slide` in a server theme.
  stock,
}

/// One immutable motion spec for the whole app: durations, the easing curve,
/// the focus lift and the media bar transition.
///
/// Every curve is overshoot-free on purpose. Overshoot (easeOutBack, elastic,
/// bounce) reads as a wobble on a TV across a room, so a server theme can't
/// ask for one: an unknown or overshooting curve name falls back to the
/// default.
///
/// A server theme overrides it with
/// `{"motion": {"durationMs": 250, "curve": "easeOutCubic",
/// "focusScale": 1.06, "mediaBarTransition": "crossfade"}}`. Anything absent
/// or out of range keeps its default.
@immutable
class MotionTokens {
  const MotionTokens({
    this.fast = const Duration(milliseconds: 150),
    this.standard = const Duration(milliseconds: 250),
    this.slow = const Duration(milliseconds: 400),
    this.curve = Curves.easeOutCubic,
    this.inOutCurve = Curves.easeInOutCubic,
    this.focusScale = 1.06,
    this.mediaBarTransition = MediaBarTransition.crossfade,
    this.scroll,
  });

  static const defaults = MotionTokens();

  /// Small state changes: focus, press, colour.
  final Duration fast;

  /// Things that move or change size: labels, slide content.
  final Duration standard;

  /// Large surfaces: backdrops, page-wide fades.
  final Duration slow;

  /// Entrances and one-way moves.
  final Curve curve;

  /// Moves that start and stop on screen, like a scroll.
  final Curve inOutCurve;

  /// How much a focused card grows on a TV. A theme's own card focus scale
  /// still wins over this.
  final double focusScale;

  final MediaBarTransition mediaBarTransition;

  /// How long a D-pad move scrolls the rows (`scrollMs`). Null keeps the
  /// user's Navigation Animation Speed.
  final Duration? scroll;

  bool get crossfadesMediaBar =>
      mediaBarTransition == MediaBarTransition.crossfade;

  /// Allowed curve names. No overshoot, by design.
  static const Map<String, Curve> curves = {
    'linear': Curves.linear,
    'ease': Curves.ease,
    'easeOut': Curves.easeOut,
    'easeInOut': Curves.easeInOut,
    'decelerate': Curves.decelerate,
    'fastOutSlowIn': Curves.fastOutSlowIn,
    'easeOutSine': Curves.easeOutSine,
    'easeOutQuad': Curves.easeOutQuad,
    'easeOutCubic': Curves.easeOutCubic,
    'easeOutQuart': Curves.easeOutQuart,
    'easeOutQuint': Curves.easeOutQuint,
    'easeOutExpo': Curves.easeOutExpo,
    'easeInOutCubic': Curves.easeInOutCubic,
    'easeInOutQuart': Curves.easeInOutQuart,
  };

  static const _minFocusScale = 1.0;
  static const _maxFocusScale = 1.15;
  static const _maxDurationMs = 2000;

  /// Reads a theme's `motion` object. Null, a non-map, or any bad field
  /// gives the defaults for that field.
  factory MotionTokens.fromJson(Object? json) {
    if (json is! Map) return defaults;
    var tokens = defaults;

    final ms = json['durationMs'];
    if (ms is num && ms >= 0 && ms <= _maxDurationMs) {
      // One number sets the scale; fast and slow keep their ratio to it.
      final standard = ms.round();
      tokens = tokens._copy(
        fast: Duration(milliseconds: (standard * 0.6).round()),
        standard: Duration(milliseconds: standard),
        slow: Duration(milliseconds: (standard * 1.6).round()),
      );
    }

    final curve = curves[json['curve']];
    if (curve != null) tokens = tokens._copy(curve: curve);

    final scrollMs = json['scrollMs'];
    if (scrollMs is num && scrollMs >= 0 && scrollMs <= _maxDurationMs) {
      tokens = tokens._copy(scroll: Duration(milliseconds: scrollMs.round()));
    }

    final scale = json['focusScale'];
    if (scale is num && scale >= _minFocusScale && scale <= _maxFocusScale) {
      tokens = tokens._copy(focusScale: scale.toDouble());
    }

    final transition = switch (json['mediaBarTransition']) {
      'crossfade' || 'fade' => MediaBarTransition.crossfade,
      'slide' || 'stock' => MediaBarTransition.stock,
      _ => null,
    };
    if (transition != null) {
      tokens = tokens._copy(mediaBarTransition: transition);
    }
    return tokens;
  }

  /// Reads the `motion` object out of a whole server theme.
  factory MotionTokens.fromTheme(Object? theme) =>
      MotionTokens.fromJson(theme is Map ? theme['motion'] : null);

  MotionTokens _copy({
    Duration? fast,
    Duration? standard,
    Duration? slow,
    Curve? curve,
    double? focusScale,
    MediaBarTransition? mediaBarTransition,
    Duration? scroll,
  }) => MotionTokens(
    fast: fast ?? this.fast,
    standard: standard ?? this.standard,
    slow: slow ?? this.slow,
    curve: curve ?? this.curve,
    inOutCurve: inOutCurve,
    focusScale: focusScale ?? this.focusScale,
    mediaBarTransition: mediaBarTransition ?? this.mediaBarTransition,
    scroll: scroll ?? this.scroll,
  );

  /// The app-wide spec, set once a server theme loads. Mirrors
  /// `ThemeRegistry.active`, for the static getters that have no context.
  static final ValueNotifier<MotionTokens> active = ValueNotifier(defaults);

  static MotionTokens get current => active.value;

  /// The nearest [MotionScope]'s spec, else [current]. Rebuilds with the
  /// scope. Call from build.
  static MotionTokens of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MotionScope>()?.tokens ??
      current;

  /// Like [of] without a dependency, for callbacks outside build.
  static MotionTokens read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<MotionScope>()?.tokens ?? current;

  @override
  bool operator ==(Object other) =>
      other is MotionTokens &&
      other.fast == fast &&
      other.standard == standard &&
      other.slow == slow &&
      other.curve == curve &&
      other.inOutCurve == inOutCurve &&
      other.focusScale == focusScale &&
      other.mediaBarTransition == mediaBarTransition &&
      other.scroll == scroll;

  @override
  int get hashCode => Object.hash(
    fast,
    standard,
    slow,
    curve,
    inOutCurve,
    focusScale,
    mediaBarTransition,
    scroll,
  );
}

/// Hands a [MotionTokens] to the subtree under it.
class MotionScope extends InheritedWidget {
  const MotionScope({super.key, required this.tokens, required super.child});

  final MotionTokens tokens;

  /// A scope that follows [MotionTokens.active], so a server theme that sets
  /// it rebuilds everything that reads motion.
  static Widget root({required Widget child}) =>
      ValueListenableBuilder<MotionTokens>(
        valueListenable: MotionTokens.active,
        builder: (context, tokens, child) =>
            MotionScope(tokens: tokens, child: child!),
        child: child,
      );

  @override
  bool updateShouldNotify(MotionScope oldWidget) => oldWidget.tokens != tokens;
}

import 'package:flutter/widgets.dart';

import 'motion_tokens.dart';

/// Reveals [child] by fading it in while its width opens from the start
/// edge, and hides it the same way in reverse. Replaces a label that pops in
/// at full width (and gets ellipsized while its box catches up) with one that
/// grows and shrinks smoothly, with no overshoot.
class MotionLabelReveal extends StatelessWidget {
  const MotionLabelReveal({
    super.key,
    required this.visible,
    required this.child,
  });

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final motion = MotionTokens.of(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: visible ? 1.0 : 0.0),
      duration: motion.standard,
      curve: motion.curve,
      child: child,
      // In the tree from the frame it's asked for, gone once fully closed.
      builder: (context, t, child) => t == 0 && !visible
          ? const SizedBox.shrink()
          : ClipRect(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                widthFactor: t,
                child: Opacity(opacity: t, child: child),
              ),
            ),
    );
  }
}

/// An [AnimatedSwitcher.layoutBuilder] that pins the outgoing and incoming
/// children to [alignment] instead of centering them on each other, so two
/// blocks of different heights crossfade in place rather than jumping.
AnimatedSwitcherLayoutBuilder motionAnchoredLayout(
  AlignmentGeometry alignment,
) =>
    (current, previous) =>
        Stack(alignment: alignment, children: [...previous, ?current]);

/// [children] behind one [MotionLabelReveal], spread into a [Row] in place of
/// an `if (visible) ...[children]` that would pop them in and out.
///
/// [flexible] wraps it in a [Flexible], for a row with a bounded width whose
/// label ellipsizes. Leave it off in a row that can be unbounded, such as one
/// in a horizontal scroll view.
List<Widget> motionRevealed(
  bool visible,
  List<Widget> children, {
  bool flexible = true,
}) {
  final reveal = MotionLabelReveal(
    visible: visible,
    child: Row(mainAxisSize: MainAxisSize.min, children: children),
  );
  return [flexible ? Flexible(child: reveal) : reveal];
}

/// The media bar's per-slide [AnimatedSwitcher].
///
/// With [MediaBarTransition.crossfade] the outgoing and incoming blocks fade
/// over [MotionTokens.standard] on the token curve, pinned to [alignment] so
/// a taller or shorter block doesn't jump the other one mid-fade. With
/// [MediaBarTransition.stock] it's exactly upstream's switcher: [duration],
/// linear, centered.
Widget motionSlideSwitcher(
  BuildContext context, {
  required AlignmentGeometry alignment,
  required Duration duration,
  required Widget child,
}) {
  final motion = MotionTokens.of(context);
  if (!motion.crossfadesMediaBar) {
    return AnimatedSwitcher(duration: duration, child: child);
  }
  return AnimatedSwitcher(
    duration: motion.standard,
    switchInCurve: motion.curve,
    switchOutCurve: motion.curve,
    layoutBuilder: motionAnchoredLayout(alignment),
    child: child,
  );
}

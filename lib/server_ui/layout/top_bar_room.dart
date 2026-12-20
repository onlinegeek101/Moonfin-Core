// server-ui: the room the top bar keeps for its clock.
//
// The centered top bar pads its entries by the width of whatever sits at
// either end. The clock's share was a flat 96, less than a TV clock at its
// size takes ("12:59 PM" in 22 px medium is about 105), so a full bar ran
// under the clock and its last entry was cut ("Setti…"). This measures the
// widest time the clock can show in its own style.

import 'package:flutter/widgets.dart';

/// Width of the clock's widest time in [style], plus a little air.
double serverUiClockRoom(
  BuildContext context,
  TextStyle style, {
  required bool use24Hour,
}) {
  final painter = TextPainter(
    text: TextSpan(
      text: use24Hour ? '00:00' : '00:00 PM',
      // In the clock's own font: a bare style measures in a wider fallback.
      style: DefaultTextStyle.of(context).style.merge(style),
    ),
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width + 8;
}

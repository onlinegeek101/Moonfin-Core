// server-ui: the banner's scrim, as plain values on
// `theme.components.mediaBar`:
//
//   "mediaBar": {"scrim": {"bottom": 0.9, "start": 0.55}}
//
// `bottom` darkens the lower part of the backdrop into the page background,
// so the banner runs into the rows with no edge; `start` darkens its leading
// side behind the title and overview, so text reads on any picture without a
// card. Both fade out with the backdrop at the banner's foot, so it ends on
// whatever the page draws behind it. `vignette` darkens the corners a little, which steadies a small or
// soft picture (a home video's frame) at full bleed. Each is the scrim's
// strongest opacity (0 to 1). The colour is the
// page background (`colors.background` after the user's OLED Mode). Left out, no scrim (stock).

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'package:moonfin_design/moonfin_design.dart';

import '../theme/server_ui_style.dart';

/// The scrim over the banner's backdrop, or null.
Widget? serverUiMediaBarScrim() {
  final resolver = ServerUiStyle.active.value;
  final scrim = resolver.components['mediaBar']?['scrim'];
  if (scrim is! Map) return null;
  double n(Object? v) => v is num ? v.toDouble().clamp(0.0, 1.0) : 0.0;
  final bottom = n(scrim['bottom']);
  final start = n(scrim['start']);
  final vignette = n(scrim['vignette']);
  if (bottom == 0 && start == 0 && vignette == 0) return null;
  // The page's own background (the theme's, after OLED Mode and the like),
  // so the banner runs into the rows with no step.
  final color = AppColorScheme.background;
  Widget layer(
    AlignmentGeometry begin,
    AlignmentGeometry end,
    double a,
    List<double> stops,
  ) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: begin,
        end: end,
        stops: stops,
        colors: [
          color.withValues(alpha: a),
          color.withValues(alpha: a * 0.6),
          color.withValues(alpha: 0),
        ],
      ),
    ),
  );
  // Its own layer: the gradients are painted once and reused while the
  // slides crossfade or zoom under them.
  return Positioned.fill(
    child: IgnorePointer(
      child: RepaintBoundary(
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (vignette > 0) serverUiVignette(vignette),
            if (start > 0)
              layer(
                AlignmentDirectional.centerStart,
                AlignmentDirectional.centerEnd,
                start,
                const [0, 0.35, 0.7],
              ),
            if (bottom > 0)
              layer(Alignment.bottomCenter, Alignment.topCenter, bottom, const [
                0,
                0.3,
                0.65,
              ]),
          ],
        ),
      ),
    ),
  );
}

/// A soft darkening towards the corners, at most [strength] (0 to 1).
Widget serverUiVignette(double strength) => DecoratedBox(
  decoration: BoxDecoration(
    gradient: RadialGradient(
      radius: 1.05,
      colors: [
        const Color(0x00000000),
        Color.fromRGBO(0, 0, 0, strength * 0.5),
        Color.fromRGBO(0, 0, 0, strength),
      ],
      stops: const [0.55, 0.85, 1],
    ),
  ),
);

/// `mediaBar.arrows: false`: no previous / next arrows on the banner (tvOS;
/// the remote's Left and Right page it). Absent: stock.
bool serverUiMediaBarArrows() =>
    ServerUiStyle.active.value.components['mediaBar']?['arrows'] != false;

/// `mediaBar.dots: "plain"`: small dots straight on the art, no pill behind
/// them. Absent: stock.
bool serverUiMediaBarPlainDots() =>
    ServerUiStyle.active.value.components['mediaBar']?['dots'] == 'plain';

/// The gap under the media bar's info card on a phone. The slide dots sit
/// 8 above the card's bottom and are 22 tall, so a theme's card with little
/// padding of its own (text straight on the art) is lifted until its text
/// ends 8 above them. Stock, with no [padding] from the theme, keeps
/// [stock].
double serverUiInfoCardClearsDots(EdgeInsets? padding, double stock) {
  if (padding == null) return stock;
  const dotsTop = 8 + 22 + 8;
  return math.max(stock, dotsTop - padding.bottom);
}

/// `mediaBar.ratings.inline: true`: each rating on one line, its source's
/// name after the score, instead of the name in small type under it.
/// Absent: stock.
bool serverUiMediaBarInlineRatings() {
  final ratings = ServerUiStyle.active.value.components['mediaBar']?['ratings'];
  return ratings is Map && ratings['inline'] == true;
}

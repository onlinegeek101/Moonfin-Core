// server-ui: the banner's scrim, as plain values on
// `theme.components.mediaBar`:
//
//   "mediaBar": {"scrim": {"bottom": 0.9, "start": 0.55}}
//
// `bottom` darkens the lower part of the backdrop into the page background,
// so the banner runs into the rows with no edge; `start` darkens its leading
// side behind the title and overview, so text reads on any picture without a
// card. Each is the scrim's strongest opacity (0 to 1). The colour is the
// page background (`colors.background` after the user's OLED Mode). Left out, no scrim (stock).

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
  if (bottom == 0 && start == 0) return null;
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
  return Positioned.fill(
    child: IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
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
  );
}

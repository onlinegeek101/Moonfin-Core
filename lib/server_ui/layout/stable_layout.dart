// server-ui: layout that doesn't move once painted. Home's hooks call these so
// a row that is still loading takes the room, title position and card
// geometry its loaded self will have, and only its content fades in.

import 'package:flutter/widgets.dart';

import '../../data/models/home_row.dart';
import '../../util/game_library.dart';

/// Whether [row] draws as a media row (posters or thumbs) once loaded. Such
/// a row shows Home's skeleton cards while loading, sized like the loaded
/// row, instead of the generic spinner row, which has another title inset,
/// height and no cards.
bool serverUiLoadsAsMediaRow(HomeRow row) =>
    row.rowType != HomeRowType.watchParties &&
    row.rowType != HomeRowType.liveTv &&
    row.rowType != HomeRowType.libraryTilesSmall &&
    !isGameHomeRow(row);

/// Fades in a card that waited its turn to build behind an empty slot of its
/// own width, so a row filling in over a few frames shows each card arriving
/// instead of popping. Only plays on the first build.
Widget serverUiFadeInDeferred(Widget child) => TweenAnimationBuilder<double>(
  tween: Tween(begin: 0, end: 1),
  duration: const Duration(milliseconds: 180),
  curve: Curves.easeOutCubic,
  builder: (context, t, child) => Opacity(opacity: t, child: child),
  child: child,
);

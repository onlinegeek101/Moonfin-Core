// server-ui: which badges a card draws over its artwork, as plain values on
// `theme.components.card` (or `card.poster` / `card.landscape`, which win):
//
//   "card": {
//     "badges": {
//       "favorite": false,      // the heart; true or absent: stock
//       "watched": "focused",   // "corner" (stock: always, in the corner),
//                               // "focused" (a small check that fades in on
//                               // the focused card only), or false (never)
//       "progress": true        // the resume bar; false hides it
//     }
//   }
//
// tvOS shows no favourite heart on a poster, no watched tick at rest, and
// keeps the resume bar. Absent, every badge draws as stock.

import 'package:flutter/material.dart';

import '../theme/server_ui_style.dart';

/// How a card shows that it's been watched.
enum ServerUiWatchedBadge {
  /// The stock badge (tick or unplayed count), always, in the corner.
  corner,

  /// A small, quiet check on the focused card only.
  focused,

  /// None.
  hidden,
}

/// `components.card.badges`, resolved for one card shape.
@immutable
class ServerUiCardBadges {
  const ServerUiCardBadges({
    this.favorite = true,
    this.watched = ServerUiWatchedBadge.corner,
    this.progress = true,
  });

  final bool favorite;
  final ServerUiWatchedBadge watched;
  final bool progress;

  static const stock = ServerUiCardBadges();

  /// From a `badges` map; anything missing or malformed keeps stock.
  static ServerUiCardBadges parse(Map<Object?, Object?> raw) {
    final w = raw['watched'];
    return ServerUiCardBadges(
      favorite: raw['favorite'] is bool ? raw['favorite']! as bool : true,
      watched: switch (w) {
        false || 'none' || 'never' => ServerUiWatchedBadge.hidden,
        'focused' => ServerUiWatchedBadge.focused,
        _ => ServerUiWatchedBadge.corner,
      },
      progress: raw['progress'] is bool ? raw['progress']! as bool : true,
    );
  }
}

/// The active theme's card badges for a [landscape] or poster card:
/// `card.badges` with `card.landscape.badges` / `card.poster.badges` on top.
ServerUiCardBadges serverUiCardBadges({required bool landscape}) {
  final components = ServerUiStyle.active.value.components;
  final base = components['card']?['badges'];
  final own =
      components[landscape ? 'card.landscape' : 'card.poster']?['badges'];
  if (base is! Map && own is! Map) return ServerUiCardBadges.stock;
  return ServerUiCardBadges.parse({
    if (base is Map) ...base,
    if (own is Map) ...own,
  });
}

/// The `focused` watched check: a small white tick on a dark disc that
/// fades in with focus. Drawn in place of the stock badge.
Widget serverUiFocusedWatchedCheck({
  required bool focused,
  required Duration duration,
  required Curve curve,
  double size = 20,
}) => IgnorePointer(
  child: AnimatedOpacity(
    opacity: focused ? 1 : 0,
    duration: duration,
    curve: curve,
    child: Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        color: Color(0x73000000),
        shape: BoxShape.circle,
      ),
      child: Icon(
        Icons.check_rounded,
        size: size * 0.7,
        color: const Color(0xE6FFFFFF),
      ),
    ),
  ),
);

/// `card.fadeInMs`: how long a card's artwork fades in when it arrives (0
/// to 600). Absent: it appears at once (stock).
Duration serverUiCardFadeIn() {
  final ms = ServerUiStyle.active.value.components['card']?['fadeInMs'];
  return ms is num && ms > 0 && ms <= 600
      ? Duration(milliseconds: ms.round())
      : Duration.zero;
}

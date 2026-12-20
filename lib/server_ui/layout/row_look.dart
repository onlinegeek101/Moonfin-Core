// server-ui: the server's say over how Home rows behave on focus, as plain
// values on `theme.components.row`:
//
//   "row": {"focusWiden": false, "focusDetails": false}
//
// `focusWiden: false` keeps every card at its own shape when focused (the
// card lifts in place, nothing beside it moves), which is the tvOS row.
// `focusDetails: false` drops the focused item's details from the rows (the
// panel under a row, the text under a widened card, the band at the top).
// Left out, the user's Home Rows setting decides, as stock.

import '../../data/models/home_row.dart';
import '../../preference/preference_constants.dart' show ImageType;
import '../../ui/screens/home/home_row_look.dart';
import '../theme/server_ui_focus.dart';
import '../theme/server_ui_style.dart';

/// [look] with the active theme's `row` values applied.
HomeRowLook serverUiRowLook(HomeRowLook look) {
  final row = ServerUiStyle.active.value.components['row'];
  if (row == null) return look;
  final widen = row['focusWiden'];
  final details = row['focusDetails'];
  if (widen is! bool && details is! bool) return look;
  final cards = widen == false && look.cards == HomeRowCards.modern
      ? HomeRowCards.classic
      : look.cards;
  return HomeRowLook(
    // Classic cards keep Classic's spacing, which leaves room for the lift.
    modernSpacing: cards == HomeRowCards.classic ? false : look.modernSpacing,
    cards: cards,
    details: details == false ? HomeRowDetails.off : look.details,
  );
}

/// The artwork a Classic row of [row]'s kind draws, from the theme's
/// `row.<kind>` (`row.resume`, `row.nextUp`, `row.latestMedia`, …) as a plain
/// shape: `"cardAspect": 1.78` draws wide thumbnails, `0.67` posters. Else
/// [stock].
ImageType serverUiRowImageType(HomeRow row, ImageType stock) {
  final style =
      ServerUiStyle.active.value.components['row.${row.rowType.name}'];
  final aspect = style?['cardAspect'];
  if (aspect is! num || aspect <= 0) return stock;
  return aspect > 1.2 ? ImageType.thumb : ImageType.poster;
}

/// Whether a focused card grows from its centre: a theme with a
/// `tokens.focus.lift` lifts cards in place, the tvOS way, rather than
/// growing them from their bottom edge.
bool serverUiLiftsFromCentre() => serverUiFocusLift()?.scale != null;

/// How much of a row's [headroom] (the room a focused card grows into)
/// goes above its cards. Stock cards grow down, so it all goes under them;
/// a centred lift overflows both edges equally. Constant whether a card is
/// focused or not, so the row never moves.
double serverUiLiftAbove(double headroom) =>
    serverUiLiftsFromCentre() ? headroom / 2 : 0;

// server-ui: the manifest's navigation on the phone bottom bar. The stock bar
// is driven by an enum of tabs, so rather than widen that enum this maps the
// manifest entries onto the bar's own cell views and keeps the stock "You"
// cell (which holds settings and the hub) at the end.

import 'package:flutter/widgets.dart';

import '../ui/widgets/adaptive/sf_symbol.dart';
import '../ui/widgets/bottom_nav/bottom_nav_tab.dart';
import 'layout/nav_placement.dart';
import 'server_ui_top_bar.dart';

/// What the bottom bar draws and how a tap is routed.
class ServerUiBottomBar {
  const ServerUiBottomBar({
    required this.views,
    required this.active,
    required this.stockIndexFor,
  });

  final List<BottomNavItemView> views;
  final int? active;

  /// For a tapped cell: the stock item index to hand to the bar's own tap
  /// handler, or null when the manifest entry already ran.
  final int? Function(int index) stockIndexFor;
}

/// The phone bar holds about this many cells before they get cramped.
const _maxEntries = 4;

/// The bar for the active manifest, or the stock one unchanged. [youIndex]
/// is the stock "You" cell's index; [withoutSearch] is for the Split style,
/// which has its own Search button.
ServerUiBottomBar serverUiBottomBar(
  BuildContext context,
  ServerUiNavHost host, {
  required List<BottomNavItemView> views,
  required int? active,
  required int youIndex,
  required bool hubOpen,
  bool withoutSearch = false,
}) {
  final buttons = serverUiNavButtons(context, host)
      ?.where(
        (b) =>
            !b.isSettings &&
            !(withoutSearch && b.item.action.target == 'search'),
      )
      .take(serverUiBottomBarTabs(_maxEntries))
      .toList();
  if (buttons == null || buttons.isEmpty || youIndex < 0) {
    return ServerUiBottomBar(views: views, active: active, stockIndexFor: (i) => i);
  }
  final you = views[youIndex];
  final selected = buttons.indexWhere((b) => b.selected);
  return ServerUiBottomBar(
    views: [
      for (final (i, b) in buttons.indexed)
        BottomNavItemView(
          id: 'server_ui_${b.id}',
          label: b.label,
          slot: i,
          icon: (active, size, color) =>
              AdaptiveIcon(b.icon, size: size, color: color),
        ),
      BottomNavItemView(
        id: you.id,
        label: you.label,
        slot: buttons.length,
        icon: you.icon,
        badge: you.badge,
      ),
    ],
    active: hubOpen ? buttons.length : (selected < 0 ? null : selected),
    stockIndexFor: (i) {
      if (i >= buttons.length) return youIndex;
      buttons[i].onPressed();
      return null;
    },
  );
}

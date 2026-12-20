// server-ui: the manifest's top bar, built from the stock toolbar button so
// it looks, focuses and animates exactly like the stock entries. The toolbar
// passes its own layout helpers in; this file only decides what to show.

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../ui/navigation/destinations.dart';
import '../ui/navigation/home_refresh_bus.dart';
import '../ui/widgets/expandable_icon_button.dart';
import 'server_ui_controller.dart';
import 'server_ui_manifest.dart';

/// Icon names a manifest can use. Unknown names fall back to a dot.
const Map<String, IconData> serverUiIcons = {
  'home': Icons.home_rounded,
  'search': Icons.search_rounded,
  'settings': Icons.settings_rounded,
  'movie': Icons.movie_rounded,
  'movies': Icons.movie_rounded,
  'tv': Icons.tv_rounded,
  'shows': Icons.tv_rounded,
  'video': Icons.video_library_rounded,
  'homeVideos': Icons.video_camera_back_rounded,
  'collections': Icons.collections_bookmark_rounded,
  'favorite': Icons.favorite_rounded,
  'star': Icons.star_rounded,
  'liveTv': Icons.live_tv_rounded,
  'music': Icons.music_note_rounded,
  'book': Icons.menu_book_rounded,
  'kids': Icons.child_care_rounded,
  'calendar': Icons.calendar_month_rounded,
  'explore': Icons.explore_rounded,
  'trending': Icons.trending_up_rounded,
  'streaming': Icons.cast_rounded,
  'games': Icons.sports_esports_rounded,
};

IconData serverUiIcon(String? name) =>
    serverUiIcons[name] ?? Icons.circle_outlined;

/// What the toolbar lends the manifest buttons.
class ServerUiTopBarHost {
  const ServerUiTopBarHost({
    required this.activeRoute,
    required this.forceExpanded,
    required this.nextColor,
    required this.wrap,
    required this.gap,
    required this.homeFocus,
    required this.openSettings,
    required this.openLibrary,
    required this.isLibraryActive,
  });

  final String? activeRoute;
  final bool forceExpanded;
  final Color? Function() nextColor;
  final Widget Function(double order, Widget child) wrap;
  final Widget Function() gap;

  /// The stock Home button's focus node, which the toolbar's focus handling
  /// relies on. Goes to the entry for the start page.
  final FocusNode homeFocus;
  final VoidCallback openSettings;
  final void Function(String libraryId) openLibrary;
  final bool Function(String libraryId) isLibraryActive;
}

/// Whether the manifest drives the top bar right now.
bool serverUiOwnsTopBar() =>
    ServerUiController.instance.manifest?.topBar.isNotEmpty ?? false;

/// Whether the manifest's top bar has its own Settings entry, in which case
/// the toolbar's trailing Settings button is left out.
bool serverUiTopBarHasSettings() =>
    ServerUiController.instance.manifest?.topBar.any(
      (i) => i.action.isNavigate && i.action.target == 'settings',
    ) ??
    false;

/// The manifest's entries as toolbar buttons, in list order, or null when the
/// manifest doesn't drive the top bar (stock entries are shown instead).
List<Widget>? serverUiTopBarButtons(
  BuildContext context,
  ServerUiTopBarHost host,
) {
  final controller = ServerUiController.instance;
  final manifest = controller.manifest;
  if (manifest == null || manifest.topBar.isEmpty) return null;
  final startId = manifest.startPage?.id;
  final focusItem = manifest.topBar
      .where(
        (i) =>
            i.action.target == 'page' &&
            (i.action.id == startId || startId == null),
      )
      .firstOrNull;
  final buttons = <Widget>[];
  var order = 1.0;
  for (final item in manifest.topBar) {
    if (!_supported(item.action)) continue;
    if (buttons.isNotEmpty) buttons.add(host.gap());
    buttons.add(
      host.wrap(
        order++,
        ExpandableIconButton(
          key: ValueKey('server_ui_${item.id}'),
          forceExpanded: host.forceExpanded,
          icon: serverUiIcon(item.icon),
          label: item.label,
          baseColor: host.nextColor(),
          selected: _isSelected(item.action, host, controller),
          focusNode: identical(item, focusItem) ? host.homeFocus : null,
          onPressed: () => runServerUiAction(context, item.action, host),
        ),
      ),
    );
  }
  return buttons.isEmpty ? null : buttons;
}

bool _supported(ServerUiAction a) =>
    (a.isLaunch && a.url != null) ||
    (a.isNavigate &&
        ServerUiCapabilities.navigateTargets.contains(a.target) &&
        (a.target == 'search' || a.target == 'settings' || a.id != null));

bool _isSelected(
  ServerUiAction a,
  ServerUiTopBarHost host,
  ServerUiController controller,
) {
  if (!a.isNavigate) return false;
  return switch (a.target) {
    'page' =>
      host.activeRoute == Destinations.home &&
          controller.activePage?.id == a.id,
    'search' => host.activeRoute == Destinations.search,
    'library' => host.isLibraryActive(a.id!),
    _ => false,
  };
}

/// Runs a top bar action. Declarative in, one navigation out.
void runServerUiAction(
  BuildContext context,
  ServerUiAction a,
  ServerUiTopBarHost host,
) {
  if (a.isLaunch) {
    final url = a.url;
    if (url != null) {
      // TODO(server-ui): `package` targeting needs an Android intent; slice 2.
      launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    }
    return;
  }
  final controller = ServerUiController.instance;
  switch (a.target) {
    case 'page':
      final id = a.id!;
      if (host.activeRoute == Destinations.home &&
          controller.activePage?.id == id) {
        // Same as pressing the stock Home button on Home.
        homeRefreshBus.request(newMediaBar: true);
        return;
      }
      context.go(controller.pageRoute(id));
    case 'search':
      if (host.activeRoute == Destinations.search) return;
      context.navigateTopLevel(Destinations.search);
    case 'settings':
      host.openSettings();
    case 'library':
      host.openLibrary(a.id!);
    case 'item':
      context.navigateTopLevel(Destinations.item(a.id!));
  }
}

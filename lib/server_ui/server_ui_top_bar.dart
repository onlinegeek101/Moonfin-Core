// server-ui: the manifest's navigation entries, resolved once and drawn by
// each surface (top toolbar, classic sidebar, Reel/Mosaic) with its own stock
// widget, so they look, focus and animate like the stock entries. This file
// only decides what to show and what pressing it does.

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../ui/navigation/destinations.dart';
import '../ui/navigation/home_refresh_bus.dart';
import '../ui/widgets/expandable_icon_button.dart';
import 'actions/detail_rules.dart' show ServerUiLaunch;
import 'actions/server_ui_apps.dart';
import 'server_ui_controller.dart';
import 'server_ui_manifest.dart';
import 'theme/server_ui_style.dart';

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
  'play': Icons.play_arrow_rounded,
  'launch': Icons.open_in_new_rounded,
  'open': Icons.open_in_new_rounded,
  'info': Icons.info_outline_rounded,
  'send': Icons.send_rounded,
  'download': Icons.download_rounded,
  'refresh': Icons.refresh_rounded,
  'add': Icons.add_rounded,
};

IconData serverUiIcon(String? name) =>
    serverUiIcons[name] ?? Icons.circle_outlined;

/// What a navigation surface lends the manifest entries.
class ServerUiNavHost {
  const ServerUiNavHost({
    required this.activeRoute,
    required this.openSettings,
    required this.openLibrary,
    required this.isLibraryActive,
    this.beforeNavigate,
  });

  final String? activeRoute;
  final VoidCallback openSettings;
  final void Function(String libraryId) openLibrary;
  final bool Function(String libraryId) isLibraryActive;

  /// Runs before any navigation, e.g. to collapse a sidebar.
  final VoidCallback? beforeNavigate;
}

/// One manifest entry, resolved for drawing.
class ServerUiNavButton {
  const ServerUiNavButton({
    required this.item,
    required this.icon,
    required this.selected,
    required this.isStart,
    required this.onPressed,
  });

  final ServerUiNavItem item;
  final IconData icon;
  final bool selected;

  /// The entry for the start page, which takes the stock Home focus node.
  final bool isStart;
  final VoidCallback onPressed;

  String get id => item.id;
  String get label => item.label;
  bool get isSettings =>
      item.action.isNavigate && item.action.target == 'settings';
}

bool _hasTarget(String target) =>
    ServerUiController.instance.manifest?.topBar.any(
      (i) => i.action.isNavigate && i.action.target == target,
    ) ??
    false;

/// Whether the manifest's top bar has its own Settings entry, in which case
/// the toolbar's trailing Settings button is left out.
bool serverUiTopBarHasSettings() => _hasTarget('settings');

/// Whether the manifest's top bar has its own Search entry, in which case
/// Tabline's trailing Search is left out.
bool serverUiTopBarHasSearch() => _hasTarget('search');

/// The manifest's entries in list order, or null when the manifest doesn't
/// drive navigation (stock entries show instead). Entries this client can't
/// run are skipped.
List<ServerUiNavButton>? serverUiNavButtons(
  BuildContext context,
  ServerUiNavHost host,
) {
  final controller = ServerUiController.instance;
  final manifest = controller.manifest;
  if (manifest == null || manifest.topBar.isEmpty) return null;
  final startId = manifest.startPage?.id;
  final start = manifest.topBar
      .where(
        (i) =>
            i.action.target == 'page' &&
            (startId == null || i.action.id == startId),
      )
      .firstOrNull;
  final buttons = [
    for (final item in manifest.topBar)
      if (_supported(item.action))
        ServerUiNavButton(
          item: item,
          icon: serverUiIcon(item.icon),
          selected: _isSelected(item.action, host, controller),
          isStart: identical(item, start),
          onPressed: () => runServerUiAction(context, item.action, host),
        ),
  ];
  return buttons.isEmpty ? null : buttons;
}

/// The manifest's entries as top toolbar buttons. [wrap] and [gap] are the
/// toolbar's own layout helpers; [homeFocus] is its Home focus node.
List<Widget>? serverUiTopBarButtons(
  BuildContext context,
  ServerUiNavHost host, {
  required bool forceExpanded,
  required Color? Function() nextColor,
  required Widget Function(double order, Widget child) wrap,
  required Widget Function() gap,
  required FocusNode homeFocus,
}) {
  final buttons = serverUiNavButtons(context, host);
  if (buttons == null) return null;
  var order = 1.0;
  return [
    for (final (i, b) in buttons.indexed) ...[
      if (i > 0) gap(),
      wrap(
        order++,
        // The entry's own `style`, read by the button's top bar look.
        ServerUiStyleScope(
          component: 'topBar',
          style: b.item.style,
          child: _RevealWhenSelected(
            selected: b.selected,
            child: ExpandableIconButton(
              key: ValueKey('server_ui_${b.id}'),
              forceExpanded: forceExpanded,
              icon: b.icon,
              label: b.label,
              baseColor: nextColor(),
              selected: b.selected,
              focusNode: b.isStart ? homeFocus : null,
              onPressed: b.onPressed,
            ),
          ),
        ),
      ),
    ],
  ];
}

/// Scrolls the selected entry into view in a bar wider than the screen, so
/// the page you are on is never one of the tabs past the edge.
class _RevealWhenSelected extends StatefulWidget {
  const _RevealWhenSelected({required this.selected, required this.child});

  final bool selected;
  final Widget child;

  @override
  State<_RevealWhenSelected> createState() => _RevealWhenSelectedState();
}

class _RevealWhenSelectedState extends State<_RevealWhenSelected> {
  @override
  void initState() {
    super.initState();
    if (widget.selected) _reveal(Duration.zero);
  }

  @override
  void didUpdateWidget(_RevealWhenSelected old) {
    super.didUpdateWidget(old);
    if (widget.selected && !old.selected) {
      _reveal(const Duration(milliseconds: 250));
    }
  }

  void _reveal(Duration duration) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || Scrollable.maybeOf(context) == null) return;
      Scrollable.ensureVisible(
        context,
        alignment: 0.5,
        duration: duration,
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Sidebar entries: the manifest's, minus Settings, which every sidebar
/// keeps as its own last entry. [build] makes one with the sidebar's widget.
List<T>? serverUiSidebarItems<T>(
  BuildContext context,
  ServerUiNavHost host,
  T Function(ServerUiNavButton button) build,
) => serverUiNavButtons(
  context,
  host,
)?.where((b) => !b.isSettings).map(build).toList();

/// Swaps the stock Reel/Mosaic entries from Home through the libraries for
/// the manifest's, keeping the profile first and Downloads, Friends,
/// Messages and Settings after.
List<T> serverUiStyleEntries<T>(
  BuildContext context,
  ServerUiNavHost host,
  List<T> stock, {
  required String Function(T entry) idOf,
  required T Function(ServerUiNavButton button) build,
}) {
  final items = serverUiSidebarItems(context, host, build);
  if (items == null) return stock;
  const kept = {'downloads', 'friends', 'messages', 'settings'};
  return [
    ...stock.where((e) => idOf(e) == 'profile'),
    ...items,
    ...stock.where((e) => kept.contains(idOf(e))),
  ];
}

bool _supported(ServerUiAction a) =>
    (a.isLaunch && (a.url != null || a.package != null)) ||
    (a.isNavigate &&
        ServerUiCapabilities.navigateTargets.contains(a.target) &&
        (a.target == 'search' || a.target == 'settings' || a.id != null));

bool _isSelected(
  ServerUiAction a,
  ServerUiNavHost host,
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

/// Runs a navigation action. Declarative in, one navigation out.
void runServerUiAction(
  BuildContext context,
  ServerUiAction a,
  ServerUiNavHost host,
) {
  if (a.isLaunch) {
    final url = a.url;
    final package = a.package;
    if (package != null) {
      // Into that app when it handles the link, else the browser.
      serverUiLaunchIntent(
        ServerUiLaunch(
          action: 'android.intent.action.VIEW',
          data: url,
          package: package,
        ),
      ).then((ok) {
        if (!ok && url != null) {
          launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
        }
      });
    } else if (url != null) {
      launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    }
    return;
  }
  final controller = ServerUiController.instance;
  if (a.target != 'settings') host.beforeNavigate?.call();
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

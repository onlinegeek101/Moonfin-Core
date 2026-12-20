// server-ui: the read-only entry points upstream files call through their
// one-line `// server-ui:` hooks. Each returns null (or '') when no manifest
// is active, so the caller falls through to stock behaviour. They never
// create the controller, so code that also runs in tests stays inert.

import '../preference/home_section_config.dart';
import 'server_ui_controller.dart';

/// Home's rows for the active page, or null for the user's own.
List<HomeSectionConfig>? serverUiHomeSections(String serverId) =>
    ServerUiController.maybe?.homeSections(serverId);

/// Appended to Home's row cache key so each page caches its own rows and a
/// switch between pages paints the cached rows at once.
String serverUiHomeCacheKey() {
  final page = ServerUiController.maybe?.activePage;
  return page == null ? '' : '|ui:${page.id}';
}

/// false hides the media bar on the active page; null follows the user.
bool? serverUiHeroEnabled() => ServerUiController.maybe?.heroEnabled;

/// The media bar's share of the screen height on the active page.
double? serverUiHeroHeightFraction() =>
    ServerUiController.maybe?.heroHeightFraction;

/// Whether the first row peeks over the media bar on the active page.
bool? serverUiHeroPeek() => ServerUiController.maybe?.heroPeek;

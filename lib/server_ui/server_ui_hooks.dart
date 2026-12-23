// server-ui: the read-only entry points upstream files call through their
// one-line `// server-ui:` hooks. Each returns null (or '') when no manifest
// is active, so the caller falls through to stock behaviour. They never
// create the controller, so code that also runs in tests stays inert.

import '../preference/home_section_config.dart';
import 'server_ui_manifest.dart';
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

/// True once after Home switched to another page, so the next row load
/// paints that page's cached rows straight away.
bool serverUiTakePageSwitch() =>
    ServerUiController.maybe?.takePageSwitch() ?? false;

/// The active page's `mediaBar.infoCard` look, or null.
ServerUiStyleRef? serverUiInfoCardRef() =>
    ServerUiController.maybe?.activePage?.mediaBar.infoCard;

/// false hides the media bar on the active page; null follows the user.
bool? serverUiHeroEnabled() => ServerUiController.maybe?.heroEnabled;

/// The media bar's share of the screen height on the active page.
double? serverUiHeroHeightFraction() =>
    ServerUiController.maybe?.heroHeightFraction;

/// Whether the first row peeks over the media bar on the active page.
bool? serverUiHeroPeek() => ServerUiController.maybe?.heroPeek;

// ---- media bar content (media_bar_repository.dart) -------------------------

ServerUiMediaBar? _barContent() {
  final bar = ServerUiController.maybe?.activePage?.mediaBar;
  return bar != null && bar.hasContent ? bar : null;
}

/// The page's banner libraries, or null for the user's picks. An empty list
/// means every library that can hold the page's item types.
List<String>? serverUiBarLibraryIds() => _barContent()?.libraryIds;

List<String>? serverUiBarCollectionIds() => _barContent()?.collectionIds;

/// The page's banner item types (e.g. ["Video"] for home videos).
List<String>? serverUiBarItemTypes() {
  final types = _barContent()?.itemTypes;
  return types == null || types.isEmpty ? null : types;
}

/// Library collection types the page's item types live in.
List<String>? serverUiBarCollectionTypes() {
  final types = _barContent()?.collectionTypes;
  return types == null || types.isEmpty ? null : types;
}

/// A page that picks its own banner titles leaves the outside lists out.
List<String>? serverUiBarExternalLists() =>
    _barContent() == null ? null : const <String>[];

bool get _barAllowsVideo =>
    _barContent()?.itemTypes.contains('Video') ?? false;

/// Home videos rarely have backdrops, so their own image stands in.
String serverUiBarImageTypes(String stock) =>
    _barAllowsVideo ? '$stock,Primary' : stock;

/// Whether [item] can show in the banner on its primary image alone.
bool serverUiBarUsesPrimaryArt(Map<String, dynamic> item) =>
    _barAllowsVideo &&
    item['Type'] == 'Video' &&
    (item['ImageTags'] as Map?)?['Primary'] != null;

/// The primary image URL for such an item, built by [url] from its tag.
String? serverUiBarPrimaryArt(
  Map<String, dynamic> item,
  String Function(String tag) url,
) => serverUiBarUsesPrimaryArt(item)
    ? url((item['ImageTags'] as Map)['Primary'] as String)
    : null;

/// The words the banner shows as genres: [genres], or for a home video
/// (a `Video` with none, as they come) its first three tags (Birthday,
/// Holiday, ...).
List<String> serverUiBarGenres(Map<String, dynamic> item, List<String> genres) {
  if (genres.isNotEmpty || item['Type'] != 'Video') return genres;
  return [
    for (final tag in (item['Tags'] as List?) ?? const [])
      if (tag is String) tag,
  ].take(3).toList();
}

/// Appended to the banner's cache key, so each page keeps its own slides.
String serverUiBarCacheKey() {
  final bar = _barContent();
  return bar == null ? '' : 'ui:${bar.contentKey}';
}

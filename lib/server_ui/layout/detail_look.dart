// server-ui: how the TV details page (Frost, the TV default) is laid out, as
// plain style values on `theme.components.detail`:
//
//   "detail": {
//     "backdrop": {"fullBleed": true, "scrim": {"bottom": 0.95, "start": 0.85}},
//     "frame": {"background": "transparent", "radius": 0},
//     "title": {"logo": true, "logoHeight": 150, "logoWidth": 560, "size": 72},
//     "ratings": {"inline": true},
//     "buttons": {"align": "start", "background": "transparent", "max": 2,
//                 "more": "sheet"},
//     "tabs": {"align": "start", "background": "transparent"},
//     "style": "frost"
//   }
//
// - `style`: pins the TV details layout to one of the app's detail styles by
//   its name (`frost`, `premiere`, `stage`, `classic`, `modern`, ...),
//   whatever the user picked in settings. Phones keep the user's. Left out (or a name this build
//   doesn't know), the user's own style draws the page.
// - `backdrop.fullBleed`: the item's art sharp and edge to edge behind the
//   whole screen (top bar included) instead of blurred behind a framed card.
//   `scrim.bottom` / `scrim.start` fade it into the page background at the
//   foot and the leading edge (0 to 1, the strongest opacity), so the text
//   reads on any picture.
// - `frame`: the card the page's content sits in. `background` (a colour or
//   token, `transparent` for none) and `radius`. Set, it replaces the glass
//   card; a transparent frame leaves the content straight on the backdrop.
// - `title`: `logo: true` draws the item's logo where it has one (at most
//   `logoHeight` by `logoWidth`); `size` the text title's size.
// - `ratings.inline`: the ratings as one row of badges under the metadata,
//   not centred columns between rules.
// - `buttons` / `tabs`: where the action row and the tab bar sit (`start`
//   under the text, or `center`) and their platter (`transparent` for none).
//   `buttons.max` keeps that many buttons beside the primary one and puts
//   the rest behind "..."; `buttons.more: "sheet"` opens them as a centred
//   action sheet over the blurred page.
//
// Lengths are on Frost's stage (1280 wide). Left out, Frost draws as stock.

import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../data/models/aggregated_item.dart';
import '../../preference/detail_section_layout.dart';
import '../../preference/preference_constants.dart' show DetailScreenStyle;
import '../../util/platform_detection.dart';
import '../../ui/screens/detail/detail_logo.dart';
import '../../ui/widgets/logo_view.dart';
import '../../ui/widgets/offline_aware_image.dart';
import '../detail/detail_content_loader.dart';
import '../detail/detail_content_scope.dart';
import '../theme/server_ui_style.dart';
import 'card_rules.dart';
import 'media_bar_scrim.dart' show serverUiVignette;

/// Where a bar sits and what it sits on.
@immutable
class ServerUiDetailBar {
  const ServerUiDetailBar({
    this.start = false,
    this.background,
    this.max,
    this.sheet = false,
  });

  /// `buttons.max`: how many buttons sit beside the primary one; the rest go
  /// behind "...". Null: the user's setting.
  final int? max;

  /// `buttons.more: "sheet"`: "..." opens a centred action sheet over the
  /// blurred page instead of the More Actions card.
  final bool sheet;

  /// Under the text, from its leading edge, rather than centred.
  final bool start;

  /// The bar's platter; transparent for none, null for stock glass.
  final Color? background;

  static ServerUiDetailBar? parse(Object? raw, ServerUiStyleResolver resolver) {
    if (raw is! Map) return null;
    final max = raw['max'];
    return ServerUiDetailBar(
      start: raw['align'] == 'start',
      background: resolver.color(raw['background']),
      max: max is num && max >= 0 && max <= 8 ? max.toInt() : null,
      sheet: raw['more'] == 'sheet',
    );
  }
}

/// `components.detail`, resolved. Every part is optional.
@immutable
class ServerUiDetailLook {
  const ServerUiDetailLook({
    this.fullBleed = false,
    this.scrimBottom = 0,
    this.scrimStart = 0,
    this.vignette = 0,
    this.frameBackground,
    this.frameRadius,
    this.hasFrame = false,
    this.logo = false,
    this.logoHeight = 150,
    this.logoWidth = 560,
    this.titleSize,
    this.dateFor = const {},
    this.inlineRatings = false,
    this.buttons,
    this.tabs,
    this.topBar = true,
    this.style,
  });

  /// `detail.style`: the detail style that draws every details page, by
  /// name; null leaves the user's.
  final String? style;

  final bool fullBleed;
  final double scrimBottom;
  final double scrimStart;

  /// `backdrop.scrim.vignette`: corners darkened by up to this (0 to 1).
  final double vignette;
  final bool hasFrame;
  final Color? frameBackground;
  final double? frameRadius;
  final bool logo;
  final double logoHeight;
  final double logoWidth;
  final double? titleSize;

  /// Item types whose full date (premiere date) shows under the title, e.g.
  /// `Video` for home videos, whose day matters more than their year.
  final Set<String> dateFor;
  final bool inlineRatings;
  final ServerUiDetailBar? buttons;
  final ServerUiDetailBar? tabs;

  /// `detail.topBar: false`: no top bar over the details (tvOS); Back
  /// returns. Absent: shown (stock).
  final bool topBar;

  static const stock = ServerUiDetailLook();

  static ServerUiDetailLook parse(
    Map<String, Object?>? raw,
    ServerUiStyleResolver resolver,
  ) {
    if (raw == null) return stock;
    double? n(Object? v, double min, double max) =>
        v is num ? v.toDouble().clamp(min, max) : null;
    Map<Object?, Object?> m(Object? v) => v is Map ? v : const {};
    final backdrop = m(raw['backdrop']);
    final scrim = m(backdrop['scrim']);
    final frame = raw['frame'];
    final title = m(raw['title']);
    return ServerUiDetailLook(
      fullBleed: backdrop['fullBleed'] == true,
      scrimBottom: n(scrim['bottom'], 0, 1) ?? 0,
      scrimStart: n(scrim['start'], 0, 1) ?? 0,
      vignette: n(scrim['vignette'], 0, 1) ?? 0,
      hasFrame: frame is Map,
      frameBackground: frame is Map ? resolver.color(frame['background']) : null,
      frameRadius: frame is Map ? n(frame['radius'], 0, 120) : null,
      logo: title['logo'] == true,
      logoHeight: n(title['logoHeight'], 40, 300) ?? 150,
      logoWidth: n(title['logoWidth'], 120, 900) ?? 560,
      titleSize: n(title['size'], 24, 120),
      dateFor: {
        if (title['dateFor'] case final List types)
          for (final t in types)
            if (t is String) t,
      },
      inlineRatings: m(raw['ratings'])['inline'] == true,
      buttons: ServerUiDetailBar.parse(raw['buttons'], resolver),
      tabs: ServerUiDetailBar.parse(raw['tabs'], resolver),
      topBar: raw['topBar'] != false,
      style: raw['style'] is String ? raw['style'] as String : null,
    );
  }
}

/// The detail style the theme pins on TV (`detail.style`), or null: the
/// user's.
DetailScreenStyle? serverUiPinnedDetailStyle() => PlatformDetection.isTV
    ? DetailScreenStyle.values.asNameMap()[serverUiDetailLook().style]
    : null;

/// Whether the top bar shows over a details page (`detail.topBar`).
bool serverUiDetailShowsTopBar() => serverUiDetailLook().topBar;

/// The active theme's details look.
ServerUiDetailLook serverUiDetailLook() {
  final resolver = ServerUiStyle.active.value;
  return ServerUiDetailLook.parse(resolver.components['detail'], resolver);
}

/// The full-bleed backdrop: the page colour, [art] over all of it, and the
/// look's scrims fading it into the page at the foot and leading edge.
Widget serverUiDetailBackdrop(ServerUiDetailLook look, {required Widget art}) {
  final color = AppColorScheme.background;
  Widget fade(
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
          color.withValues(alpha: a * 0.55),
          color.withValues(alpha: 0),
        ],
      ),
    ),
  );
  return Stack(
    fit: StackFit.expand,
    children: [
      ColoredBox(color: color),
      art,
      if (look.vignette > 0) serverUiVignette(look.vignette),
      if (look.scrimStart > 0)
        fade(
          AlignmentDirectional.centerStart,
          AlignmentDirectional.centerEnd,
          look.scrimStart,
          const [0, 0.38, 0.72],
        ),
      if (look.scrimBottom > 0)
        fade(Alignment.bottomCenter, Alignment.topCenter, look.scrimBottom, const [
          0,
          0.32,
          0.62,
        ]),
    ],
  );
}

/// The look's frame around [child], in place of the stock glass card.
Widget serverUiDetailFrame(ServerUiDetailLook look, {required Widget child}) {
  final radius = BorderRadius.circular(look.frameRadius ?? 0);
  final background = look.frameBackground;
  final framed = background == null || background.a == 0
      ? child
      : DecoratedBox(
          decoration: BoxDecoration(color: background, borderRadius: radius),
          child: child,
        );
  return radius == BorderRadius.zero
      ? framed
      : ClipRRect(borderRadius: radius, child: framed);
}

/// A bar ([child]: the buttons or the tabs) on the look's platter, or
/// [stock] (Frost's glass) when the look leaves it alone.
Widget serverUiDetailBarPlatter(
  ServerUiDetailBar? bar, {
  required Widget child,
  required Widget Function(Widget child) stock,
}) {
  final background = bar?.background;
  if (bar == null || background == null) return stock(child);
  if (background.a == 0) return child;
  return DecoratedBox(
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(999),
    ),
    child: child,
  );
}

/// The page's content window: in the look's frame when it sets one, else in
/// [glass] (Frost's glass card).
Widget serverUiDetailWindow(
  ServerUiDetailLook look, {
  required Widget Function(Widget child) glass,
  required Widget child,
}) => look.hasFrame ? serverUiDetailFrame(look, child: child) : glass(child);

/// The details title: the item's logo when the look asks for it and the item
/// has one (in a box of the logo's full height, so the page doesn't move
/// when it loads), else [text].
/// The heading for [item]: where the page prints its date under the title,
/// the card rule's `titleAfter` drops the date the name starts with
/// ("May 9, 1997 - TJ's 7th birthday" reads "TJ's 7th birthday").
String serverUiDetailHeading(
  ServerUiDetailLook look,
  AggregatedItem item,
  String stock,
) => look.dateFor.contains(item.type) && item.premiereDate != null
    ? serverUiTrimTitle(serverUiCardRuleForItem(item)?.titleAfter, stock)
    : stock;

Widget serverUiDetailTitle(
  ServerUiDetailLook look, {
  required AggregatedItem item,
  required DetailSectionVisibility sections,
  required String Function(String id, String tag) logoUrl,
  required Widget text,
  TextStyle? dateStyle,
  String? locale,
}) {
  final date = item.premiereDate;
  final title = look.dateFor.contains(item.type) && date != null
      ? Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            text,
            const SizedBox(height: 6),
            Text(DateFormat.yMMMMEEEEd(locale).format(date), style: dateStyle),
          ],
        )
      : text;
  if (!look.logo) return title;
  final logo = detailLogoRef(item, sections);
  if (logo == null) return title;
  return SizedBox(
    height: look.logoHeight,
    width: look.logoWidth,
    child: Align(
      alignment: AlignmentDirectional.bottomStart,
      child: LogoView(
        imageUrl: logoUrl(logo.id, logo.tag),
        maxHeight: look.logoHeight,
        maxWidth: look.logoWidth,
      ),
    ),
  );
}

/// The server's item rows for the page in [context] (`detailContent` row
/// sections that came back with items), in the plan's order. A tabbed page
/// (Frost) shows them as a tab of its own.
List<ServerUiDetailItemsBlock> serverUiDetailRows(BuildContext context) {
  final content = serverUiDetailContentOf(context);
  if (content == null) return const [];
  return [
    for (final block in content.blocks)
      if (block is ServerUiDetailItemsBlock && block.items.isNotEmpty) block,
  ];
}

/// The tile shape for a server row's [items]: wide when they are all video
/// frames (home videos have no posters), else a poster.
double serverUiDetailRowAspect(List<AggregatedItem> items) =>
    items.isNotEmpty && items.every((i) => i.type == 'Video') ? 16 / 9 : 2 / 3;

/// An item's own image as a full-bleed backdrop when it has no backdrop:
/// cover fit, decoded once at the screen's width with smooth filtering. A
/// home video's frame shows as it is; a poster ([blur]) is blurred and
/// dimmed into a wash of its colours rather than a huge crop of its middle.
Widget serverUiFrameArt(String url, {bool blur = false}) {
  final image = OfflineAwareImage(
    imageUrl: url,
    fit: BoxFit.cover,
    alignment: Alignment.center,
    filterQuality: FilterQuality.medium,
    memCacheWidth: blur ? 480 : 1920,
    priority: ImageFetchPriority.high,
    errorWidget: (_, _, _) => const SizedBox.shrink(),
  );
  if (!blur) return image;
  return RepaintBoundary(
    child: ImageFiltered(
      imageFilter: ui.ImageFilter.blur(
        sigmaX: 36,
        sigmaY: 36,
        tileMode: TileMode.clamp,
      ),
      child: ColorFiltered(
        colorFilter: const ColorFilter.mode(Color(0x66000000), BlendMode.srcATop),
        child: image,
      ),
    ),
  );
}

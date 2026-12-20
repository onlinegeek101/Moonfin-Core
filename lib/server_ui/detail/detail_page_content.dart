// server-ui: the manifest's detail content (server sections, hides, order)
// on the styles that share the DetailPage sections (Premiere and Stage), so
// a rule applies whichever of them the user picked. Classic and Frost lay
// the content out themselves. Without a matching rule the page is stock.

import 'package:flutter/material.dart';

import 'package:server_core/server_core.dart' show ImageApi;

import '../../data/models/aggregated_item.dart';
import '../../preference/user_preferences.dart';

import '../../ui/screens/detail/detail_layout_metrics.dart'
    show detailRowHeadingGap;
import '../../ui/screens/detail/detail_page.dart';
import '../../ui/screens/detail/item_detail_screen.dart'
    show DetailSimilarRow;
import '../../ui/widgets/horizontal_scroll_section.dart';
import '../layout/detail_look.dart'
    show serverUiDetailRowAspect, serverUiFrameArt;
import 'detail_content_loader.dart';
import 'detail_content_rules.dart';
import 'detail_content_scope.dart';
import 'detail_content_views.dart';

/// The stock id of a DetailPage section, from its focus node's label
/// (`detail-<id>`). Null for one this mapping doesn't know, which stays where
/// the style put it.
String? serverUiDetailPageStockId(FocusNode? node) {
  final label = node?.debugLabel;
  if (label == null || !label.startsWith('detail-')) return null;
  final id = label.substring('detail-'.length);
  if (id.startsWith('serverUi-')) return id.substring('serverUi-'.length);
  if (id.startsWith('collection-')) return 'collections';
  if (id.startsWith('seerr')) return 'seerr';
  return switch (id) {
    'episodes' => 'moreEpisodes',
    'seasons' => 'seasons',
    'facts' => 'metadata',
    'cast' || 'chapters' || 'extras' || 'similar' || 'reviews' => id,
    _ => null,
  };
}

extension ServerUiDetailPageContent<T extends StatefulWidget> on DetailPage<T> {
  /// [stock] with the server's sections added (each through the style's
  /// [frame]), its hides taken out and its order applied. [stock] as is when
  /// no rule fits the item.
  List<DetailPageSection> serverUiPageSections(
    List<DetailPageSection> stock, {
    DetailPageSection Function(DetailPageSection section)? frame,
  }) {
    final content = serverUiDetailContentOf(context);
    if (content == null || content.plan.isEmpty) return stock;
    return serverUiArrangeSections(
      stock: stock,
      idOf: (section) => serverUiDetailPageStockId(section.node),
      server: [
        for (final block in content.blocks)
          if (_serverSection(block) case final section?)
            (block.id, frame == null ? section : frame(section)),
      ],
      plan: content.plan,
    );
  }

  DetailPageSection? _serverSection(ServerUiDetailBlock block) {
    final node = pageNode('serverUi-${block.id}');
    KeyEventResult up() {
      moveUp(node);
      return KeyEventResult.handled;
    }

    KeyEventResult down() {
      moveDown(node);
      return KeyEventResult.handled;
    }

    switch (block) {
      case ServerUiDetailItemsBlock(:final title, :final items):
        if (items.isEmpty) return null;
        // Home videos are video frames: wide cards, not posters.
        final wide = serverUiDetailRowAspect(items) > 1;
        return DetailPageSection(
          node: node,
          child: HorizontalScrollSection(
            title: sectionTitle(title),
            titleStyle: sectionTitleStyle,
            contentSpacing: detailRowHeadingGap,
            builder: (context, controller) => DetailSimilarRow(
              items: items,
              imageApi: pageViewModel.imageApi,
              prefs: pagePrefs,
              scrollController: controller,
              firstItemFocusNode: node,
              onItemKeyEvent: rowKeys(node, items.length),
              customCardWidth: wide ? posterCardWidth * 1.8 : null,
            ),
          ),
        );
      case ServerUiDetailTextBlock():
        return DetailPageSection(
          node: node,
          child: ServerUiDetailTextView(
            block: block,
            focusNode: node,
            titleStyle: sectionTitleStyle,
            onUp: up,
            onDown: down,
          ),
        );
      case ServerUiDetailFactsBlock():
        return DetailPageSection(
          node: node,
          child: ServerUiDetailFactsView(
            block: block,
            focusNode: node,
            titleStyle: sectionTitleStyle,
            onUp: up,
            onDown: down,
          ),
        );
      case ServerUiDetailStockBlock():
        return null;
    }
  }
}

/// The item's own image as the page's backdrop when it has none and a
/// detailContent rule fits it (a home video's frame, sharp; a poster blurred
/// into a wash), or null: the style's own empty backdrop.
Widget? serverUiDetailItemArt(
  BuildContext context,
  AggregatedItem item,
  ImageApi imageApi,
  UserPreferences prefs,
) {
  final content = serverUiDetailContentOf(context);
  if (content == null || content.plan.isEmpty) return null;
  final tag = item.primaryImageTag;
  if (tag == null || !prefs.get(UserPreferences.detailsBackdropEnabled)) {
    return null;
  }
  return serverUiFrameArt(
    imageApi.getPrimaryImageUrl(item.id, maxWidth: 1920, tag: tag),
    blur: item.type != 'Video',
  );
}

// server-ui: card looks chosen by what the card shows, as match rules (data)
// on `theme.components.card.rules`. The first rule whose `match` fits the
// item wins; every value in it is optional:
//
//   "card": {
//     "rules": [{
//       "match": {"itemTypes": ["Video"]},
//       "aspect": 1.78,              // the card's shape (width / height)
//       "fit": "contain",            // "cover" crops to the shape (stock);
//       "fill": "blur",              // "contain" letterboxes, on a blurred
//                                    // copy of the frame ("blur") or the
//                                    // card colour (absent)
//       "labelVisibility": "always", // over card.<variant>'s for these
//       "subtitle": "date",          // "date": the premiere date (else the
//                                    // year); "year"; absent: stock
//       "titleAfter": " - "          // the title is the text after this
//                                    // (for "May 9, 1997 - TJ's 7th
//                                    // birthday" when the date is shown)
//     }]
//   }
//
// Home videos are `Video` items: camcorder frames at 4:3 or 16:9, no
// posters, no logos, titled by date and event. A rule like the one above
// draws them as wide frames, never stretched, with their title and date
// always under them. Without rules, cards draw as stock.

import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';

import '../../data/models/aggregated_item.dart';
import '../../data/models/home_row.dart';
import '../server_ui_endpoint_rows.dart' show serverUiEndpointItemTypes;
import '../theme/server_ui_style.dart';

/// One `card.rules` entry.
@immutable
class ServerUiCardRule {
  const ServerUiCardRule({
    this.itemTypes = const {},
    this.tags = const {},
    this.aspect,
    this.contain = false,
    this.blurFill = false,
    this.labelVisibility,
    this.subtitle,
    this.titleAfter,
  });

  /// Item types the rule is for (any, when empty), e.g. `Video`.
  final Set<String> itemTypes;

  /// Tags, any of which the item must carry (any item, when empty).
  final Set<String> tags;

  final double? aspect;
  final bool contain;
  final bool blurFill;

  /// `always`, `focused` or `never`; null keeps the card variant's.
  final String? labelVisibility;

  /// `date` or `year`; null keeps the stock subtitle.
  final String? subtitle;

  /// The card title is the name's text after the first of these, when
  /// there is some (the date already shows as the subtitle).
  final String? titleAfter;

  bool matches({String? type, Iterable<String> itemTags = const []}) {
    if (itemTypes.isNotEmpty && (type == null || !itemTypes.contains(type))) {
      return false;
    }
    if (tags.isNotEmpty) {
      final lower = {for (final t in itemTags) t.toLowerCase()};
      if (!tags.any(lower.contains)) return false;
    }
    return true;
  }

  static ServerUiCardRule? parse(Object? raw) {
    if (raw is! Map) return null;
    final match = raw['match'];
    if (match is! Map) return null;
    // A match key this client doesn't know never matches.
    if (match.keys.any((k) => k != 'itemTypes' && k != 'tags')) return null;
    Set<String> strings(Object? v, {bool lower = false}) => {
      if (v is List)
        for (final s in v)
          if (s is String) lower ? s.toLowerCase() : s,
    };
    final aspect = raw['aspect'];
    final labels = raw['labelVisibility'];
    final subtitle = raw['subtitle'];
    final after = raw['titleAfter'];
    return ServerUiCardRule(
      itemTypes: strings(match['itemTypes']),
      tags: strings(match['tags'], lower: true),
      aspect: aspect is num && aspect >= 0.4 && aspect <= 3
          ? aspect.toDouble()
          : null,
      contain: raw['fit'] == 'contain',
      blurFill: raw['fill'] == 'blur',
      labelVisibility: labels is String ? labels : null,
      subtitle: subtitle == 'date' || subtitle == 'year' ? subtitle : null,
      titleAfter: after is String && after.isNotEmpty ? after : null,
    );
  }
}

final Expando<List<ServerUiCardRule>> _rulesByTheme = Expando();

/// The active theme's card rules.
List<ServerUiCardRule> serverUiCardRules() {
  final resolver = ServerUiStyle.active.value;
  return _rulesByTheme[resolver] ??= [
    if (resolver.components['card']?['rules'] case final List raw)
      for (final r in raw)
        ?ServerUiCardRule.parse(r),
  ];
}

/// The first card rule for an item of [type] with [tags], or null.
ServerUiCardRule? serverUiCardRuleFor(
  String? type, {
  Iterable<String> tags = const [],
}) {
  for (final rule in serverUiCardRules()) {
    if (rule.matches(type: type, itemTags: tags)) return rule;
  }
  return null;
}

/// The rule for [item], or null.
ServerUiCardRule? serverUiCardRuleForItem(AggregatedItem item) =>
    serverUiCardRuleFor(item.type, tags: _tags(item));

Iterable<String> _tags(AggregatedItem item) => switch (item.rawData['Tags']) {
  final List tags => tags.whereType<String>(),
  _ => const [],
};

/// The card shape of a row still loading, from the rule for the item type
/// its endpoint section declared (`itemTypes`), or null.
double? serverUiPendingRowAspect(HomeRow row) {
  if (row.items.isNotEmpty) return null;
  for (final type in serverUiEndpointItemTypes(row.id)) {
    if (serverUiCardRuleFor(type)?.aspect case final aspect?) return aspect;
  }
  return null;
}

/// The card shape for [item] from its rule, or [stock].
double serverUiCardAspect(AggregatedItem item, double stock) =>
    serverUiCardRuleForItem(item)?.aspect ?? stock;

/// The subtitle a rule asks for (`date`: "May 9, 1997", else the year), or
/// [stock].
String? serverUiCardSubtitle(
  AggregatedItem item,
  String? stock, {
  String? locale,
}) {
  final rule = serverUiCardRuleForItem(item);
  if (rule?.subtitle == null) return stock;
  final date = item.premiereDate;
  if (rule!.subtitle == 'date' && date != null) {
    return DateFormat.yMMMd(locale).format(date);
  }
  return (item.productionYear ?? date?.year)?.toString() ?? stock;
}

/// The card title for [item]: with a rule's `titleAfter`, the name's text
/// after it ("TJ's 7th birthday"), else [stock].
String serverUiCardTitle(AggregatedItem item, String stock) =>
    serverUiTrimTitle(serverUiCardRuleForItem(item)?.titleAfter, stock);

/// [name]'s text after the first [after], or [name] when there's none.
String serverUiTrimTitle(String? after, String name) {
  if (after == null) return name;
  final at = name.indexOf(after);
  if (at < 0) return name;
  final rest = name.substring(at + after.length).trim();
  return rest.isEmpty ? name : rest;
}

/// The artwork of a card whose rule letterboxes it: the whole frame
/// (`fit: contain`) over a blurred, cover-cropped copy of itself
/// (`fill: blur`), so a 4:3 frame sits in a 16:9 card with no bars and
/// nothing stretched. [image] builds the image with a fit. Null when the
/// rule crops (stock).
Widget? serverUiLetterboxedArt(
  String? itemType,
  Widget Function(BoxFit fit) image,
) {
  final rule = serverUiCardRuleFor(itemType);
  if (rule == null || !rule.contain) return null;
  return Stack(
    fit: StackFit.expand,
    children: [
      if (rule.blurFill)
        ImageFiltered(
          imageFilter: ui.ImageFilter.blur(
            sigmaX: 18,
            sigmaY: 18,
            tileMode: TileMode.clamp,
          ),
          child: ColorFiltered(
            colorFilter: const ColorFilter.mode(
              Color(0x59000000),
              BlendMode.srcATop,
            ),
            child: image(BoxFit.cover),
          ),
        ),
      image(BoxFit.contain),
    ],
  );
}

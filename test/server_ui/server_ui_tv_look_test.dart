// The Apple TV look's plain style values: focus lift and ring, row focus
// behaviour and card shape, banner scrim and scroll timing. Each one left out
// keeps the stock behaviour.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/models/home_row.dart';
import 'package:moonfin/preference/preference_constants.dart' show ImageType;
import 'package:moonfin/server_ui/layout/card_badges.dart';
import 'package:moonfin/server_ui/layout/card_rules.dart';
import 'package:moonfin/server_ui/layout/detail_look.dart';
import 'package:moonfin/server_ui/layout/media_bar_scrim.dart';
import 'package:moonfin/server_ui/layout/row_look.dart';
import 'package:moonfin/server_ui/layout/stable_layout.dart';
import 'package:moonfin/server_ui/motion/motion_tokens.dart';
import 'package:moonfin/server_ui/theme/server_ui_focus.dart';
import 'package:moonfin/server_ui/theme/server_ui_style.dart';
import 'package:moonfin/server_ui/theme/server_ui_theme.dart';
import 'package:moonfin/server_ui/theme/server_ui_tokens.dart';
import 'package:moonfin/ui/screens/home/home_row_look.dart';

Map<String, Object?> _appleTvTheme() =>
    (jsonDecode(
          File('docs/server-driven-ui/example-appletv-theme.json')
              .readAsStringSync(),
        ) as Map<String, Object?>)['theme']
        as Map<String, Object?>;

const _carousel = HomeRowLook(
  modernSpacing: true,
  cards: HomeRowCards.modern,
  details: HomeRowDetails.underCard,
);

void main() {
  tearDown(() => serverUiApplyTheme(null));

  group('focus.lift', () {
    test('parses scale, shadow and sheen', () {
      final lift = ServerUiFocusLift.parse({
        'scale': 1.09,
        'shadow': {'blur': 30, 'y': 16, 'color': '#66000000'},
        'sheen': 0.12,
      })!;
      expect(lift.scale, 1.09);
      expect(lift.shadows!.single.blurRadius, 30);
      expect(lift.shadows!.single.offset, const Offset(0, 16));
      expect(lift.shadows!.single.color, const Color(0x66000000));
      expect(lift.sheen, 0.12);
    });

    test('shadow opacity is a black shadow', () {
      final lift = ServerUiFocusLift.parse({
        'shadow': {'opacity': 0.4, 'blur': 20},
      })!;
      expect(lift.shadowColor, Colors.black.withValues(alpha: 0.4));
    });

    test('out of range values are dropped; an empty lift is none', () {
      expect(ServerUiFocusLift.parse({'scale': 3, 'sheen': 2}), isNull);
      expect(ServerUiFocusLift.parse('big'), isNull);
      expect(
        ServerUiFocusLift.parse({'scale': 1.2, 'sheen': 0.1})!.scale,
        isNull,
      );
    });

    test('tokens: ring none, lift, and focus.scale from the lift', () {
      final tokens = ServerUiTokens.fromTheme({
        'tokens': {
          'focus': {
            'ring': 'none',
            'lift': {'scale': 1.08},
          },
        },
      });
      expect(tokens.focusRingOff, isTrue);
      expect(tokens.focusLift!.scale, 1.08);
      expect(tokens.focusScale, 1.08);
      expect(tokens.isEmpty, isFalse);

      expect(ServerUiTokens.fromTheme({}).focusRingOff, isFalse);
      expect(ServerUiTokens.fromTheme({}).focusLift, isNull);
    });

    test('the active theme drives serverUiFocusLift / RingOff', () {
      expect(serverUiFocusLift(), isNull);
      expect(serverUiFocusRingOff(), isFalse);
      serverUiApplyTheme(_appleTvTheme());
      expect(serverUiFocusLift()!.scale, 1.08);
      expect(serverUiFocusRingOff(), isTrue);
    });
  });

  group('row look', () {
    test('no row values keep the user look', () {
      expect(serverUiRowLook(_carousel), same(_carousel));
    });

    test('focusWiden false and focusDetails false give a tvOS row', () {
      serverUiApplyTheme({
        'components': {
          'row': {'focusWiden': false, 'focusDetails': false},
        },
      });
      final look = serverUiRowLook(_carousel);
      expect(look.cards, HomeRowCards.classic);
      expect(look.modernSpacing, isFalse);
      expect(look.details, HomeRowDetails.off);
    });

    test('cardAspect picks thumbs or posters per row kind', () {
      serverUiApplyTheme(_appleTvTheme());
      const resume = HomeRow(id: 'r', title: 'R', rowType: HomeRowType.resume);
      const latest = HomeRow(
        id: 'l',
        title: 'L',
        rowType: HomeRowType.latestMedia,
      );
      expect(serverUiRowImageType(resume, ImageType.poster), ImageType.thumb);
      expect(serverUiRowImageType(latest, ImageType.poster), ImageType.poster);
      serverUiApplyTheme(null);
      expect(serverUiRowImageType(resume, ImageType.poster), ImageType.poster);
    });

    test('media rows load as media rows', () {
      const loading = HomeRow(
        id: 'l',
        title: 'L',
        rowType: HomeRowType.latestMedia,
        isLoading: true,
      );
      const tiles = HomeRow(
        id: 't',
        title: 'T',
        rowType: HomeRowType.libraryTilesSmall,
        isLoading: true,
      );
      expect(serverUiLoadsAsMediaRow(loading), isTrue);
      expect(serverUiLoadsAsMediaRow(tiles), isFalse);
    });
  });

  test('mediaBar.scrim only with a theme', () {
    expect(serverUiMediaBarScrim(), isNull);
    serverUiApplyTheme(_appleTvTheme());
    expect(serverUiMediaBarScrim(), isNotNull);
  });

  test('motion.scrollMs', () {
    expect(MotionTokens.fromJson({}).scroll, isNull);
    expect(
      MotionTokens.fromJson({'scrollMs': 380}).scroll,
      const Duration(milliseconds: 380),
    );
    expect(MotionTokens.fromJson({'scrollMs': 99999}).scroll, isNull);
  });

  group('card.badges', () {
    test('stock without a theme', () {
      final b = serverUiCardBadges(landscape: true);
      expect(b.favorite, isTrue);
      expect(b.watched, ServerUiWatchedBadge.corner);
      expect(b.progress, isTrue);
    });

    test('the Apple TV look: no heart, check only when focused', () {
      serverUiApplyTheme(_appleTvTheme());
      final b = serverUiCardBadges(landscape: false);
      expect(b.favorite, isFalse);
      expect(b.watched, ServerUiWatchedBadge.focused);
      expect(b.progress, isTrue);
    });

    test('watched false hides it; a variant overrides the card', () {
      expect(
        ServerUiCardBadges.parse({'watched': false}).watched,
        ServerUiWatchedBadge.hidden,
      );
      serverUiApplyTheme({
        'components': {
          'card': {
            'badges': {'favorite': false},
          },
          'card.landscape': {
            'badges': {'favorite': true, 'progress': false},
          },
        },
      });
      expect(serverUiCardBadges(landscape: false).favorite, isFalse);
      final wide = serverUiCardBadges(landscape: true);
      expect(wide.favorite, isTrue);
      expect(wide.progress, isFalse);
    });
  });

  group('card.rules', () {
    test('none without a theme', () {
      expect(serverUiCardRuleFor('Video'), isNull);
    });

    test('the Apple TV look draws home videos wide, letterboxed, dated', () {
      serverUiApplyTheme(_appleTvTheme());
      final rule = serverUiCardRuleFor('Video')!;
      expect(rule.aspect, closeTo(1.78, 0.001));
      expect(rule.contain, isTrue);
      expect(rule.blurFill, isTrue);
      expect(rule.labelVisibility, 'always');
      expect(rule.subtitle, 'date');
      expect(rule.titleAfter, ' - ');
      expect(serverUiCardRuleFor('Movie'), isNull);
    });

    test('match by tags, case-insensitive; unknown match keys never match',
        () {
      final rule = ServerUiCardRule.parse({
        'match': {
          'tags': ['Birthday'],
        },
        'aspect': 1.33,
      })!;
      expect(rule.matches(type: 'Video', itemTags: ['birthday']), isTrue);
      expect(rule.matches(type: 'Video', itemTags: ['holiday']), isFalse);
      expect(
        ServerUiCardRule.parse({
          'match': {'studio': 'x'},
        }),
        isNull,
      );
      expect(
        ServerUiCardRule.parse({
          'match': <String, Object?>{},
          'aspect': 9,
        })!.aspect,
        isNull,
      );
    });

    test('titleAfter keeps the text after the date', () {
      expect(
        serverUiTrimTitle(' - ', "May 9, 1997 - TJ's 7th birthday"),
        "TJ's 7th birthday",
      );
      expect(serverUiTrimTitle(' - ', 'No date here'), 'No date here');
      expect(serverUiTrimTitle(' - ', 'Ends with - '), 'Ends with - ');
      expect(serverUiTrimTitle(null, 'A - B'), 'A - B');
    });
  });

  group('detail look', () {
    test('stock without a theme', () {
      final look = serverUiDetailLook();
      expect(look.fullBleed, isFalse);
      expect(look.logo, isFalse);
      expect(look.buttons, isNull);
    });

    test('the Apple TV look: full bleed, big logo, dated videos', () {
      serverUiApplyTheme(_appleTvTheme());
      final look = serverUiDetailLook();
      expect(look.fullBleed, isTrue);
      expect(look.scrimBottom, greaterThan(0));
      expect(look.hasFrame, isTrue);
      expect(look.frameBackground?.a, 0);
      expect(look.frameRadius, 0);
      expect(look.logo, isTrue);
      expect(look.logoHeight, 150);
      expect(look.dateFor, contains('Video'));
      expect(look.inlineRatings, isTrue);
      expect(look.buttons?.start, isTrue);
      expect(look.tabs?.start, isTrue);
    });

    test('values out of range are clamped', () {
      final look = ServerUiDetailLook.parse({
        'title': {'logoHeight': 5000, 'size': 2},
        'backdrop': {
          'scrim': {'bottom': 3},
        },
      }, ServerUiStyleResolver.none);
      expect(look.logoHeight, 300);
      expect(look.titleSize, 24);
      expect(look.scrimBottom, 1);
    });
  });

  test('a centred lift splits the row headroom evenly', () {
    expect(serverUiLiftAbove(20), 0);
    serverUiApplyTheme(_appleTvTheme());
    expect(serverUiLiftsFromCentre(), isTrue);
    expect(serverUiLiftAbove(20), 10);
  });

  test('focus.lift ring and glow', () {
    final lift = ServerUiFocusLift.parse({
      'ring': {'width': 2, 'color': '#B3FFFFFF'},
      'glow': {'blur': 22, 'color': '#33FFFFFF'},
    })!;
    expect(lift.hasRing, isTrue);
    expect(lift.ringWidth, 2);
    expect(lift.hasGlow, isTrue);
    expect(lift.shadows, hasLength(1));
    expect(ServerUiFocusLift.parse({'ring': {'width': 99}}), isNull);
  });

  test('detail.topBar', () {
    expect(serverUiDetailShowsTopBar(), isTrue);
    serverUiApplyTheme(_appleTvTheme());
    expect(serverUiDetailShowsTopBar(), isFalse);
  });

  test('the Apple TV top bar draws no blur', () {
    final bar = (_appleTvTheme()['components'] as Map)['topBar']['bar'] as Map;
    expect(bar.containsKey('blur'), isFalse);
  });
}

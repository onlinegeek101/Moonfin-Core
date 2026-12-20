// The Apple TV look's plain style values: focus lift and ring, row focus
// behaviour and card shape, banner scrim and scroll timing. Each one left out
// keeps the stock behaviour.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/models/home_row.dart';
import 'package:moonfin/preference/preference_constants.dart' show ImageType;
import 'package:moonfin/server_ui/layout/media_bar_scrim.dart';
import 'package:moonfin/server_ui/layout/row_look.dart';
import 'package:moonfin/server_ui/layout/stable_layout.dart';
import 'package:moonfin/server_ui/motion/motion_tokens.dart';
import 'package:moonfin/server_ui/theme/server_ui_focus.dart';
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
      expect(serverUiFocusLift()!.scale, 1.09);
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
}

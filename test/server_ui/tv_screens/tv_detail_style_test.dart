// The server's detail content reaches the details page whatever detail style
// the user picked, and a theme can pin the style (`components.detail.style`).
// With TV_SHOTS_DIR set the pages are written under `<TV_SHOTS_DIR>/<look>/`.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/navigation/destinations.dart';
import 'package:moonfin/ui/screens/detail/frost/frost_detail_content.dart';
import 'package:moonfin/ui/screens/detail/premiere/premiere_detail_content.dart';
import 'package:moonfin/server_ui/layout/action_sheet.dart';
import 'package:moonfin/ui/widgets/offline_aware_image.dart';

import 'tv_harness.dart';

void _ignoreOverflow() {
  final report = FlutterError.onError;
  FlutterError.onError = (details) {
    if (details.exceptionAsString().contains('overflowed by')) return;
    report?.call(details);
  };
  addTearDown(() => FlutterError.onError = report);
}

Future<TvApp> _onPremiere(WidgetTester tester, TvLook look) async {
  final app = await startTvApp(tester, sampleManifest(look));
  await app.settle(rounds: 20);
  await tester.runAsync(
    () => GetIt.instance<UserPreferences>().set(
      UserPreferences.detailScreenStyle,
      DetailScreenStyle.premiere,
    ),
  );
  return app;
}

/// The page's full-bleed frame: the item's own image, cover fit at the
/// screen's width.
final _frameArt = find.byWidgetPredicate(
  (w) => w is OfflineAwareImage && w.fit == BoxFit.cover && w.memCacheWidth == 1920,
);

void main() {
  testWidgets('a home video on Premiere gets the detailContent rule', (
    tester,
  ) async {
    _ignoreOverflow();
    final app = await _onPremiere(tester, TvLook.stock);
    try {
      await app.push(Destinations.item(HomeVideos.cake));
      await app.settle(rounds: 30);
      expect(find.byType(PremiereDetailContent), findsOneWidget);
      // The server's rows, in the rule's order, as Premiere's own sections.
      expect(find.text('SAME EVENT'), findsOneWidget);
      expect(find.text('MORE FROM THIS YEAR'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('SAME EVENT')).dy,
        lessThan(tester.getTopLeft(find.text('MORE FROM THIS YEAR')).dy),
      );
      // The rule hides cast and similar titles.
      expect(find.text('MORE LIKE THIS'), findsNothing);
      // No backdrop: the video's own frame stands in.
      expect(_frameArt, findsOneWidget);
      await app.shot('stock', '10-detail-home-video-premiere');
      await app.key(LogicalKeyboardKey.arrowDown);
      await app.settle(rounds: 8);
      await app.shot('stock', '11-detail-home-video-premiere-rows');
    } finally {
      await tearDownTvApp(tester);
    }
  });

  testWidgets('a movie on Premiere without a rule stays stock', (tester) async {
    _ignoreOverflow();
    final app = await _onPremiere(tester, TvLook.stock);
    try {
      await app.push(Destinations.item(SampleIds.sintel));
      await app.settle(rounds: 30);
      expect(find.byType(PremiereDetailContent), findsOneWidget);
      expect(find.text('SAME EVENT'), findsNothing);
      expect(_frameArt, findsNothing);
    } finally {
      await tearDownTvApp(tester);
    }
  });

  testWidgets('the appleTv theme pins Frost over the user\'s Premiere', (
    tester,
  ) async {
    _ignoreOverflow();
    final app = await _onPremiere(tester, TvLook.appleTv);
    try {
      await app.push(Destinations.item(HomeVideos.cake));
      await app.settle(rounds: 30);
      expect(find.byType(FrostDetailContent), findsOneWidget);
      expect(find.byType(PremiereDetailContent), findsNothing);
      await app.shot('appleTv', '10-detail-home-video-pinned-frost');
    } finally {
      await tearDownTvApp(tester);
    }
  });

  testWidgets('appleTv: Play, two buttons and "..." opening the action sheet', (
    tester,
  ) async {
    _ignoreOverflow();
    final app = await startTvApp(tester, sampleManifest(TvLook.appleTv));
    try {
      await app.settle(rounds: 20);
      await app.push(Destinations.item(SampleIds.sintel));
      await app.settle(rounds: 30);
      await app.shot('appleTv', '12-detail-buttons-play-focused');
      await app.key(LogicalKeyboardKey.arrowRight);
      await app.settle(rounds: 4);
      await app.shot('appleTv', '13-detail-buttons-secondary-focused');
      for (var i = 0; i < 4; i++) {
        await app.key(LogicalKeyboardKey.arrowRight);
      }
      await app.settle(rounds: 4);
      await app.key(LogicalKeyboardKey.select);
      await app.settle(rounds: 10);
      expect(find.byType(ServerUiActionSheet), findsOneWidget);
      await app.shot('appleTv', '14-detail-more-sheet');
      await app.key(LogicalKeyboardKey.escape);
      await app.settle(rounds: 6);
      expect(find.byType(ServerUiActionSheet), findsNothing);
    } finally {
      await tearDownTvApp(tester);
    }
  });
}

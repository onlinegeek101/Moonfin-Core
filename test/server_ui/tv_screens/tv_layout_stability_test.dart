// Layout that has painted doesn't move: a page whose rows arrive late keeps
// its row titles and card slots where its skeleton put them, artwork loading
// doesn't resize a card, and moving focus along a row rebuilds the two cards
// involved, not their neighbours.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' as widgets show debugOnRebuildDirtyWidget;
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/navigation/app_router.dart';
import 'package:moonfin/ui/navigation/destinations.dart';
import 'package:moonfin/ui/widgets/media_card.dart';
import 'package:moonfin/ui/widgets/skeleton/skeleton_shimmer.dart';

import 'tv_harness.dart';

Rect _rect(WidgetTester tester, Finder f) {
  final box = tester.renderObject(f) as RenderBox;
  return MatrixUtils.transformRect(
    box.getTransformTo(null),
    Offset.zero & box.size,
  );
}

void _ignoreOverflow() {
  final report = FlutterError.onError;
  FlutterError.onError = (d) {
    if (d.exceptionAsString().contains('overflowed by')) return;
    report?.call(d);
  };
  addTearDown(() => FlutterError.onError = report);
}

void main() {
  for (final look in [TvLook.stock, TvLook.appleTv]) {
    testWidgets('a late page keeps its skeleton geometry, ${look.name}', (
      tester,
    ) async {
      _ignoreOverflow();
      final app = await startTvApp(
        tester,
        sampleManifest(look),
        endpointDelay: const Duration(milliseconds: 400),
      );
      try {
        await app.settle(rounds: 20);
        // Pages are switched from the top bar.
        await app.key(LogicalKeyboardKey.arrowUp);
        await app.settle(rounds: 4);

        appRouter.go('${Destinations.home}?page=home-videos');
        // A few frames, well inside the rows' 400 ms.
        final title = find.text('Family');
        for (var i = 0; i < 8 && title.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }

        // Before the rows answer: the title and skeleton cards are painted.
        expect(title, findsOneWidget);
        expect(find.byType(SkeletonBox), findsWidgets);
        expect(find.byType(MediaCard), findsNothing);
        final titleBefore = _rect(tester, title);
        final slotBefore = _rect(tester, find.byType(SkeletonBox).first);

        // The rows arrive: the frame they land in has the title where it was
        // and the first card in the skeleton's first slot. (Home then moves
        // focus into the new row and scrolls it to its focus position, an
        // animated move, not a jump.)
        final cards = find.byType(MediaCard);
        for (var i = 0; i < 60 && cards.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(cards, findsWidgets);
        final titleAfter = _rect(tester, find.text('Family'));
        final cardAfter = _rect(tester, cards.first);

        expect(titleAfter.topLeft, offsetMoreOrLessEquals(titleBefore.topLeft));
        expect(cardAfter.left, moreOrLessEquals(slotBefore.left, epsilon: 1));
        expect(cardAfter.top, moreOrLessEquals(slotBefore.top, epsilon: 1));

        // Once focus and its moves have settled, images finishing change no
        // card's box.
        await app.settle(rounds: 12);
        final before = [
          for (var i = 0; i < cards.evaluate().length; i++)
            _rect(tester, cards.at(i)),
        ];
        await app.settle(rounds: 10);
        final after = [
          for (var i = 0; i < cards.evaluate().length; i++)
            _rect(tester, cards.at(i)),
        ];
        expect(after.length, before.length);
        for (var i = 0; i < after.length; i++) {
          // Sub-pixel settling of a scale animation is not a jump.
          expect(after[i].left, moreOrLessEquals(before[i].left, epsilon: 0.5));
          expect(after[i].top, moreOrLessEquals(before[i].top, epsilon: 0.5));
          expect(
            after[i].width,
            moreOrLessEquals(before[i].width, epsilon: 0.5),
          );
          expect(
            after[i].height,
            moreOrLessEquals(before[i].height, epsilon: 0.5),
          );
        }
      } finally {
        await tearDownTvApp(tester);
      }
    });
  }

  testWidgets('moving focus along a row rebuilds only the two cards, appleTv', (
    tester,
  ) async {
    _ignoreOverflow();
    final app = await startTvApp(tester, sampleManifest(TvLook.appleTv));
    try {
      await app.settle(rounds: 20);
      await app.key(LogicalKeyboardKey.arrowDown, settleMs: 600);
      await app.key(LogicalKeyboardKey.arrowRight, settleMs: 600);
      await app.settle(rounds: 4);

      final rebuilt = <Element>{};
      final previous = widgets.debugOnRebuildDirtyWidget;
      widgets.debugOnRebuildDirtyWidget = (element, builtOnce) {
        if (element.widget is MediaCard) rebuilt.add(element);
      };
      addTearDown(() => widgets.debugOnRebuildDirtyWidget = previous);

      final rowCardsBefore = find.byType(MediaCard).evaluate().length;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      widgets.debugOnRebuildDirtyWidget = previous;

      expect(rowCardsBefore, greaterThan(4));
      expect(
        rebuilt.length,
        lessThanOrEqualTo(2),
        reason:
            'rebuilt: ${[for (final e in rebuilt) (e.widget as MediaCard).title]}',
      );
    } finally {
      await tearDownTvApp(tester);
    }
  });
}

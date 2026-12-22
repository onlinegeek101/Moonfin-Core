// Frame-by-frame traces of the TV screens through the moments layout tends to
// jump: rows arriving after the first frame, artwork loading, focus moving, a
// page switch and the banner changing slide. Each trace lists every widget
// that moved more than a few pixels between two 16 ms frames, which is a
// jump the eye sees as pop-in, not an animation.
//
// With TV_SHOTS_DIR set, the lists are written to
// `<TV_SHOTS_DIR>/<look>/popin.txt` and every 4th frame of each trace as a
// small PNG under `<TV_SHOTS_DIR>/<look>/seq-<trace>/`.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/navigation/app_router.dart';
import 'package:moonfin/ui/navigation/destinations.dart';
import 'package:moonfin/ui/widgets/expandable_icon_button.dart';
import 'package:moonfin/ui/widgets/media_bar.dart';
import 'package:moonfin/ui/widgets/media_card.dart';
import 'package:moonfin/ui/widgets/skeleton/skeleton_shimmer.dart';

import 'tv_harness.dart';

const _rowTitles = {
  'Continue Watching & Next Up',
  'Continue Watching',
  'Staff Picks',
  'Recently Added Movies',
  'Recently Added Shows',
  'Family',
  'Trips',
};

Map<String, Finder> _probes() => {
  'rowTitle': find.byWidgetPredicate(
    (w) => w is Text && _rowTitles.contains(w.data),
  ),
  'card': find.byType(MediaCard),
  'skeleton': find.byType(SkeletonBox),
  'topBarItem': find.byType(ExpandableIconButton),
  'mediaBar': find.byType(MediaBar),
  'infoCard': find.byWidgetPredicate(
    (w) => w.runtimeType.toString() == '_SlideInfoCard',
  ),
};

Future<List<String>> _trace(
  TvApp app,
  String look,
  String name,
  int frames, {
  Future<void> Function(int frame)? each,
  bool io = true,
}) async {
  final tester = app.tester;
  final trace = LayoutTrace(tester, _probes());
  trace.record();
  await trace.run(
    frames,
    each: (f) async {
      await each?.call(f);
      // Lets image files decode, as they would between real frames.
      if (io) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 4)),
        );
      }
      if (shotsDir != null && f % 4 == 0) {
        await app.shot(
          '$look/seq-$name',
          'f${f.toString().padLeft(3, '0')}',
          scale: 0.35,
        );
      }
    },
  );
  if (Platform.environment['TV_TRACE_DEBUG'] == name) {
    for (var f = 0; f < trace.frames.length; f++) {
      debugPrint(
        'f$f ${[for (final e in trace.frames[f].values)
          if (e.$1.startsWith('rowTitle')) '${e.$1}@${e.$2.top.round()}'].join(' ')}',
      );
    }
  }
  final all = trace.report();
  final jumps = [
    for (final r in all)
      if (r.startsWith('JUMP')) r,
  ];
  final animated = all.length - jumps.length;
  return [
    '== $name (${trace.frames.length} frames): ${jumps.length} jumps, '
        '$animated animated moves',
    for (final j in jumps.take(80)) '  $j',
    if (jumps.length > 80) '  … ${jumps.length - 80} more jumps',
    for (final a in all.where((r) => !r.startsWith('JUMP')).take(12)) '  $a',
  ];
}

Future<List<String>> traceLook(WidgetTester tester, TvLook look) async {
  final reportError = FlutterError.onError;
  FlutterError.onError = (details) {
    if (details.exceptionAsString().contains('overflowed by')) return;
    reportError?.call(details);
  };
  final out = <String>[];
  // The endpoint row answers 300 ms late, like a real server.
  final app = await startTvApp(
    tester,
    sampleManifest(look),
    endpointDelay: const Duration(milliseconds: 300),
    waitForHome: false,
  );
  final dir = look.name;

  out.addAll(await _trace(app, dir, 'coldstart', 160));
  await app.settle(rounds: 20);
  expect(find.byType(MediaBar), findsOneWidget);

  // Banner slide change, from the banner.
  out.addAll(
    await _trace(
      app,
      dir,
      'banner-slide',
      60,
      each: (f) async {
        if (f == 2) await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      },
    ),
  );

  // Focus moving into the rows and along a row.
  out.addAll(
    await _trace(
      app,
      dir,
      'focus-move',
      100,
      each: (f) async {
        if (f == 2) await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        if (f == 40) await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        if (f == 60) await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        if (f == 80) await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      },
    ),
  );

  // Page switch to Home Videos and back; the second visit is cached. Pages
  // are switched from the top bar, so focus goes there first.
  for (var i = 0; i < 6; i++) {
    await app.key(LogicalKeyboardKey.arrowUp);
  }
  await app.settle(rounds: 6);
  out.addAll(
    await _trace(
      app,
      dir,
      'page-switch',
      120,
      each: (f) async {
        if (f == 1) appRouter.go('${Destinations.home}?page=home-videos');
      },
    ),
  );
  await app.settle(rounds: 10);
  out.addAll(
    await _trace(
      app,
      dir,
      'page-switch-back',
      60,
      each: (f) async {
        if (f == 1) appRouter.go(Destinations.home);
      },
    ),
  );
  await app.settle(rounds: 10);
  out.addAll(
    await _trace(
      app,
      dir,
      'page-switch-cached',
      60,
      each: (f) async {
        if (f == 1) appRouter.go('${Destinations.home}?page=home-videos');
      },
    ),
  );

  await tearDownTvApp(tester);
  FlutterError.onError = reportError;
  final dirPath = shotsDir;
  if (dirPath != null) {
    final file = File('$dirPath/$dir/popin.txt');
    await tester.runAsync(() async {
      await file.parent.create(recursive: true);
      await file.writeAsString('${out.join('\n')}\n');
    });
  }
  debugPrint(out.join('\n'));
  return out;
}

void main() {
  for (final look in TvLook.values) {
    testWidgets('TV layout traces, ${look.name} look', (tester) async {
      await traceLook(tester, look);
    });
  }
}

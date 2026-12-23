// The TV screens in each look, on a 1920x1080 panel at dpr 1 and at dpr 2
// (960x540 logical, a density-320 Android TV). With TV_SHOTS_DIR set the
// screens are written as PNGs under `<TV_SHOTS_DIR>/<look>/`; either way each
// one must render without an exception.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/navigation/destinations.dart';
import 'package:moonfin/ui/screens/detail/item_detail_screen.dart';
import 'package:moonfin/ui/screens/search/search_screen.dart';

import 'tv_harness.dart';

/// The focused widget's description, for the test log.
String focusedDescription() {
  final node = FocusManager.instance.primaryFocus;
  return '${node?.debugLabel} ${node?.context?.widget.runtimeType}';
}

Future<void> shootLook(
  WidgetTester tester,
  TvLook look, {
  double dpr = 1,
}) async {
  final reportError = FlutterError.onError;
  // Text that runs out of room is a finding, logged, not a test failure.
  final overflows = <String>[];
  FlutterError.onError = (details) {
    final text = details.exceptionAsString();
    if (text.contains('overflowed by')) {
      overflows.add(text.split('\n').first);
      return;
    }
    reportError?.call(details);
  };
  final app = await startTvApp(tester, sampleManifest(look), dpr: dpr);
  final dir = dpr == 1 ? look.name : '${look.name}-dpr${dpr.round()}';

  // Home at rest: banner and rows, focus where Home puts it.
  await app.settle(rounds: 30);
  await app.shot(dir, '01-home-rest');
  debugPrint('[$dir] home rest focus: ${focusedDescription()}');

  // Down into the first row, then two cards to the right.
  await app.key(LogicalKeyboardKey.arrowDown);
  await app.key(LogicalKeyboardKey.arrowRight);
  await app.key(LogicalKeyboardKey.arrowRight);
  await app.settle(rounds: 6);
  await app.shot(dir, '02-home-card-focused');
  debugPrint('[$dir] card focus: ${focusedDescription()}');

  // Up to the top bar.
  for (var i = 0; i < 6; i++) {
    await app.key(LogicalKeyboardKey.arrowUp);
  }
  await app.key(LogicalKeyboardKey.arrowRight);
  await app.settle(rounds: 4);
  await app.shot(dir, '03-topbar-focused');
  debugPrint('[$dir] top bar focus: ${focusedDescription()}');

  // A movie's details, with the manifest's Play on Netflix action.
  await app.push(Destinations.item(SampleIds.sintel));
  await app.settle(rounds: 30);
  expect(find.byType(ItemDetailScreen), findsWidgets);
  await app.shot(dir, '04-detail-movie');
  debugPrint('[$dir] detail focus: ${focusedDescription()}');

  // Search with the server's answer row.
  await app.go('${Destinations.search}?query=funny%20shorts');
  await app.settle(rounds: 30);
  expect(find.byType(SearchScreen), findsOneWidget);
  await app.shot(dir, '05-search-answer');

  // The home videos page: a banner of their own frames, then rows of Video
  // items (4:3 and 16:9 camcorder frames).
  await app.go('${Destinations.home}?page=home-videos');
  await app.settle(rounds: 30);
  await app.shot(dir, '06-home-videos');

  // Into the Family row, one card along.
  await app.key(LogicalKeyboardKey.arrowDown);
  await app.key(LogicalKeyboardKey.arrowRight);
  await app.settle(rounds: 6);
  await app.shot(dir, '07-home-video-card-focused');
  debugPrint('[$dir] home video card focus: ${focusedDescription()}');

  // A home video's details: its frame full bleed, title and date, and the
  // server's Same event / More from this year rows.
  await app.push(Destinations.item(HomeVideos.cake));
  await app.settle(rounds: 30);
  expect(find.byType(ItemDetailScreen), findsWidgets);
  await app.shot(dir, '08-detail-home-video');
  // Down from the buttons to the tab bar, then right to the server's rows.
  await app.key(LogicalKeyboardKey.arrowDown);
  await app.key(LogicalKeyboardKey.arrowRight);
  await app.settle(rounds: 12);
  await app.shot(dir, '09-detail-home-video-rows');
  debugPrint('[$dir] home video rows focus: ${focusedDescription()}');

  if (overflows.isNotEmpty) {
    debugPrint('[$dir] overflows:\n  ${overflows.toSet().join('\n  ')}');
  }
  await tearDownTvApp(tester);
  FlutterError.onError = reportError;
}

void main() {
  final only = Platform.environment['TV_LOOK'];
  for (final look in TvLook.values) {
    if (only != null && only.isNotEmpty && look.name != only) continue;
    testWidgets('TV screens render, ${look.name} look', (tester) async {
      await shootLook(tester, look);
    });
    // A 1080p Android TV at density 320 lays out 960x540.
    testWidgets('TV screens render, ${look.name} look, 960x540 at dpr 2', (
      tester,
    ) async {
      await shootLook(tester, look, dpr: 2);
    });
  }
}

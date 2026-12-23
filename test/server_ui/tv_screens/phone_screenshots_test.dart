// The phone screens with the Apple TV manifest theme, as a phone on the live
// parents manifest sees them: on a moto g power (412x915 at dpr 2.625) and a
// small 360x800 phone, each with the pass-3 theme (live today) and the
// current example theme. With TV_SHOTS_DIR set the screens are written as
// PNGs under `<TV_SHOTS_DIR>/<theme>-<phone>/`; either way each one must
// render without an exception.
//
// PHONE_NAV picks the navbar: "top" (the default, what the live phone has)
// or "bottom"; PHONE_BAR the banner ("moonfin", the default, or "gallery"). PHONE_THEME runs one theme only.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/navigation/destinations.dart';
import 'package:moonfin/ui/screens/detail/item_detail_screen.dart';

import 'tv_harness.dart';

/// Which Apple TV theme the manifest carries.
enum PhoneTheme {
  /// The theme as it was at pass 3, which the live manifest has.
  live('test/server_ui/tv_screens/fixtures/appletv-theme-pass3.json'),

  /// docs/server-driven-ui/example-appletv-theme.json as it is now.
  current('docs/server-driven-ui/example-appletv-theme.json'),

  /// The current theme kept on the top bar, for a server that wants the
  /// pill on phones too.
  currentTop('docs/server-driven-ui/example-appletv-theme.json');

  const PhoneTheme(this.path);
  final String path;
}

Map<String, Object?> phoneManifest(PhoneTheme theme) {
  final m = sampleManifest(TvLook.appleTv);
  final themeJson =
      (jsonDecode(File(theme.path).readAsStringSync()) as Map)['theme'] as Map;
  if (theme == PhoneTheme.currentTop) {
    ((themeJson['components'] as Map)['topBar'] as Map).remove('placement');
  }
  m['theme'] = themeJson;
  return m;
}

Future<void> shootPhone(
  WidgetTester tester,
  PhoneTheme theme,
  PhoneProfile phone, {
  required String nav,
  required String bar,
}) async {
  final reportError = FlutterError.onError;
  final overflows = <String>[];
  FlutterError.onError = (details) {
    final text = details.exceptionAsString();
    if (text.contains('overflowed by')) {
      overflows.add(text.split('\n').first);
      return;
    }
    reportError?.call(details);
  };
  final dir =
      '${theme.name}-${phone.name}${nav == 'top' ? '' : '-$nav'}'
      '${bar == 'moonfin' ? '' : '-$bar'}';

  // First load: the banner and rows take a real server's time, so the
  // skeleton and placeholders are on screen for a few frames.
  barDelay = const Duration(milliseconds: 1200);
  final app = await startTvApp(
    tester,
    phoneManifest(theme),
    phone: phone,
    prefs: {'pref_navbar_position': nav, 'mediaBarMode': bar},
    endpointDelay: const Duration(milliseconds: 900),
    waitForHome: false,
  );
  await app.settle(rounds: 4, ms: 50);
  await app.shot(dir, '20-loading-first');
  await app.settle(rounds: 8, ms: 50);
  await app.shot(dir, '21-loading-images');
  barDelay = Duration.zero;

  // Home at rest.
  await app.settle(rounds: 40);
  await app.shot(dir, '01-home-rest');

  // Scrolled down past the banner.
  await tester.dragFrom(
    Offset(phone.size.width / 2, phone.size.height * 0.7),
    Offset(0, -phone.size.height * 0.55),
  );
  await app.settle(rounds: 12);
  await app.shot(dir, '02-home-scrolled');

  // Each top bar page.
  for (final (name, location) in [
    ('03-page-home-videos', '${Destinations.home}?page=home-videos'),
    ('04-page-movies', '${Destinations.home}?page=movies'),
    ('05-page-shows', '${Destinations.home}?page=shows'),
  ]) {
    await app.go(location);
    // A page switch, two frames in.
    await app.settle(rounds: 2, ms: 16);
    if (name == '04-page-movies') await app.shot(dir, '22-loading-page-switch');
    await app.settle(rounds: 30);
    await app.shot(dir, name);
  }
  await app.go(Destinations.home);
  await app.settle(rounds: 20);
  await app.shot(dir, '06-page-home');

  // Search: empty, then with the server's answer.
  await app.go(Destinations.search);
  await app.settle(rounds: 20);
  await app.shot(dir, '07-page-search');
  await app.go('${Destinations.search}?query=funny%20shorts');
  await app.settle(rounds: 30);
  await app.shot(dir, '08-search-answer');

  // Details: a movie (opening, then at rest), a series, a home video.
  await app.go(Destinations.home);
  await app.settle(rounds: 10);
  await app.push(Destinations.item(SampleIds.sintel));
  await app.settle(rounds: 2, ms: 16);
  await app.shot(dir, '23-loading-detail-opening');
  await app.settle(rounds: 30);
  expect(find.byType(ItemDetailScreen), findsWidgets);
  await app.shot(dir, '09-detail-movie');
  await tester.dragFrom(
    Offset(phone.size.width / 2, phone.size.height * 0.75),
    Offset(0, -phone.size.height * 0.5),
  );
  await app.settle(rounds: 12);
  await app.shot(dir, '10-detail-movie-scrolled');

  await app.push(Destinations.item(SampleIds.caminandes));
  await app.settle(rounds: 30);
  await app.shot(dir, '11-detail-series');
  await tester.dragFrom(
    Offset(phone.size.width / 2, phone.size.height * 0.75),
    Offset(0, -phone.size.height * 0.5),
  );
  await app.settle(rounds: 12);
  await app.shot(dir, '12-detail-series-episodes');

  await app.push(Destinations.item(HomeVideos.cake));
  await app.settle(rounds: 30);
  await app.shot(dir, '13-detail-home-video');

  // An item the server can't find: the error page.
  await app.push(Destinations.item('00000000000000000000000000000000'));
  await app.settle(rounds: 20);
  await app.shot(dir, '24-error-missing-item');

  // Settings.
  await app.go(Destinations.settings);
  await app.settle(rounds: 20);
  await app.shot(dir, '14-settings');

  if (overflows.isNotEmpty) {
    debugPrint('[$dir] overflows:\n  ${overflows.toSet().join('\n  ')}');
  }
  await tearDownTvApp(tester);
  FlutterError.onError = reportError;
}

void main() {
  final only = Platform.environment['PHONE_THEME'];
  final nav = Platform.environment['PHONE_NAV'] ?? 'top';
  // The phone in the live setup has the TV's synced Moonfin banner.
  final bar = Platform.environment['PHONE_BAR'] ?? 'moonfin';
  for (final theme in PhoneTheme.values) {
    if (only != null && only.isNotEmpty && theme.name != only) continue;
    for (final phone in [PhoneProfile.motoGPower, PhoneProfile.small]) {
      testWidgets('phone screens render, ${theme.name}, ${phone.name}', (
        tester,
      ) async {
        await shootPhone(tester, theme, phone, nav: nav, bar: bar);
      });
    }
  }
}

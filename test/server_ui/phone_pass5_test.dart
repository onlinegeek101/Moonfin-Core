// Pass 5 (the phone audit's P1s) as plain style values: where the navigation
// sits per form factor, how many tabs the bottom bar holds, the bar's fill,
// faded top bar ends, the banner's info clear of its dots and inline banner
// ratings. Each is stock when the theme leaves it out.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/server_ui/layout/edge_fade.dart';
import 'package:moonfin/server_ui/layout/media_bar_scrim.dart';
import 'package:moonfin/server_ui/layout/nav_placement.dart';
import 'package:moonfin/server_ui/theme/server_ui_theme.dart';
import 'package:moonfin/util/platform_detection.dart';

Map<String, Object?> _appleTvTheme() =>
    (jsonDecode(
          File('docs/server-driven-ui/example-appletv-theme.json')
              .readAsStringSync(),
        ) as Map<String, Object?>)['theme']
        as Map<String, Object?>;

void _on(InterfaceLayout layout) {
  PlatformDetection.setInterfaceLayout(layout);
  addTearDown(
    () => PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic),
  );
}

void main() {
  tearDown(() => serverUiApplyTheme(null));

  test('stock: nothing changes without a theme', () {
    _on(InterfaceLayout.phone);
    expect(serverUiNavbarPosition(), isNull);
    expect(serverUiBottomBarTabs(4), 4);
    const stock = Color(0xFF445566);
    expect(serverUiBottomBarSurface(stock, Colors.black), stock);
    expect(serverUiTopBarFadesEdges(), isFalse);
    expect(serverUiMediaBarInlineRatings(), isFalse);
    expect(serverUiInfoCardClearsDots(null, 24), 24);
    expect(serverUiTypeScale(), 1);
  });

  test('the Apple TV example: a bottom tab bar on phones only', () {
    serverUiApplyTheme(_appleTvTheme());
    _on(InterfaceLayout.phone);
    expect(serverUiNavbarPosition(), NavbarPosition.bottom);
    expect(serverUiBottomBarTabs(4), 5);
    // A TV keeps the user's own setting (the top bar).
    PlatformDetection.setInterfaceLayout(InterfaceLayout.tv);
    expect(serverUiNavbarPosition(), isNull);
  });

  test('a bottom placement is ignored where a bottom bar cannot show', () {
    serverUiApplyTheme({
      'components': {
        'topBar': {'placement': 'bottom'},
      },
    });
    _on(InterfaceLayout.tv);
    expect(serverUiNavbarPosition(), isNull);
    PlatformDetection.setInterfaceLayout(InterfaceLayout.phone);
    expect(serverUiNavbarPosition(), NavbarPosition.bottom);
  });

  test('one placement value applies to every device that can show it', () {
    serverUiApplyTheme({
      'components': {
        'topBar': {'placement': 'top', 'maxTabs': 9},
      },
    });
    _on(InterfaceLayout.tv);
    expect(serverUiNavbarPosition(), NavbarPosition.top);
    expect(serverUiBottomBarTabs(4), 6, reason: 'clamped to 6');
  });

  test('the example: type scale on TV only, bar fill, fades, ratings', () {
    _on(InterfaceLayout.phone);
    serverUiApplyTheme(_appleTvTheme());
    expect(serverUiTypeScale(), 1);
    expect(
      serverUiBottomBarSurface(Colors.grey, const Color(0xFF0A0A0C)),
      Color.alphaBlend(const Color(0xB81C1C1F), const Color(0xFF0A0A0C)),
    );
    expect(serverUiTopBarFadesEdges(), isTrue);
    expect(serverUiMediaBarInlineRatings(), isTrue);
  });

  test('a theme card with no padding clears the slide dots', () {
    expect(serverUiInfoCardClearsDots(EdgeInsets.zero, 24), 38);
    // A card that pads itself already clears them.
    expect(serverUiInfoCardClearsDots(const EdgeInsets.all(16), 24), 24);
  });

  testWidgets('the top bar fades its ends only while it has more that way', (
    tester,
  ) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 200,
            height: 40,
            child: ServerUiEdgeFade(
              child: SingleChildScrollView(
                controller: controller,
                scrollDirection: Axis.horizontal,
                child: const SizedBox(width: 600, height: 40),
              ),
            ),
          ),
        ),
      ),
    );
    // Metrics arrive after layout; the fade follows a frame later.
    await tester.pump();
    await tester.pump();
    expect(find.byType(ShaderMask), findsOneWidget);
    // Wide enough to show it all: no fade.
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 200,
            height: 40,
            child: ServerUiEdgeFade(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: const SizedBox(width: 100, height: 40),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.byType(ShaderMask), findsNothing);
  });
}

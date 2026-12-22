// Pass 4 (the UI audit's P0s) as plain style values: buttons, focus, the
// per-state ink, offline, row order and the type scale. Each is stock when
// the theme leaves it out.

import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/server_ui/layout/action_sheet.dart';
import 'package:moonfin/server_ui/layout/card_badges.dart';
import 'package:moonfin/server_ui/layout/detail_look.dart';
import 'package:moonfin/server_ui/layout/media_bar_scrim.dart';
import 'package:moonfin/server_ui/layout/unreachable.dart';
import 'package:moonfin/server_ui/server_ui_endpoint_rows.dart';
import 'package:moonfin/server_ui/theme/server_ui_focus.dart';
import 'package:moonfin/server_ui/theme/server_ui_style.dart';
import 'package:moonfin/server_ui/theme/server_ui_theme.dart';
import 'package:moonfin/server_ui/theme/server_ui_tokens.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:moonfin_design/moonfin_design.dart';

Map<String, Object?> _appleTvTheme() =>
    (jsonDecode(
              File(
                'docs/server-driven-ui/example-appletv-theme.json',
              ).readAsStringSync(),
            )
            as Map<String, Object?>)['theme']
        as Map<String, Object?>;

DioException _dio(DioExceptionType type, [int? status]) => DioException(
  requestOptions: RequestOptions(path: '/x'),
  type: type,
  response: status == null
      ? null
      : Response(requestOptions: RequestOptions(path: '/x'), statusCode: status),
);

void main() {
  tearDown(() => serverUiApplyTheme(null));

  test('stock: every new value is off without a theme', () {
    expect(serverUiTypeScale(), 1);
    expect(serverUiMediaBarArrows(), isTrue);
    expect(serverUiMediaBarPlainDots(), isFalse);
    expect(serverUiCardFadeIn(), Duration.zero);
    expect(serverUiDetailLook().buttons, isNull);
    expect(
      ServerUiStyle.active.value.resolve('button', variant: 'secondary').forState(focused: true),
      ServerUiComponentStyle.none,
    );
  });

  test('the Apple TV example turns them on', () {
    // Its type scale is for TV ({"tv": 1.15}).
    PlatformDetection.setInterfaceLayout(InterfaceLayout.tv);
    addTearDown(
      () => PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic),
    );
    serverUiApplyTheme(_appleTvTheme());
    expect(serverUiTypeScale(), 1.15);
    expect(serverUiMediaBarArrows(), isFalse);
    expect(serverUiMediaBarPlainDots(), isTrue);
    expect(serverUiCardFadeIn(), const Duration(milliseconds: 180));
    final buttons = serverUiDetailLook().buttons!;
    expect(buttons.max, 2);
    expect(buttons.sheet, isTrue);

    final secondary = ServerUiStyle.active.value.resolve('button', variant: 'secondary');
    expect(secondary.monochrome, isTrue);
    final focused = secondary.forState(focused: true);
    expect(focused.background, const Color(0xFFFFFFFF));
    expect(focused.foreground, const Color(0xFF111111));
    expect(focused.scale, 1.05);
    expect(focused.shadow!.blurRadius, 22);
    expect(secondary.forState().scale, isNull);

    final lift = serverUiFocusLift()!;
    expect(lift.scale, 1.08);
    expect(lift.hasRing, isFalse);
    expect(lift.pressScale, 0.96);
    expect(lift.pressBrighten, 0.12);
  });

  test('typography.scale is read in range and is not a text step', () {
    final t = ServerUiTokens.fromTheme({
      'tokens': {
        'typography': {
          'scale': 1.2,
          'body': {'size': 15},
        },
      },
    });
    expect(t.typeScale, 1.2);
    expect(t.typography.containsKey('scale'), isFalse);
    expect(t.typography['body']!.size, 15);
    expect(
      ServerUiTokens.fromTheme({
        'tokens': {
          'typography': {'scale': 3},
        },
      }).typeScale,
      1,
    );
  });

  test('a white focused fill never keeps white ink', () {
    // The accent becomes white; the base theme's focused ink was its old
    // accent too, so it would turn white on white.
    final base = ThemeRegistry.active;
    final spec = serverUiDeriveSpec(
      base,
      ServerUiTokens.fromTheme({
        'tokens': {
          'colors': {'accent': '#FFFFFF', 'buttonFocused': '#FFFFFF'},
        },
      }),
    );
    final fill = spec.colors.buttonFocused;
    final ink = spec.colors.onButtonFocused;
    expect(fill.computeLuminance(), greaterThan(0.9));
    expect(ink.computeLuminance(), lessThan(0.2));
  });

  test('Material buttons take the secondary focused look', () {
    serverUiApplyTheme(_appleTvTheme());
    final theme = serverUiThemeData(ThemeData.dark());
    final style = theme.outlinedButtonTheme.style!;
    expect(
      style.backgroundColor!.resolve({WidgetState.focused}),
      const Color(0xFFFFFFFF),
    );
    expect(
      style.foregroundColor!.resolve({WidgetState.focused}),
      const Color(0xFF111111),
    );
    expect(style.side!.resolve({WidgetState.focused}), BorderSide.none);
    expect(theme.textButtonTheme.style, isNotNull);
  });

  test('a row keeps the order first shown', () {
    expect(serverUiKeepOrder(['c', 'a', 'b'], null), ['c', 'a', 'b']);
    expect(serverUiKeepOrder(['c', 'a', 'd', 'b'], ['a', 'b', 'c']), [
      'a',
      'b',
      'c',
      'd',
    ]);
    // Dropped titles leave; the rest stay put.
    expect(serverUiKeepOrder(['c', 'a'], ['a', 'b', 'c']), ['a', 'c']);
  });

  test('which errors mean the server is unreachable', () {
    expect(
      serverUiIsUnreachable(_dio(DioExceptionType.connectionError)),
      isTrue,
    );
    expect(
      serverUiIsUnreachable(_dio(DioExceptionType.connectionTimeout)),
      isTrue,
    );
    expect(
      serverUiIsUnreachable(_dio(DioExceptionType.badResponse, 404)),
      isTrue,
    );
    expect(
      serverUiIsUnreachable(_dio(DioExceptionType.badResponse, 502)),
      isTrue,
    );
    expect(
      serverUiIsUnreachable(_dio(DioExceptionType.badResponse, 500)),
      isFalse,
    );
    expect(serverUiIsUnreachable(Exception('x')), isFalse);
  });

  testWidgets('the action sheet picks an action with OK and closes on Back', (
    tester,
  ) async {
    serverUiApplyTheme(_appleTvTheme());
    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            ctx = context;
            return const SizedBox.expand();
          },
        ),
      ),
    );
    final picked = serverUiShowActionSheet(
      ctx,
      title: 'Opening presents',
      actions: const [
        (icon: Icons.favorite_border, label: 'Favourite'),
        (icon: Icons.playlist_add, label: 'Add to Playlist'),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.byType(ServerUiActionSheet), findsOneWidget);
    expect(find.byType(BackdropFilter), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(await picked, 1);
    expect(find.byType(ServerUiActionSheet), findsNothing);
  });

  testWidgets('OK dips and brightens a focused card, then lets go', (
    tester,
  ) async {
    serverUiApplyTheme(_appleTvTheme());
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: ServerUiPress(
            active: true,
            radius: BorderRadius.zero,
            child: SizedBox(width: 100, height: 100),
          ),
        ),
      ),
    );
    double scale() =>
        tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale;
    expect(scale(), 1);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(scale(), 0.96);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(scale(), 1);
  });
}

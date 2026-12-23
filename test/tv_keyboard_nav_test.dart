// The TV keyboard's remote navigation and the add-server dialog's keyboard
// handling, as found on a 1080p Android TV: Up moves to what is directly
// above, the platform's keyboard gets its keys, and the dialog stays on
// screen above the in-app keyboard and comes back down when it closes.

import 'package:custom_tv_text_field/custom_tv_text_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/auth/models/server.dart';
import 'package:moonfin/auth/repositories/server_repository.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/screens/auth/add_server_dialog.dart';
import 'package:moonfin/ui/theme/app_theme.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Repo extends Mock implements ServerRepository {}

const _frame = Duration(milliseconds: 300);

Future<void> _key(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pump(_frame);
}

/// The docked URL keyboard on its own, as the overlay draws it.
Widget _dockedKeyboard(KeyboardController controller, FocusNode node) {
  controller
    ..style = KeyboardStyle.docked
    ..show();
  return MaterialApp(
    home: Scaffold(
      body: CustomKeyboard(
        keyboardController: controller,
        focusNode: node,
        inputPurpose: InputPurpose.url,
        holdsKeys: true,
      ),
    ),
  );
}

/// The centre of the on-screen chip or key that shows [label].
Offset _centreOf(WidgetTester tester, String label) =>
    tester.getCenter(find.text(label, findRichText: true).first);

void main() {
  const chips = [
    'https://',
    'http://',
    'www.',
    'jellyfin',
    '.com',
    '.org',
    '.net',
    ':8096',
    '/',
  ];

  group('in-app keyboard, Up and Down', () {
    testWidgets('Up from a key goes to the key above it, not to a chip', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1920, 1080);
      addTearDown(tester.view.reset);
      final controller = KeyboardController();
      final node = FocusNode();
      await tester.pumpWidget(_dockedKeyboard(controller, node));
      await tester.pump(_frame);

      // Opens on q. Down twice to the third row (z), Up once: a.
      await _key(tester, LogicalKeyboardKey.arrowDown);
      await _key(tester, LogicalKeyboardKey.arrowDown);
      await _key(tester, LogicalKeyboardKey.arrowUp);
      await _key(tester, LogicalKeyboardKey.select);
      expect(controller.text, 'a');

      // Up again lands on q, still a key.
      await _key(tester, LogicalKeyboardKey.arrowUp);
      await _key(tester, LogicalKeyboardKey.select);
      expect(controller.text, 'aq');
    });

    testWidgets('Up from the top row picks the chip right above the key', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1920, 1080);
      addTearDown(tester.view.reset);
      final controller = KeyboardController();
      final node = FocusNode();
      await tester.pumpWidget(_dockedKeyboard(controller, node));
      await tester.pump(_frame);

      // Right along the top row to o.
      for (var i = 0; i < 8; i++) {
        await _key(tester, LogicalKeyboardKey.arrowRight);
      }
      final o = _centreOf(tester, 'o').dx;
      String? nearest;
      var best = double.infinity;
      for (final chip in chips) {
        final finder = find.text(chip, findRichText: true);
        if (finder.evaluate().isEmpty) continue;
        final rect = tester.getRect(finder.first);
        final d = o >= rect.left - 12 && o <= rect.right + 12
            ? -1.0
            : (rect.center.dx - o).abs();
        if (d < best) {
          best = d;
          nearest = chip;
        }
      }
      expect(nearest, isNot(chips.first));

      await _key(tester, LogicalKeyboardKey.arrowUp);
      await _key(tester, LogicalKeyboardKey.select);
      expect(controller.text, nearest);
    });

    testWidgets('Down from a chip lands on the key under it', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      addTearDown(tester.view.reset);
      final controller = KeyboardController();
      final node = FocusNode();
      await tester.pumpWidget(_dockedKeyboard(controller, node));
      await tester.pump(_frame);

      // From q up to its chip, then right to the fifth chip.
      await _key(tester, LogicalKeyboardKey.arrowUp);
      for (var i = 0; i < 4; i++) {
        await _key(tester, LogicalKeyboardKey.arrowRight);
      }
      final chipX = _centreOf(tester, '.com').dx;
      await _key(tester, LogicalKeyboardKey.arrowDown);
      await _key(tester, LogicalKeyboardKey.select);
      final typed = controller.text;
      expect(typed, hasLength(1));
      final keyX = _centreOf(tester, typed).dx;
      // Under the chip: closer to it than a key's width.
      expect((keyX - chipX).abs(), lessThan(60));
    });

    testWidgets('keys still reach the keyboard when focus slips off it', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1920, 1080);
      addTearDown(tester.view.reset);
      final controller = KeyboardController();
      final node = FocusNode();
      await tester.pumpWidget(_dockedKeyboard(controller, node));
      await tester.pump(_frame);
      expect(node.hasFocus, isTrue);

      // A route's focus restore or a stray request takes focus elsewhere;
      // directional traversal must not get the remote's keys.
      node.unfocus();
      await tester.pump(_frame);
      expect(node.hasFocus, isFalse);

      await _key(tester, LogicalKeyboardKey.arrowDown);
      await _key(tester, LogicalKeyboardKey.select);
      expect(controller.text, 'a');
      expect(node.hasFocus, isTrue);
    });
  });

  group('add-server dialog on a TV', () {
    late AppLocalizations l10n;

    setUpAll(() async {
      l10n = await AppLocalizations.delegate.load(const Locale('en'));
    });

    setUp(() async {
      await GetIt.instance.reset();
      SharedPreferences.setMockInitialValues({});
      final store = PreferenceStore();
      await store.init();
      GetIt.instance.registerSingleton<UserPreferences>(UserPreferences(store));
      ThemeRegistry.setActiveById(ThemeRegistry.moonfinId);
      PlatformDetection.setInterfaceLayout(InterfaceLayout.tv);
    });

    tearDown(() async {
      PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
      CustomTVTextField.isKeyboardVisibleNotifier.value = false;
      await GetIt.instance.reset();
    });

    Future<TextEditingController> open(
      WidgetTester tester,
      KeyboardStyle style,
    ) async {
      // A 1080p Android TV at density 320.
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await GetIt.instance<UserPreferences>().set(
        UserPreferences.keyboardStyle,
        style,
      );
      final repo = _Repo();
      when(() => repo.servers).thenReturn([
        Server(
          id: 'a',
          name: 'Den',
          address: 'http://den.local:8096',
          version: '10.11.0',
          serverType: ServerType.jellyfin,
          dateAdded: DateTime(2026),
        ),
      ]);
      final controller = TextEditingController(text: 'http://');
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.buildTheme(ThemeRegistry.active),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showAddServerDialog(
                  context: context,
                  controller: controller,
                  serverRepo: repo,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pump(_frame);
      await tester.pump(_frame);
      return controller;
    }

    Rect dialogRect(WidgetTester tester) =>
        tester.getRect(find.byType(AddServerDialog));

    Rect panelRect(WidgetTester tester) => tester.getRect(
      find
          .descendant(
            of: find.byType(AddServerDialog),
            matching: find.byType(ConstrainedBox),
          )
          .first,
    );

    testWidgets('the dialog stays on screen over the in-app keyboard and '
        'comes back down when it closes', (tester) async {
      await open(tester, KeyboardStyle.docked);
      await tester.pump(_frame);
      final before = panelRect(tester);

      await _key(tester, LogicalKeyboardKey.select);
      await tester.pump(_frame);
      await tester.pump(_frame);
      expect(find.byType(CustomKeyboard), findsOneWidget);
      expect(CustomKeyboard.shownHeight.value, greaterThan(100));
      final up = panelRect(tester);
      final screen = tester.view.physicalSize.height / 2;
      expect(up.top, greaterThanOrEqualTo(0), reason: 'whole on screen');
      expect(up.bottom, lessThanOrEqualTo(screen));
      expect(up.top, lessThan(before.top), reason: 'moved up');

      // Back closes the keyboard; the dialog settles where it started.
      await _key(tester, LogicalKeyboardKey.escape);
      await tester.pump(_frame);
      await tester.pump(_frame);
      expect(find.byType(CustomKeyboard), findsNothing);
      expect(CustomKeyboard.shownHeight.value, 0);
      expect(CustomTVTextField.isKeyboardVisibleNotifier.value, isFalse);
      expect(panelRect(tester).top, moreOrLessEquals(before.top, epsilon: 3));
      expect(dialogRect(tester), isNotNull);
    });

    testWidgets('the dialog comes back down when the keyboard closes itself', (tester) async {
      await open(tester, KeyboardStyle.docked);
      final before = panelRect(tester);
      await _key(tester, LogicalKeyboardKey.select);
      await tester.pump(_frame);
      expect(find.byType(CustomKeyboard), findsOneWidget);
      // The keyboard closing on its own (Done, a chip that submits).
      tester
          .widget<CustomKeyboard>(find.byType(CustomKeyboard))
          .keyboardController
          .hide(false);
      await tester.pump(_frame);
      await tester.pump(_frame);
      await tester.pump(_frame);
      expect(CustomTVTextField.isKeyboardVisibleNotifier.value, isFalse);
      expect(panelRect(tester).top, moreOrLessEquals(before.top, epsilon: 3));
    });

    testWidgets('the platform keyboard gets its keys and its text', (
      tester,
    ) async {
      final controller = await open(tester, KeyboardStyle.native);
      await _key(tester, LogicalKeyboardKey.select);
      await tester.pump(_frame);
      final field = tester.state<CustomTVTextFieldState>(
        find.byType(CustomTVTextField),
      );
      expect(field.isSystemImeActive, isTrue);
      expect(tester.testTextInput.hasAnyClients, isTrue);

      // The keyboard's text lands in the field.
      tester.testTextInput.enterText('http://den.local');
      await tester.pump(_frame);
      expect(controller.text, 'http://den.local');

      // Its keys aren't taken by the dialog: backspace, space and Enter
      // are text, and none of them closes the keyboard.
      for (final key in [
        LogicalKeyboardKey.backspace,
        LogicalKeyboardKey.space,
        LogicalKeyboardKey.select,
        LogicalKeyboardKey.keyA,
      ]) {
        await tester.sendKeyDownEvent(key);
        await tester.pump();
        await tester.sendKeyUpEvent(key);
        await tester.pump(_frame);
        expect(field.isSystemImeActive, isTrue, reason: '$key');
        expect(find.byType(AddServerDialog), findsOneWidget);
      }
      expect(l10n, isNotNull);
    });

    testWidgets('the platform keyboard going away ends the session', (
      tester,
    ) async {
      await open(tester, KeyboardStyle.native);
      await _key(tester, LogicalKeyboardKey.select);
      final field = tester.state<CustomTVTextFieldState>(
        find.byType(CustomTVTextField),
      );
      tester.view.viewInsets = const FakeViewPadding(bottom: 600);
      await tester.pump(_frame);
      expect(CustomTVTextField.isKeyboardVisibleNotifier.value, isTrue);

      // Back on the remote is taken by the platform keyboard, which hides;
      // the hidden field keeps focus, so only the insets tell.
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pump(_frame);
      expect(field.isSystemImeActive, isFalse);
      expect(CustomTVTextField.isKeyboardVisibleNotifier.value, isFalse);
    });
  });

  group('clearOfKeyboard', () {
    test('no keyboard, no padding', () {
      expect(clearOfKeyboard(screen: 540, dialog: 300, keyboard: 0), 0);
    });

    test('a short dialog rises just enough to end above the keyboard', () {
      final p = clearOfKeyboard(screen: 540, dialog: 160, keyboard: 300);
      final foot = (540 - p + 160) / 2;
      expect(foot, moreOrLessEquals(540 - 300 - 16));
    });

    test('a tall dialog never leaves the top of the screen', () {
      final p = clearOfKeyboard(screen: 540, dialog: 330, keyboard: 360);
      final top = (540 - p - 330) / 2;
      expect(top, greaterThanOrEqualTo(24 - 1e-9));
    });

    test('a dialog taller than the screen gets no padding', () {
      expect(clearOfKeyboard(screen: 540, dialog: 600, keyboard: 360), 0);
    });
  });
}

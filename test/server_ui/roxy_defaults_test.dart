// Roxy presets its defaults instead of running Moonfin's setup wizard, and a
// theme may supply other defaults (`components.defaults`) that stand in only
// until the user picks their own.

import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/server_ui/theme/server_ui_theme.dart';
import 'package:moonfin/ui/screens/setup/setup_wizard_gate.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeClient implements MediaServerClient {
  @override
  String get baseUrl => 'http://server';

  @override
  String? get userId => 'user';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late UserPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'pref_last_server_id': 'http://server',
      'pref_last_user_id': 'user',
    });
    final store = PreferenceStore();
    await store.init();
    prefs = UserPreferences(store);
  });

  tearDown(() {
    serverUiApplyTheme(null);
    PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
  });

  test('a fresh sign-in skips the setup wizard', () {
    final gate = SetupWizardGate(prefs);
    // Every question is still unanswered...
    expect(gate.remainingSteps(), isNotEmpty);
    // ...and the wizard doesn't run anyway.
    expect(gate.shouldRun(_FakeClient()), isFalse);
  });

  test('a deliberate re-run from settings still runs it', () {
    final gate = SetupWizardGate(prefs)..beginRerun();
    expect(gate.shouldRun(_FakeClient()), isTrue);
  });

  test('without a theme the app keeps its own defaults', () {
    expect(
      prefs.get(UserPreferences.homeRowsStyle),
      UserPreferences.homeRowsStyle.defaultValue,
    );
  });

  test(
    'a theme supplies defaults, per form factor, until the user picks',
    () async {
      PlatformDetection.setInterfaceLayout(InterfaceLayout.tv);
      serverUiApplyTheme({
        'components': {
          'defaults': {
            'homeRows': {'tv': 'v2', 'mobile': 'v1'},
            'detailStyle': 'classic',
            'mediaBar': 'banner',
            'topBarStyle': 'tabline',
            'bottomBarStyle': 'nonsense',
          },
        },
      });
      expect(prefs.get(UserPreferences.homeRowsStyle), HomeRowsStyle.v2);
      expect(
        prefs.get(UserPreferences.detailScreenStyle),
        DetailScreenStyle.classic,
      );
      expect(
        prefs.get(UserPreferences.mediaBarMode),
        UserPreferences.mediaBarModeBanner,
      );
      expect(prefs.get(UserPreferences.topNavbarStyle), TopNavbarStyle.tabline);
      // An unknown name keeps the app's default.
      expect(
        prefs.get(UserPreferences.bottomNavbarStyle),
        UserPreferences.bottomNavbarStyle.defaultValue,
      );

      // The user's own choice wins.
      await prefs.set(UserPreferences.homeRowsStyle, HomeRowsStyle.carousel);
      expect(prefs.get(UserPreferences.homeRowsStyle), HomeRowsStyle.carousel);
    },
  );
}

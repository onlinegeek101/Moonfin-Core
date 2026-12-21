// Pass 6: the screens before Home wear the last seen manifest theme, else the
// bundled Roxy theme (assets/server_ui/signin-theme.json), and their look is
// plain style values under `components.signIn`.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/server_ui/signin/signin_look.dart';
import 'package:moonfin/server_ui/theme/server_ui_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, Object?> _json(String path) =>
    jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await GetIt.instance.reset();
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    GetIt.instance.registerSingleton<PreferenceStore>(store);
    await serverUiLoadSignInDefault();
  });

  tearDown(() {
    serverUiApplyTheme(null);
    debugSignInThemeOverride = null;
  });

  test('the bundled default is a theme block in the manifest schema', () {
    final bundled = _json('assets/server_ui/signin-theme.json')['theme']
        as Map<String, Object?>;
    expect(serverUiSignInTheme(), bundled);
    expect((bundled['components'] as Map)['signIn'], isA<Map>());
  });

  test('stock pages while no theme is applied', () {
    serverUiApplyTheme(null);
    expect(ServerUiSignInLook.current(), isNull);
    expect(serverUiSignInInk(), isNull);
  });

  test('the bundled look: burgundy, gold and cream', () {
    serverUiApplyTheme(serverUiSignInTheme());
    final look = ServerUiSignInLook.current()!;
    expect(look.gradient, const [Color(0xFF74162B), Color(0xFF3A0714)]);
    expect(look.accent, const Color(0xFFD4A64A));
    expect(look.text, const Color(0xFFF3E6C8));
    expect(look.primary, const Color(0xFFF3E6C8));
    expect(look.onPrimary, const Color(0xFF3A0714));
    expect(look.code, const Color(0xFFF3E6C8));
    expect(look.art, isNull);
  });

  test('the last manifest theme wins, for its server then any server', () {
    final appleTv = _json('docs/server-driven-ui/example-appletv-theme.json')[
        'theme'] as Map<String, Object?>;
    serverUiRememberSignInTheme('a', appleTv);
    expect(serverUiSignInTheme(serverId: 'a'), appleTv);
    expect(serverUiSignInTheme(serverId: 'b'), appleTv);
    expect(serverUiSignInTheme(), appleTv);

    final other = {
      'tokens': {
        'colors': {'background': '#000000'},
      },
    };
    serverUiRememberSignInTheme('b', other);
    expect(serverUiSignInTheme(serverId: 'a'), appleTv);
    expect(serverUiSignInTheme(serverId: 'b'), other);
    expect(serverUiSignInTheme(), other);

    debugForgetSignInLook();
    expect(serverUiSignInTheme(serverId: 'a'), isNot(appleTv));
  });

  test('a theme without a signIn block still gets a look from its tokens', () {
    serverUiApplyTheme({
      'tokens': {
        'colors': {
          'background': '#101010',
          'surface': '#202020',
          'text': '#FAFAFA',
          'accent': '#FF8800',
        },
      },
    });
    final look = ServerUiSignInLook.current()!;
    expect(look.gradient, const [Color(0xFF202020), Color(0xFF101010)]);
    expect(look.primary, const Color(0xFFFF8800));
    expect(look.text, const Color(0xFFFAFAFA));
  });

  test('signIn values are clamped and the art follows the last banner', () {
    serverUiRememberSignInArt('https://example.invalid/art.jpg');
    serverUiApplyTheme({
      'components': {
        'signIn': {
          'code': {'size': 400, 'spacing': -5},
          'title': {'size': 40},
          'blur': 12,
          'dim': 0.3,
        },
      },
    });
    final look = ServerUiSignInLook.current()!;
    expect(look.codeSize, 96);
    expect(look.codeSpacing, 0);
    expect(look.titleSize, 40);
    expect(look.blur, 12);
    expect(look.dim, 0.3);
    expect(look.art, 'https://example.invalid/art.jpg');

    serverUiApplyTheme({
      'components': {
        'signIn': {'art': false},
      },
    });
    expect(ServerUiSignInLook.current()!.art, isNull);
  });
}

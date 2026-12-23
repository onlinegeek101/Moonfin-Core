// The screens before Home: the server list, adding a server, Who's watching
// and Sign In (Quick Connect, Password, an error, the approved code), on a
// TV and a phone. With TV_SHOTS_DIR set they're written under
// `<TV_SHOTS_DIR>/<device>/`. SIGNIN_LOOK picks the look: "stock" (no
// manifest, the bundled default) or "cached" (an Apple TV manifest the
// device saw before, and the banner art it last showed).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin/auth/models/server.dart';
import 'package:moonfin/auth/models/user.dart';
import 'package:moonfin/auth/repositories/server_repository.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/auth/store/authentication_store.dart';
import 'package:moonfin/data/preview/sample_catalog.dart';
import 'package:moonfin/data/preview/sample_server.dart';
import 'package:moonfin/data/repositories/offline_repository.dart';
import 'package:moonfin/data/services/media_server_client_factory.dart';
import 'package:moonfin/data/services/pending_rating_store.dart';
import 'package:moonfin/data/services/storage_path_service.dart';
import 'package:moonfin/preview/preview_session.dart';
import 'package:moonfin/server_ui/server_ui_controller.dart';
import 'package:moonfin/server_ui/server_ui_manifest.dart';
import 'package:moonfin/server_ui/signin/signin_look.dart';
import 'package:moonfin/server_ui/theme/server_ui_theme.dart';
import 'package:moonfin/ui/navigation/destinations.dart';
import 'package:moonfin/ui/screens/home/home_screen.dart';
import 'package:server_core/server_core.dart';

import 'tv_harness.dart';

/// Quick Connect that hands out a code and is approved when [approve] is
/// set; passwords are always wrong.
class _Auth implements AuthApi {
  bool approve = false;

  @override
  Future<Map<String, dynamic>> initiateQuickConnect() async => {
    'Code': '485191',
    'Secret': 'secret',
  };

  @override
  Future<Map<String, dynamic>> checkQuickConnect(String secret) async => {
    'Authenticated': approve,
  };

  @override
  Future<Map<String, dynamic>> authenticateByName(String u, String p) =>
      Future.error(
        DioException(
          requestOptions: RequestOptions(path: '/Users/AuthenticateByName'),
          type: DioExceptionType.badResponse,
          response: Response(
            requestOptions: RequestOptions(path: '/Users/AuthenticateByName'),
            statusCode: 401,
          ),
        ),
      );

  @override
  Future<bool> authorizeQuickConnect(String code, {String? userId}) async =>
      true;

  // Never completes: the shots stop at the approved code.
  @override
  Future<Map<String, dynamic>> authenticateWithQuickConnect(String secret) =>
      Completer<Map<String, dynamic>>().future;

  @override
  Future<void> logout() async {}
}

class _Client extends SampleMediaServerClient {
  _Client(super.catalog, this.auth)
    : super(
        deviceInfo: GetIt.instance<DeviceInfo>(),
        storagePath: GetIt.instance<StoragePathService>(),
        pendingRatings: GetIt.instance<PendingRatingStore>(),
        offlineRepo: GetIt.instance<OfflineRepository>(),
      );

  final _Auth auth;

  @override
  AuthApi get authApi => auth;
}

enum SignInDevice { tv, phone }

Future<void> shootSignIn(
  WidgetTester tester,
  SignInDevice device, {
  required bool cached,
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
  final phone = device == SignInDevice.phone ? PhoneProfile.motoGPower : null;
  final app = await startTvApp(
    tester,
    sampleManifest(TvLook.appleTv),
    phone: phone,
    waitForHome: false,
  );
  for (var i = 0; i < 60 && find.byType(HomeScreen).evaluate().isEmpty; i++) {
    await app.settle(rounds: 1);
  }
  debugPrint('[signin] home shown: ${find.byType(HomeScreen).evaluate().isNotEmpty}');
  await app.settle(rounds: 10);
  // Before sign-in there is no manifest; the cached look is the one the
  // device saved from the last one it saw.
  ServerUiController.instance.debugUseManifest(null);
  serverUiApplyTheme(null);
  if (cached) {
    final theme =
        (jsonDecode(
                  File(
                    'docs/server-driven-ui/example-appletv-theme.json',
                  ).readAsStringSync(),
                )
                as Map)['theme']
            as Map<String, Object?>;
    debugSignInThemeOverride = theme;
    // The banner art Home last showed (images don't load from the sample
    // server here, so a local still stands in).
    serverUiRememberSignInArt(
      File(
        'test/server_ui/tv_screens/fixtures/home-video-2019-a-16x9.jpg',
      ).absolute.path,
    );
  } else {
    // The bundled look, with no remembered art behind it.
    debugForgetSignInLook();
  }
  // SIGNIN_BEFORE=1 keeps the stock pages, for the before shots: an empty
  // theme is no look.
  if (Platform.environment['SIGNIN_BEFORE'] == '1') {
    debugSignInThemeOverride = const {};
  }
  final art = GetIt.instance<PreferenceStore>().getString(
    'server_ui_signin_art',
  );
  debugPrint('[signin] remembered art: $art');
  // Signed out, the controller puts the sign-in theme on. The harness stays
  // signed in (Home's rows need the session), so the test pins a manifest
  // that carries that theme instead, which nothing replaces.
  final pinned = Map<String, Object?>.of(sampleManifest(TvLook.appleTv))
    ..['theme'] = serverUiSignInTheme(serverId: sampleServerId);
  ServerUiController.instance.debugUseManifest(
    ServerUiManifest.tryParse(jsonEncode(pinned)),
  );
  await app.settle(rounds: 4);
  debugPrint('[signin] look on: ${ServerUiSignInLook.current() != null}');
  final auth = _Auth();
  final catalog = await tester.runAsync(loadSampleCatalog);
  GetIt.instance<MediaServerClientFactory>().putClient(
    sampleServerId,
    _Client(catalog!, auth),
  );
  final dir = '${device.name}${cached ? '-cached' : ''}';

  // The server list's checks can drop the sample server (its address is
  // not real), so it is put back before each screen that needs it.
  Future<void> ensureServer() => tester.runAsync(() async {
    final store = GetIt.instance<AuthenticationStore>();
    if (store.getServers().every((s) => s.id != sampleServerId)) {
      await store.putServer(
        Server(
          id: sampleServerId,
          name: 'holonet',
          address: sampleServerAddress,
          version: '10.11.0',
          serverType: ServerType.jellyfin,
          dateAdded: DateTime(2026),
        ),
      );
      await store.putUser(
        PrivateUser(
          id: sampleUserId,
          name: 'TJ',
          serverId: sampleServerId,
          accessToken: 'sample',
          lastUsed: DateTime(2026),
        ),
      );
    }
    await GetIt.instance<ServerRepository>().loadStoredServers();
  });

  await ensureServer();
  await app.go(Destinations.serverSelect);
  await app.settle(rounds: 20);
  await app.shot(dir, '01-servers');

  await ensureServer();
  await app.go('${Destinations.server}?serverId=$sampleServerId');
  await app.settle(rounds: 20);
  await app.shot(dir, '03-whos-watching');

  await ensureServer();
  await app.go('${Destinations.login}?serverId=$sampleServerId');
  await app.settle(rounds: 4, ms: 50);
  await app.shot(dir, '04-signin-loading');
  await app.settle(rounds: 20);
  await app.shot(dir, '05-signin-quick-connect');

  // Approved: the code turns into a check, then Home fades in.
  auth.approve = true;
  await app.settle(rounds: 30, ms: 200);
  await app.shot(dir, '06-signin-approved');

  await ensureServer();
  await app.go('${Destinations.login}?serverId=$sampleServerId');
  await app.settle(rounds: 20);
  final password = find.text('Password');
  if (password.evaluate().isNotEmpty) {
    await tester.tap(password.first, warnIfMissed: false);
    await app.settle(rounds: 10);
  }
  await app.shot(dir, '07-signin-password');
  final field = find.byType(TextField);
  if (field.evaluate().isNotEmpty) {
    await tester.enterText(field.first, 'tj');
    await app.settle(rounds: 2);
  }
  final signIn = find.text('Sign In');
  if (signIn.evaluate().length > 1) {
    await tester.tap(signIn.last, warnIfMissed: false);
    await app.settle(rounds: 10);
  }
  await app.shot(dir, '08-signin-error');

  // Adding a server, from the server list.
  await app.go(Destinations.serverSelect);
  await app.settle(rounds: 20);
  final add = find.textContaining('Add');
  if (add.evaluate().isNotEmpty) {
    await tester.tap(add.first, warnIfMissed: false);
    await app.settle(rounds: 20);
  }
  await app.shot(dir, '02-add-server');
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await app.settle(rounds: 6);

  if (overflows.isNotEmpty) {
    debugPrint('[$dir] overflows:\n  ${overflows.toSet().join('\n  ')}');
  }
  debugSignInThemeOverride = null;
  await tearDownTvApp(tester);
  FlutterError.onError = reportError;
}

void main() {
  final look = Platform.environment['SIGNIN_LOOK'];
  for (final device in SignInDevice.values) {
    for (final cached in [false, true]) {
      if (look == 'stock' && cached) continue;
      if (look == 'cached' && !cached) continue;
      testWidgets('sign-in screens, ${device.name}, '
          '${cached ? 'cached look' : 'bundled look'}', (tester) async {
        await shootSignIn(tester, device, cached: cached);
      });
    }
  }
}

// Renders the real app on a 1920x1080 TV against the bundled sample library,
// with a fixed manifest, the app's own fonts and local artwork, so its
// screens can be screenshotted and their layout checked frame by frame.
//
// Screenshots are written only when TV_SHOTS_DIR is set, e.g.
//   TV_SHOTS_DIR=/tmp/shots flutter test test/server_ui/tv_screens
// Without it the same screens render and are checked, nothing is written.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/auth/store/authentication_store.dart';
import 'package:moonfin/data/database/offline_database.dart';
import 'package:moonfin/data/offline/offline_catalog.dart';
import 'package:moonfin/data/preview/sample_catalog.dart';
import 'package:moonfin/data/repositories/offline_repository.dart';
import 'package:moonfin/data/services/connectivity_service.dart';
import 'package:moonfin/data/services/pending_rating_store.dart';
import 'package:moonfin/data/services/recent_searches_store.dart';
import 'package:moonfin/data/services/storage_path_service.dart';
import 'package:moonfin/di/modules/app_module.dart';
import 'package:moonfin/di/modules/auth_module.dart';
import 'package:moonfin/di/modules/preference_module.dart';
import 'package:moonfin/di/modules/server_module.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/preference_constants.dart'
    show PlaybackEnginePreference;
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/preview/preview_mode.dart';
import 'package:moonfin/preview/preview_session.dart';
import 'package:moonfin/server_ui/motion/motion_tokens.dart';
import 'package:moonfin/server_ui/server_ui_controller.dart';
import 'package:moonfin/server_ui/server_ui_endpoint_rows.dart';
import 'package:moonfin/server_ui/server_ui_http.dart';
import 'package:moonfin/server_ui/server_ui_manifest.dart';
import 'package:moonfin/server_ui/theme/server_ui_style.dart';
import 'package:moonfin/server_ui/theme/server_ui_theme.dart';
import 'package:moonfin/ui/navigation/app_router.dart';
import 'package:moonfin/ui/screens/home/home_screen.dart';
import 'package:moonfin/ui/theme/app_theme.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:moonfin/util/tv_ui_scale.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:playback_core/playback_core.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The sample library with real (CC) stills, read from disk.
const sampleLibrary = 'web/preview/library.json';

/// `MaterialApp.builder` as app.dart wraps routes on a TV: the theme's text
/// scale on the panel's MediaQuery, then the design canvas inside it, so the
/// app reads the canvas size. (test/support's tvAppBuilder nests them the
/// other way round, which hands screens the panel's size.)
Widget _tvAppBuilder(BuildContext context, Widget? child) => MediaQuery(
  data: MediaQuery.of(context)
      .copyWith(textScaler: TextScaler.linear(ThemeRegistry.active.textScale)),
  child: TvUiScale(child: child ?? const SizedBox.shrink()),
);

/// Where screenshots go, or null to write none.
String? get shotsDir {
  final dir = Platform.environment['TV_SHOTS_DIR'];
  return dir == null || dir.isEmpty ? null : dir;
}

/// Ids in [sampleLibrary].
abstract final class SampleIds {
  static const sintel = '3ea15c012f91f32e3cf9bdc68a7bda35';
  static const bigBuckBunny = '83673628fa563410149c1b36066d04b4';
  static const elephantsDream = 'f2093ff2ee20dbb4c66cdb36138a0ad4';
  static const cosmos = '6bac6d3b6bc8eb6815b35584edac0848';
  static const spring = '22c8204f77cd15fc33e23ff1780e3015';
  static const coffeeRun = 'd10d895e72f6c8fc37d1eefc01c7fd6c';
  static const spriteFright = '0d602346674c5cafa47548281a0538f0';
  static const charge = '3cd2f68200a4a2f0aebce51733d62bfd';
  static const wingIt = '96f6ef10821bcf150e11c15979227aa7';
  static const hero = '7aae0316ea83decbfa9aae3e57212c52';
  static const glassHalf = '9f57ea1e20432503842bc3a7bcac156e';
  static const dweebs = '27f384ddb529ea65a58a89ad4749d97d';
  static const singularity = 'bf875083cb76d9213d2df7762a7ae915';
  static const sita = '395e3de46cd964533add512d4fde8ae0';
  static const caminandes = '3f1b4a9801b930a8ebcb2fe1aac17bab';
  static const movies = [
    elephantsDream,
    bigBuckBunny,
    sintel,
    cosmos,
    glassHalf,
    dweebs,
    hero,
    spring,
    coffeeRun,
    spriteFright,
    charge,
    wingIt,
    singularity,
    sita,
  ];
}

/// The looks screenshots are taken in.
enum TvLook {
  /// The manifest with no `theme`: the stock app.
  stock,

  /// docs/server-driven-ui/example-manifest.json's theme.
  roxy,

  /// docs/server-driven-ui/example-appletv-theme.json's theme.
  appleTv,
}

Map<String, Object?> _readJson(String path) =>
    jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;

/// The example manifest with pages, a detail rule and a search answer URL the
/// sample library can fill, in [look].
Map<String, Object?> sampleManifest(TvLook look) {
  final m = _readJson('docs/server-driven-ui/example-manifest.json');
  m['pages'] = {
    'home': {
      'title': 'Home',
      'layout': {'template': 'heroRows'},
      'mediaBar': {'heightFraction': 0.72, 'peek': true},
      'sections': [
        {'type': 'row', 'variant': 'resume'},
        {'kind': 'endpoint', 'url': '/Test/Rows/picks', 'title': 'Staff Picks'},
        {'type': 'row', 'variant': 'latestmedia'},
      ],
    },
    'home-videos': {
      'title': 'Home Videos',
      'layout': {'template': 'rows'},
      'sections': [
        {'kind': 'endpoint', 'url': '/Test/Rows/family', 'title': 'Family'},
        {'kind': 'endpoint', 'url': '/Test/Rows/trips', 'title': 'Trips'},
      ],
    },
    'movies': {
      'title': 'Movies',
      'mediaBar': {
        'heightFraction': 0.6,
        'peek': true,
        'itemTypes': ['Movie'],
      },
      'sections': [
        {'kind': 'endpoint', 'url': '/Test/Rows/picks', 'title': 'Trending'},
      ],
    },
    'shows': {
      'title': 'Shows',
      'sections': [
        {'type': 'row', 'variant': 'nextup'},
      ],
    },
  };
  m['detail'] = [
    {
      'id': 'netflix-streaming',
      'match': {
        'itemTypes': ['Movie'],
      },
      'hide': ['trailer', 'version', 'download'],
      'actions': [
        {
          'id': 'netflix',
          'type': 'launch',
          'label': 'Play on Netflix',
          'icon': 'streaming',
          'primary': true,
          'style': {'variant': 'primary'},
          'provider': 'netflix',
          'fallbackUri': 'https://www.netflix.com/title/{{id}}',
        },
      ],
    },
  ];
  m.remove('detailContent');
  m.remove('providerLinksUrl');
  (m['search'] as Map)['answerUrl'] = '/Test/SearchAnswer';
  (m['search'] as Map).remove('suggestionsUrl');
  switch (look) {
    case TvLook.stock:
      m.remove('theme');
    case TvLook.roxy:
      break;
    case TvLook.appleTv:
      m['theme'] = _readJson(
        'docs/server-driven-ui/example-appletv-theme.json',
      )['theme'];
      // tvOS: a tall banner with the first row's artwork peeking at the bottom.
      ((m['pages'] as Map)['home'] as Map)['mediaBar'] = {
        'heightFraction': 0.74,
        'peek': true,
      };
  }
  return m;
}

/// The test endpoints the sample manifest names.
Object? sampleEndpoint(RequestOptions o) {
  final path = o.uri.path;
  if (path.endsWith('/Test/Rows/picks')) {
    return {
      'rows': [
        {
          'title': 'Staff Picks',
          'itemIds': [
            SampleIds.spriteFright,
            SampleIds.charge,
            SampleIds.wingIt,
            SampleIds.hero,
            SampleIds.spring,
            SampleIds.coffeeRun,
            SampleIds.glassHalf,
            SampleIds.singularity,
            SampleIds.dweebs,
          ],
        },
      ],
    };
  }
  if (path.endsWith('/Test/Rows/family')) {
    return {
      'rows': [
        {
          'title': 'Family',
          'itemIds': [
            SampleIds.coffeeRun,
            SampleIds.dweebs,
            SampleIds.spring,
            SampleIds.bigBuckBunny,
            SampleIds.hero,
            SampleIds.charge,
          ],
        },
      ],
    };
  }
  if (path.endsWith('/Test/Rows/trips')) {
    return {
      'rows': [
        {
          'title': 'Trips',
          'itemIds': [
            SampleIds.cosmos,
            SampleIds.sintel,
            SampleIds.elephantsDream,
            SampleIds.sita,
            SampleIds.wingIt,
            SampleIds.glassHalf,
          ],
        },
      ],
    };
  }
  if (path.endsWith('/Test/SearchAnswer')) {
    return {
      'sections': [
        {
          'type': 'answer',
          'text':
              'Short, funny animated films from your library: all under '
              'fifteen minutes and fine for the whole family.',
        },
        {
          'type': 'row',
          'title': 'From your library',
          'itemIds': [
            SampleIds.spriteFright,
            SampleIds.coffeeRun,
            SampleIds.dweebs,
            SampleIds.wingIt,
            SampleIds.charge,
            SampleIds.bigBuckBunny,
          ],
        },
        {
          'type': 'chips',
          'items': [
            {'label': 'Only shorts', 'q': 'animated shorts'},
            {'label': 'Something longer', 'q': 'animated feature films'},
          ],
        },
      ],
    };
  }
  return null;
}

/// Answers the manifest's endpoints from [routes], after [delay].
class FakeServerUiAdapter implements HttpClientAdapter {
  FakeServerUiAdapter(this.routes);

  final Object? Function(RequestOptions) routes;
  Duration delay = Duration.zero;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    final body = routes(options);
    if (body == null) return ResponseBody.fromString('', 404);
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// Nothing is playing, and the screens only look.
class _Playback extends Fake implements PlaybackManager {
  @override
  final PlayerState state = PlayerState();

  @override
  final QueueService queueService = QueueService();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Future<void> _registerApp() async {
  final getIt = GetIt.instance;
  final store = PreferenceStore();
  await store.init();
  getIt.registerSingleton<DeviceInfo>(
    const DeviceInfo(
      id: 'dev',
      name: 'test',
      appName: 'Moonfin',
      appVersion: '0.0.0',
    ),
  );
  registerPreferenceModule(store);
  getIt.registerLazySingleton(() => RecentSearchesStore(store));
  getIt.registerSingleton(StoragePathService());
  final db = OfflineDatabase(NativeDatabase.memory());
  final repo = OfflineRepository(db);
  getIt
    ..registerSingleton<OfflineDatabase>(db)
    ..registerSingleton<OfflineRepository>(repo)
    ..registerSingleton<OfflineCatalog>(OfflineCatalog(repo))
    ..registerSingleton(PendingRatingStore(store))
    ..registerSingleton(ConnectivityService());
  registerServerModule();
  registerAuthModule();
  await getIt<AuthenticationStore>().init();
  getIt
    ..registerSingleton<PlaybackManager>(_Playback())
    ..registerSingleton(PlaybackArbiter());
  registerAppModule();
}

bool _fontsLoaded = false;

/// Loads every font the app bundles (Roboto, the icon fonts, …) so text
/// draws in its real face instead of the test font's boxes.
Future<void> loadAppFonts() async {
  if (_fontsLoaded) return;
  _fontsLoaded = true;
  final manifest =
      jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final family in manifest.cast<Map<String, Object?>>()) {
    final loader = FontLoader(family['family']! as String);
    for (final font
        in (family['fonts']! as List).cast<Map<String, Object?>>()) {
      loader.addFont(rootBundle.load(font['asset']! as String));
    }
    await loader.load();
  }
  // Material asks for Roboto by name, which is in the manifest above. The
  // Flutter SDK's copy fills the weights the app doesn't bundle.
  final sdkFonts = Directory(
    '${Platform.environment['FLUTTER_ROOT'] ?? '/home/user/flutter-sdk'}'
    '/bin/cache/artifacts/material_fonts',
  );
  if (sdkFonts.existsSync()) {
    final roboto = FontLoader('Roboto');
    for (final f in sdkFonts.listSync().whereType<File>()) {
      final name = f.uri.pathSegments.last;
      if (name.startsWith('Roboto-') && !name.contains('Italic')) {
        roboto.addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())));
      }
    }
    await roboto.load();
  }
}

/// Key of the boundary the screenshots are taken from.
final shotKey = GlobalKey(debugLabel: 'tv-shot');

/// A running app on a 1920x1080 TV.
class TvApp {
  TvApp(this.tester, this.adapter, {this.dpr = 1});

  final WidgetTester tester;

  /// Device pixels per logical pixel; shots are taken at the panel's size.
  final double dpr;
  final FakeServerUiAdapter adapter;

  /// Lets real I/O (image files, fonts) and the screens' timers run.
  Future<void> settle({int rounds = 12, int ms = 100}) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(Duration(milliseconds: ms));
    }
  }

  Future<void> go(String location) async {
    appRouter.go(location);
    await tester.pump();
  }

  Future<void> push(String location) async {
    unawaited(appRouter.push(location));
    await tester.pump();
  }

  Future<void> key(LogicalKeyboardKey key, {int settleMs = 400}) async {
    await tester.sendKeyEvent(key);
    await tester.pump();
    await tester.pump(Duration(milliseconds: settleMs));
  }

  /// Writes the screen to `<shotsDir>/<sub>/<name>.png`, scaled by [scale].
  Future<File?> shot(String sub, String name, {double scale = 1}) async {
    final dir = shotsDir;
    if (dir == null) return null;
    final bytes = await capturePng(scale: scale * dpr);
    final out = File('$dir/$sub/$name.png');
    await tester.runAsync(() async {
      await out.parent.create(recursive: true);
      await out.writeAsBytes(bytes!);
    });
    return out;
  }

  Future<Uint8List?> capturePng({double scale = 1}) async {
    final boundary =
        shotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    return tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: scale);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return data!.buffer.asUint8List();
    });
  }
}

/// Starts the app signed in to the sample library on a 1920x1080 TV (at
/// [dpr] device pixels per logical pixel) with
/// [manifest], on Home. Call [tearDownTvApp] at the end.
Future<TvApp> startTvApp(
  WidgetTester tester,
  Map<String, Object?> manifest, {
  Duration endpointDelay = Duration.zero,
  bool waitForHome = true,
  double dpr = 1,
}) async {
  SharedPreferences.setMockInitialValues({});
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('com.bbflight.background_downloader'),
    (_) async => null,
  );
  PreviewMode.activate({
    'themePreview': '1',
    'profile': 'tv',
    'source': 'sample',
  });
  PlatformDetection.setInterfaceLayout(InterfaceLayout.tv);
  // Tests draw shadows as hard shapes by default; screenshots need the real
  // blur.
  debugDisableShadows = false;
  addTearDown(() => debugDisableShadows = true);
  tester.view.physicalSize = const Size(1920, 1080);
  // dpr 2 is a 1080p Android TV at density 320: 960x540 logical.
  tester.view.devicePixelRatio = dpr;
  addTearDown(() {
    tester.view.reset();
    PreviewMode.reset();
    PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
  });
  await tester.runAsync(loadAppFonts);
  await tester.runAsync(_registerApp);
  // The sample server has no stream URLs to prefetch.
  await tester.runAsync(
    () => GetIt.instance<UserPreferences>().set(
      UserPreferences.playbackEnginePreference,
      PlaybackEnginePreference.mpv,
    ),
  );
  final json = await tester.runAsync(() => File(sampleLibrary).readAsString());
  final base = Uri.parse('${Directory('web/preview').absolute.path}/');
  final catalog = SampleCatalog.fromJson(
    jsonDecode(json!) as Map<String, dynamic>,
    base,
  );
  loadSampleCatalog = () async => catalog;

  final adapter = FakeServerUiAdapter(sampleEndpoint)..delay = endpointDelay;
  debugServerUiDio = Dio()..httpClientAdapter = adapter;
  final parsed = ServerUiManifest.tryParse(jsonEncode(manifest));
  expect(parsed, isNotNull, reason: 'the test manifest parses');
  ServerUiController.instance.debugUseManifest(parsed);

  await tester.pumpWidget(
    RepaintBoundary(
      key: shotKey,
      child: ProviderScope(
        child: MotionScope.root(
          child: AnimatedBuilder(
            animation: ServerUiStyle.active,
            builder: (context, _) => MaterialApp.router(
              debugShowCheckedModeBanner: false,
              theme: serverUiThemeData(
                AppTheme.buildTheme(ThemeRegistry.active),
              ),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              builder: _tvAppBuilder,
              routerConfig: appRouter,
            ),
          ),
        ),
      ),
    ),
  );
  if (!waitForHome) return TvApp(tester, adapter, dpr: dpr);
  for (var i = 0; i < 30 && find.byType(HomeScreen).evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(find.byType(HomeScreen), findsOneWidget);
  return TvApp(tester, adapter, dpr: dpr);
}

Future<void> tearDownTvApp(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(minutes: 1));
  ServerUiController.instance.debugUseManifest(null);
  serverUiApplyTheme(null);
  MotionTokens.active.value = MotionTokens.defaults;
  debugServerUiDio = null;
  debugResetServerUiEndpointRows();
  await tester.runAsync(() => GetIt.instance<OfflineDatabase>().close());
  await GetIt.instance.reset();
}

/// Where each tracked widget sits, frame by frame, to find layout that moves
/// after its first paint without an animation.
///
/// Widgets are told apart by their element, so a row that rebuilds keeps its
/// identity and one that is replaced counts as new. Rects are in screen
/// pixels (the 1920x1080 panel, not the TV design canvas).
class LayoutTrace {
  LayoutTrace(this.tester, this.probes);

  final WidgetTester tester;

  /// Label → what to track. Every match is tracked.
  final Map<String, Finder> probes;

  /// Per frame: identity → (label, rect). A labelled widget is known by its
  /// label (and its index among widgets with that label), so a placeholder
  /// row replaced by its loaded row is still the same row; others by their
  /// element.
  final List<Map<Object, (String, Rect)>> frames = [];

  /// Each element's label, e.g. `card "Sintel"`.
  static String describe(String probe, Element e) {
    final w = e.widget;
    final text = switch (w) {
      Text(:final data?) => data,
      _ => _title(w),
    };
    return text == null ? probe : '$probe "$text"';
  }

  static String? _title(Widget w) {
    try {
      final t = (w as dynamic).title;
      if (t is String) return t;
    } catch (_) {}
    try {
      final l = (w as dynamic).label;
      if (l is String) return l;
    } catch (_) {}
    return null;
  }

  void record() {
    final frame = <Object, (String, Rect)>{};
    final seen = <String, int>{};
    for (final e in probes.entries) {
      for (final element in e.value.evaluate()) {
        final box = element.renderObject;
        if (box is! RenderBox || !box.hasSize || !box.attached) continue;
        final rect = MatrixUtils.transformRect(
          box.getTransformTo(null),
          Offset.zero & box.size,
        );
        final label = describe(e.key, element);
        final Object id = label == e.key
            ? element
            : '$label#${seen[label] = (seen[label] ?? -1) + 1}';
        frame[id] = (label, rect);
      }
    }
    frames.add(frame);
  }

  /// Pumps [count] 16 ms frames, recording each.
  Future<void> run(int count, {Future<void> Function(int frame)? each}) async {
    for (var i = 0; i < count; i++) {
      await each?.call(i);
      await tester.pump(const Duration(milliseconds: 16));
      record();
    }
  }

  /// Every move or resize between two frames over [min] px, grouped per
  /// widget into runs of consecutive moving frames. A run of one or two
  /// frames is a jump (pop-in); a longer one is an animation.
  List<String> report({double min = 2}) {
    final runs = <String>[];
    final elements = <Object>{for (final f in frames) ...f.keys};
    for (final el in elements) {
      int? start;
      var maxStep = 0.0;
      Rect? from;
      Rect? prev;
      String label = '';
      void close(int end) {
        if (start == null) return;
        final frames = end - start!;
        final kind = frames <= 2 ? 'JUMP' : 'animated';
        runs.add(
          '$kind f$start-f$end $label: ${_r(from!)} -> ${_r(prev!)} '
          '(${frames}f, max step ${maxStep.toStringAsFixed(0)}px)',
        );
        start = null;
        maxStep = 0;
      }

      for (var f = 0; f < frames.length; f++) {
        final now = frames[f][el];
        if (now == null) {
          close(f);
          prev = null;
          continue;
        }
        label = now.$1;
        final rect = now.$2;
        if (prev != null) {
          final step = [
            (rect.left - prev.left).abs(),
            (rect.top - prev.top).abs(),
            (rect.width - prev.width).abs(),
            (rect.height - prev.height).abs(),
          ].reduce((a, b) => a > b ? a : b);
          if (step > min) {
            if (start == null) {
              start = f;
              from = prev;
            }
            if (step > maxStep) maxStep = step;
          } else {
            close(f);
          }
        }
        prev = rect;
      }
      close(frames.length);
    }
    runs.sort((a, b) {
      int f(String s) => int.parse(RegExp(r'f(\d+)').firstMatch(s)!.group(1)!);
      return f(a).compareTo(f(b));
    });
    return runs;
  }

  /// The jumps alone.
  List<String> jumps({double min = 2}) => [
    for (final r in report(min: min))
      if (r.startsWith('JUMP')) r,
  ];

  static String _r(Rect r) =>
      '(${r.left.toStringAsFixed(0)},${r.top.toStringAsFixed(0)} '
      '${r.width.toStringAsFixed(0)}x${r.height.toStringAsFixed(0)})';
}

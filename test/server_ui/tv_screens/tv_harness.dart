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
import 'package:moonfin/data/offline/offline_views.dart';
import 'package:moonfin/data/preview/sample_catalog.dart';
import 'package:moonfin/data/models/media_bar_state.dart';
import 'package:moonfin/data/repositories/media_bar_repository.dart';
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
import 'package:moonfin/server_ui/signin/signin_look.dart';
import 'package:moonfin/server_ui/theme/server_ui_style.dart';
import 'package:moonfin/server_ui/theme/server_ui_theme.dart';
import 'package:moonfin/ui/navigation/app_router.dart';
import 'package:moonfin/ui/screens/home/home_screen.dart';
import 'package:moonfin/ui/widgets/navigation_layout.dart';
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
  data: MediaQuery.of(context).copyWith(
    textScaler: TextScaler.linear(
      ThemeRegistry.active.textScale * serverUiTypeScale(),
    ),
  ),
  child: PlatformDetection.isTV
      ? TvUiScale(child: child ?? const SizedBox.shrink())
      : child ?? const SizedBox.shrink(),
);

/// A phone screen: its logical size, density and system insets.
class PhoneProfile {
  const PhoneProfile(this.name, this.size, this.dpr, this.padding);

  final String name;

  /// Logical pixels.
  final Size size;
  final double dpr;

  /// Status bar and gesture bar, in logical pixels.
  final EdgeInsets padding;

  /// A moto g power (2025): 1080x2388 at 420 dpi, gesture navigation.
  static const motoGPower = PhoneProfile(
    'moto-412x915',
    Size(1080 / 2.625, 2388 / 2.625),
    2.625,
    EdgeInsets.only(top: 32, bottom: 24),
  );

  /// The common small Android phone.
  static const small = PhoneProfile(
    'small-360x800',
    Size(360, 800),
    3,
    EdgeInsets.only(top: 28, bottom: 24),
  );
}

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

/// Home videos: Jellyfin `Video` items, camcorder frames with no poster,
/// logo, rating or genres, titled by date and event, tagged, and filed in
/// one folder per event. Added to [sampleLibrary] by [addHomeVideos].
abstract final class HomeVideos {
  static const birthdayEvent = 'a1b2c3d4e5f60718293a4b5c6d7e8f90';
  static const lakeEvent = 'b2c3d4e5f60718293a4b5c6d7e8f9001';
  static const cake = 'c3d4e5f60718293a4b5c6d7e8f900112';
  static const presents = 'd4e5f60718293a4b5c6d7e8f90011223';
  static const backyard = 'e5f60718293a4b5c6d7e8f9001122334';
  static const dock = 'f60718293a4b5c6d7e8f900112233445';
  static const canoe = '0718293a4b5c6d7e8f90011223344556';
  static const sunset = '18293a4b5c6d7e8f9001122334455667';
  static const birthday = [cake, presents, backyard];
  static const lake = [dock, canoe, sunset];
  static const all = [...birthday, ...lake];
}

const _fixtures = '../../test/server_ui/tv_screens/fixtures';

/// Adds the [HomeVideos] (a 640x480 4:3 camcorder frame, a 1280x720 16:9
/// one) and their event folders to the sample library JSON.
void addHomeVideos(Map<String, dynamic> library) {
  final items = library['items'] as List;
  final images = library['images'] as Map;
  // A home videos library, as Jellyfin names it, holding the event folders.
  (library['views'] as List).add({
    'Id': OfflineViews.videos,
    'Name': 'Home Videos',
    'Type': 'CollectionFolder',
    'CollectionType': 'homevideos',
    'IsFolder': true,
    'ImageTags': <String, String>{},
    'BackdropImageTags': <String>[],
  });
  final template = Map<String, dynamic>.from(
    items.firstWhere((i) => i['Id'] == SampleIds.hero) as Map,
  );
  void folder(String id, String name, int year) {
    items.add({
      'Name': name,
      'Id': id,
      'Type': 'Folder',
      'IsFolder': true,
      'ProductionYear': year,
      'ImageTags': <String, String>{},
      'BackdropImageTags': <String>[],
    });
  }

  void video(
    String id,
    String name,
    String date,
    String parent,
    String frame,
    double aspect,
    List<String> tags,
    String overview,
  ) {
    items.add({
      ...template,
      'Name': name,
      'Id': id,
      'Type': 'Video',
      'ParentId': parent,
      'SortName': name.toLowerCase(),
      'PremiereDate': '${date}T12:00:00.0000000Z',
      'ProductionYear': int.parse(date.substring(0, 4)),
      'Overview': overview,
      'Taglines': <String>[],
      'Genres': <String>[],
      'GenreItems': <Object>[],
      'Studios': <Object>[],
      'People': <Object>[],
      'Tags': tags,
      'OfficialRating': null,
      'CommunityRating': null,
      'PrimaryImageAspectRatio': aspect,
      'ImageTags': {'Primary': 'hv$id'.substring(0, 32)},
      'BackdropImageTags': <String>[],
      'UserData': {
        'PlaybackPositionTicks': 0,
        'PlayCount': 0,
        'IsFavorite': false,
        'Played': false,
        'Key': id,
        'ItemId': id,
      },
    });
    images[id] = {'Primary': '$_fixtures/$frame'};
  }

  folder(HomeVideos.birthdayEvent, "TJ's 7th birthday", 1997);
  folder(HomeVideos.lakeEvent, 'Lake weekend', 2019);
  video(
    HomeVideos.cake,
    "May 9, 1997 - TJ's 7th birthday",
    '1997-05-09',
    HomeVideos.birthdayEvent,
    'home-video-1997-a-4x3.jpg',
    4 / 3,
    ['Birthday', 'Family'],
    'Candles, the cake Grandma made, and everyone singing a little off key '
        'in the back garden.',
  );
  video(
    HomeVideos.presents,
    'May 9, 1997 - Opening presents',
    '1997-05-09',
    HomeVideos.birthdayEvent,
    'home-video-1997-b-4x3.jpg',
    4 / 3,
    ['Birthday', 'Family'],
    'The bike, finally, and the long wait for Dad to find the right '
        'screwdriver.',
  );
  video(
    HomeVideos.backyard,
    'May 10, 1997 - Backyard games',
    '1997-05-10',
    HomeVideos.birthdayEvent,
    'home-video-1997-a-4x3.jpg',
    4 / 3,
    ['Birthday'],
    'Water balloons the morning after.',
  );
  video(
    HomeVideos.dock,
    'July 4, 2019 - Off the dock',
    '2019-07-04',
    HomeVideos.lakeEvent,
    'home-video-2019-a-16x9.jpg',
    16 / 9,
    ['Holiday', 'Summer'],
    'Everyone jumping off the dock before the fireworks.',
  );
  video(
    HomeVideos.canoe,
    'July 5, 2019 - Canoe race',
    '2019-07-05',
    HomeVideos.lakeEvent,
    'home-video-2019-b-16x9.jpg',
    16 / 9,
    ['Holiday', 'Summer'],
    'Three canoes, one winner, and a lot of splashing.',
  );
  video(
    HomeVideos.sunset,
    'July 6, 2019 - Last night at the lake',
    '2019-07-06',
    HomeVideos.lakeEvent,
    'home-video-2019-a-16x9.jpg',
    16 / 9,
    ['Holiday'],
    'Sparklers on the beach as the sun goes down.',
  );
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
      'layout': {'template': 'heroRows'},
      'mediaBar': {
        'heightFraction': 0.72,
        'peek': true,
        'itemTypes': ['Video'],
      },
      'sections': [
        {
          'kind': 'endpoint',
          'url': '/Test/Rows/family',
          'title': 'Family',
          'itemTypes': ['Video'],
        },
        {
          'kind': 'endpoint',
          'url': '/Test/Rows/trips',
          'title': 'Trips',
          'itemTypes': ['Video'],
        },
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
      'layout': {'template': 'heroRows'},
      // A page that picks its own banner titles, like Home Videos.
      'mediaBar': {
        'heightFraction': 0.72,
        'peek': true,
        'itemTypes': ['Series'],
      },
      'sections': [
        {'type': 'row', 'variant': 'nextup'},
        {'kind': 'endpoint', 'url': '/Test/Rows/picks', 'title': 'Popular'},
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
  // Home videos: the example's rule, on the sample's event folders (its
  // libraryIds stand for a real server's home videos library).
  final homeVideoRule = Map<String, Object?>.from(
    (m['detailContent'] as List).first as Map,
  );
  homeVideoRule['match'] = {
    'itemTypes': ['Video'],
  };
  m['detailContent'] = [homeVideoRule];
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
      // The same height on the home videos page, so a page switch keeps the
      // rows where they are.
      for (final page in ['home-videos', 'shows']) {
        (((m['pages'] as Map)[page] as Map)['mediaBar']
                as Map)['heightFraction'] =
            0.74;
      }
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
        {'title': 'Family', 'itemIds': HomeVideos.birthday},
      ],
    };
  }
  if (path.endsWith('/Test/Rows/trips')) {
    return {
      'rows': [
        {'title': 'Trips', 'itemIds': HomeVideos.lake},
      ],
    };
  }
  // detailContent's "More from this year" for a home video.
  final year = RegExp(r'/Curator/HomeVideos/Year/(\d+)').firstMatch(path);
  if (year != null) {
    final exclude = o.uri.queryParameters['exclude'];
    final ids = year.group(1) == '1997' ? HomeVideos.birthday : HomeVideos.lake;
    return {
      'rows': [
        {
          'title': 'More from ${year.group(1)}',
          'itemIds': [
            for (final id in ids)
              if (id != exclude) id,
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
  getIt
    ..unregister<MediaBarRepository>()
    ..registerLazySingleton<MediaBarRepository>(
      () => _SlowBarRepository(getIt(), getIt()),
    );
}

/// How long the banner takes to find its titles; a real server takes a
/// second or more, the sample library none.
Duration barDelay = Duration.zero;

class _SlowBarRepository extends MediaBarRepository {
  _SlowBarRepository(MediaServerClient client, UserPreferences prefs)
    : super(client, prefs);

  @override
  Future<MediaBarState> loadItems() async {
    if (barDelay > Duration.zero) await Future<void>.delayed(barDelay);
    return super.loadItems();
  }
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
  PhoneProfile? phone,
  Map<String, Object> prefs = const {},
}) async {
  SharedPreferences.setMockInitialValues({...prefs});
  if (phone != null) dpr = phone.dpr;
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('com.bbflight.background_downloader'),
    (_) async => null,
  );
  PreviewMode.activate({
    'themePreview': '1',
    'profile': phone == null ? 'tv' : 'mobile',
    'source': 'sample',
  });
  PlatformDetection.setInterfaceLayout(
    phone == null ? InterfaceLayout.tv : InterfaceLayout.phone,
  );
  // Tests draw shadows as hard shapes by default; screenshots need the real
  // blur.
  debugDisableShadows = false;
  addTearDown(() => debugDisableShadows = true);
  tester.view.physicalSize = phone == null
      ? const Size(1920, 1080)
      : phone.size * phone.dpr;
  // dpr 2 is a 1080p Android TV at density 320: 960x540 logical.
  tester.view.devicePixelRatio = dpr;
  if (phone != null) {
    final insets = FakeViewPadding(
      top: phone.padding.top * dpr,
      bottom: phone.padding.bottom * dpr,
    );
    tester.view.padding = insets;
    tester.view.viewPadding = insets;
  }
  addTearDown(() {
    tester.view.reset();
    PreviewMode.reset();
    PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
  });
  await tester.runAsync(loadAppFonts);
  await tester.runAsync(serverUiLoadSignInDefault);
  await tester.runAsync(_registerApp);
  // A static the layout reads once; each test sets its own position.
  NavigationLayout.positionNotifier.value =
      NavigationLayout.sanitizeNavbarPosition(
        GetIt.instance<UserPreferences>().get(UserPreferences.navbarPosition),
      );
  // The sample server has no stream URLs to prefetch.
  await tester.runAsync(
    () => GetIt.instance<UserPreferences>().set(
      UserPreferences.playbackEnginePreference,
      PlaybackEnginePreference.mpv,
    ),
  );
  final json = await tester.runAsync(() => File(sampleLibrary).readAsString());
  final base = Uri.parse('${Directory('web/preview').absolute.path}/');
  final library = jsonDecode(json!) as Map<String, dynamic>;
  addHomeVideos(library);
  final catalog = SampleCatalog.fromJson(library, base);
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

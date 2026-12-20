import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/auth/repositories/session_repository.dart';
import 'package:moonfin/auth/repositories/user_repository.dart';
import 'package:moonfin/data/repositories/item_mutation_repository.dart';
import 'package:moonfin/data/repositories/mdblist_repository.dart';
import 'package:moonfin/data/repositories/offline_repository.dart';
import 'package:moonfin/data/repositories/tmdb_repository.dart';
import 'package:moonfin/data/services/plugin_sync_service.dart';
import 'package:moonfin/data/services/row_data_source.dart';
import 'package:moonfin/data/viewmodels/item_detail_view_model.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/seerr_preferences.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/server_ui/detail/detail_content_loader.dart';
import 'package:moonfin/server_ui/detail/detail_content_rules.dart';
import 'package:moonfin/server_ui/detail/detail_content_scope.dart';
import 'package:moonfin/server_ui/detail/detail_content_views.dart';
import 'package:moonfin/ui/screens/detail/item_detail_screen.dart';
import 'package:moonfin/ui/theme/app_theme.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:playback_core/playback_core.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Client extends Mock implements MediaServerClient {}

class _ItemsApi extends Mock implements ItemsApi {}

class _UserLibraryApi extends Mock implements UserLibraryApi {}

class _ImageApi extends Mock implements ImageApi {}

class _PluginSync extends Mock implements PluginSyncService {}

class _SessionRepository extends Mock implements SessionRepository {}

class _PlaybackManager extends Mock implements PlaybackManager {}

class _OfflineRepository extends Mock implements OfflineRepository {}

class _QueueService extends Mock implements QueueService {}

// The Classic page lays the server's detail content over its own sections:
// hidden stock rows drop out of the focus chain, server rows and text join
// it, and `order` decides where everything sits.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Client client;
  late _ItemsApi itemsApi;
  late UserPreferences prefs;

  setUp(() async {
    await GetIt.instance.reset();
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    prefs = UserPreferences(store);
    client = _Client();
    itemsApi = _ItemsApi();
    final userLibrary = _UserLibraryApi();
    when(() => userLibrary.supportsNumericUserRatings).thenReturn(false);
    final plugin = _PluginSync();
    when(() => plugin.seerrAvailable).thenReturn(false);
    when(() => plugin.tmdbPersonLinksAvailable).thenReturn(false);
    GetIt.instance.registerSingleton<PluginSyncService>(plugin);
    GetIt.instance.registerSingleton<UserPreferences>(prefs);
    GetIt.instance.registerSingleton<UserRepository>(UserRepository());
    GetIt.instance.registerSingleton<PlaybackManager>(_PlaybackManager());
    GetIt.instance.registerSingleton<OfflineRepository>(_OfflineRepository());
    when(() => GetIt.instance<PlaybackManager>().queueService)
        .thenReturn(_QueueService());
    when(() => GetIt.instance<OfflineRepository>().getItem(any()))
        .thenAnswer((_) async => null);
    final seerrStore = PreferenceStore();
    await seerrStore.init();
    GetIt.instance.registerSingleton<SeerrPreferences>(
      SeerrPreferences(seerrStore, _SessionRepository()),
    );
    when(() => client.itemsApi).thenReturn(itemsApi);
    when(() => client.userLibraryApi).thenReturn(userLibrary);
    final imageApi = _ImageApi();
    when(
      () => imageApi.getChapterImageUrl(
        any(),
        index: any(named: 'index'),
        maxWidth: any(named: 'maxWidth'),
        tag: any(named: 'tag'),
      ),
    ).thenReturn('');
    when(
      () => imageApi.getPrimaryImageUrl(
        any(),
        maxWidth: any(named: 'maxWidth'),
        maxHeight: any(named: 'maxHeight'),
        tag: any(named: 'tag'),
      ),
    ).thenReturn('');
    when(() => client.imageApi).thenReturn(imageApi);
    when(() => client.baseUrl).thenReturn('http://test-server');
    when(() => client.userId).thenReturn('user-1');
    when(() => client.serverType).thenReturn(ServerType.jellyfin);
    GetIt.instance.registerSingleton<RowDataSource>(RowDataSource(client));
    GetIt.instance.registerSingleton<MediaServerClient>(client);
    PlatformDetection.setTvMode(true);
  });

  tearDown(() async {
    PlatformDetection.setTvMode(false);
    await GetIt.instance.reset();
  });

  ItemDetailViewModel movie() {
    final raw = <String, dynamic>{
      'Id': 'item-1',
      'Name': 'Movie title',
      'Type': 'Movie',
      'ParentId': 'folder-1',
      'ProviderIds': const {},
      'Chapters': const [
        {'StartPositionTicks': 0, 'Name': 'Opening'},
      ],
      'People': const [
        {'Name': 'Director', 'Type': 'Director', 'Id': 'person-1'},
        {'Name': 'Lead', 'Type': 'Actor', 'Id': 'person-2'},
      ],
    };
    when(() => itemsApi.getItem('item-1')).thenAnswer((_) async => raw);
    when(
      () => itemsApi.getItem(
        'item-1',
        mediaSourceId: any(named: 'mediaSourceId'),
      ),
    ).thenAnswer((_) async => raw);
    when(
      () => itemsApi.getItems(
        parentId: 'folder-1',
        sortBy: any(named: 'sortBy'),
        sortOrder: any(named: 'sortOrder'),
        limit: any(named: 'limit'),
        fields: any(named: 'fields'),
        enableTotalRecordCount: any(named: 'enableTotalRecordCount'),
      ),
    ).thenAnswer(
      (_) async => {
        'Items': [
          {'Id': 'item-1', 'Name': 'Movie title', 'Type': 'Movie'},
          {'Id': 'sib-1', 'Name': 'Sibling', 'Type': 'Movie'},
        ],
      },
    );
    return ItemDetailViewModel(
      itemId: 'item-1',
      client: client,
      mutations: ItemMutationRepository(client),
      mdbListRepository: MdbListRepository(client, TmdbRepository(client)),
      tmdbRepository: TmdbRepository(client),
    );
  }

  Future<void> pump(WidgetTester tester, Object? rulesJson) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final vm = movie();
    await vm.load();
    final content = ServerUiDetailContent(client: client, itemId: 'item-1');
    addTearDown(content.dispose);
    final play = FocusNode(debugLabel: 'play');
    addTearDown(play.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildTheme(ThemeRegistry.active),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: serverUiDetailScopeForTesting(
            content: content,
            item: vm.item!,
            rules: ServerUiDetailContentRule.parseAll(rulesJson),
            builder: (_) => classicDetailContentForTesting(
              viewModel: vm,
              prefs: prefs,
              initialFocusNode: play,
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    play.requestFocus();
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<String?> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    return FocusManager.instance.primaryFocus?.debugLabel;
  }

  testWidgets('server sections join the chain in the server order', (
    tester,
  ) async {
    await pump(tester, [
      {
        'match': {'itemTypes': ['Movie']},
        'hide': ['people'],
        'sections': [
          {'id': 'why', 'type': 'text', 'title': 'Why', 'body': 'Because {{name}}.'},
          {
            'id': 'event',
            'type': 'row',
            'variant': 'collection',
            'props': {'id': '{{parentId}}', 'title': 'Same event'},
          },
          {'type': 'facts', 'props': {'facts': [{'label': 'Kind', 'value': '{{type}}'}]}},
        ],
        'order': ['why', 'chapters', 'event'],
      },
    ]);

    expect(find.byType(DetailCastRow), findsNothing);
    expect(find.text('Because Movie title.'), findsOneWidget);
    expect(find.text('Same event'), findsOneWidget);

    expect(await press(tester, LogicalKeyboardKey.arrowDown), 'serverUi:why');
    expect(
      await press(tester, LogicalKeyboardKey.arrowDown),
      'detailFirstChapter',
    );
    expect(
      await press(tester, LogicalKeyboardKey.arrowDown),
      'serverUi:event',
    );
    expect(
      await press(tester, LogicalKeyboardKey.arrowDown),
      'detailMovieMetadata',
    );
    expect(
      await press(tester, LogicalKeyboardKey.arrowDown),
      'serverUi:facts:2',
    );
    expect(find.byType(ServerUiDetailFactsView), findsOneWidget);
    expect(find.text('Kind  Movie', findRichText: true), findsOneWidget);
    expect(
      await press(tester, LogicalKeyboardKey.arrowUp),
      'detailMovieMetadata',
    );
  });

  testWidgets('a rule for another type leaves the page stock', (tester) async {
    await pump(tester, [
      {
        'match': {'itemTypes': ['Video']},
        'hide': ['cast', 'chapters'],
        'sections': [
          {'id': 'why', 'type': 'text', 'body': 'Nope'},
        ],
      },
    ]);
    expect(find.byType(DetailCastRow), findsOneWidget);
    expect(find.byType(DetailChaptersRow), findsOneWidget);
    expect(find.text('Nope'), findsNothing);
  });
}

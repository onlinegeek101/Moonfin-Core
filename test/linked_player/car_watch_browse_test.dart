import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/data/services/linked_player/linked_player_controller.dart';
import 'package:moonfin/data/services/linked_player/linked_player_protocol.dart';
import 'package:moonfin/data/services/linked_player/linked_player_receiver.dart';
import 'package:moonfin/data/services/linked_player/linked_player_store.dart';
import 'package:moonfin/playback/car_watch_browse.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_nearby.dart';

class _MockClient extends Mock implements MediaServerClient {}

class _MockItemsApi extends Mock implements ItemsApi {}

const _group = 'android.media.browse.CONTENT_STYLE_GROUP_TITLE_HINT';
const _download = 'android.media.extra.DOWNLOAD_STATUS';
const _status = 'android.media.extra.PLAYBACK_STATUS';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final getIt = GetIt.instance;
  late LinkedPlayerReceiver receiver;
  late LinkedPlayerController controller;
  late _MockClient client;
  late _MockItemsApi items;

  setUp(() async {
    await getIt.reset();
    SharedPreferences.setMockInitialValues(const {});
    final prefsStore = PreferenceStore();
    await prefsStore.init();
    final prefs = UserPreferences(prefsStore);
    final store = LinkedPlayerStore(prefs);
    await store.save(
      const PairedLinkedPlayer(deviceId: 'car', name: 'Sienna', code: 'C0DE'),
    );
    getIt
      ..registerSingleton(prefs)
      ..registerSingleton(store);

    final air = FakeAir();
    receiver = LinkedPlayerReceiver(
      link: FakeNearbyLink(air),
      pairingCode: () => 'C0DE',
      handleCommand: (_) async {},
      readState: () => const LinkedState(),
      loadCatalog: () async => [
        {'Id': 'moana', 'Name': 'Moana', 'Type': 'Movie'},
      ],
      stateInterval: const Duration(hours: 1),
    );
    await receiver.start(name: 'Sienna', deviceId: 'car');
    controller = LinkedPlayerController(
      link: FakeNearbyLink(air),
      controllerName: 'dash',
      findTimeout: const Duration(seconds: 1),
      connectTimeout: const Duration(seconds: 1),
    );
    getIt.registerSingleton(controller);

    client = _MockClient();
    items = _MockItemsApi();
    when(() => client.itemsApi).thenReturn(items);
    when(
      () => items.getResumeItems(
        mediaTypes: any(named: 'mediaTypes'),
        limit: any(named: 'limit'),
        fields: any(named: 'fields'),
      ),
    ).thenAnswer(
      (_) async => {
        'Items': [
          {
            'Id': 'moana',
            'Name': 'Moana',
            'Type': 'Movie',
            'UserData': {'PlayedPercentage': 40.0},
          },
        ],
      },
    );
    when(
      () => items.getNextUp(
        limit: any(named: 'limit'),
        enableResumable: any(named: 'enableResumable'),
        fields: any(named: 'fields'),
      ),
    ).thenAnswer(
      (_) async => {
        'Items': [
          {
            'Id': 'ep2',
            'Name': 'Rabbit Day',
            'Type': 'Episode',
            'SeriesName': 'Pooh',
            'ParentIndexNumber': 1,
            'IndexNumber': 2,
          },
        ],
      },
    );
  });

  tearDown(() async {
    await receiver.stop();
    await controller.dispose();
    await getIt.reset();
  });

  test('a player page has its downloads, Up Next and Browse tiles', () async {
    final page = await CarWatchBrowse().children(CarWatchBrowse.tabId, client);
    final groups = [for (final i in page) i.extras?[_group]];
    expect(groups, [
      'On Sienna',
      'Up Next',
      'Up Next',
      'Browse',
      'Browse',
      'Browse',
    ]);

    final downloaded = page.first;
    expect(downloaded.id, 'lp|car|moana');
    expect(downloaded.extras?[_download], 2);

    // Up Next marks what's already on the car and shows progress.
    final resume = page[1];
    expect(resume.extras?[_download], 2);
    expect(resume.extras?[_status], 1);

    // An episode poster reads under its show's name.
    expect(page[2].title, 'Pooh');
    expect(page[2].artist, 'S1 E2 · Rabbit Day');

    expect(page.skip(3).map((i) => i.id), [
      'lpcat|car|movies',
      'lpcat|car|shows',
      'lpcat|car|favorites',
    ]);
  });

  test('Movies opens on new and unwatched shelves, then letters', () async {
    when(
      () => items.getItems(
        recursive: any(named: 'recursive'),
        includeItemTypes: any(named: 'includeItemTypes'),
        isFavorite: any(named: 'isFavorite'),
        filters: any(named: 'filters'),
        sortBy: any(named: 'sortBy'),
        sortOrder: any(named: 'sortOrder'),
        nameStartsWith: any(named: 'nameStartsWith'),
        nameLessThan: any(named: 'nameLessThan'),
        limit: any(named: 'limit'),
        fields: any(named: 'fields'),
        enableImageTypes: any(named: 'enableImageTypes'),
        imageTypeLimit: any(named: 'imageTypeLimit'),
      ),
    ).thenAnswer(
      (_) async => {
        'Items': [
          {'Id': 'frozen', 'Name': 'Frozen', 'Type': 'Movie'},
        ],
      },
    );
    final page = await CarWatchBrowse().children('lpcat|car|movies', client);
    final groups = [for (final i in page) i.extras?[_group]].toSet();
    expect(groups, {'Recently Added', 'Not Watched Yet', 'Browse by Letter'});
    expect(page.last.id, 'lpcat|car|movies|Z');

    final letter = await CarWatchBrowse().children(
      'lpcat|car|movies|F',
      client,
    );
    expect(letter.single.id, 'lp|car|frozen');
    verify(
      () => items.getItems(
        recursive: true,
        includeItemTypes: const ['Movie'],
        isFavorite: null,
        filters: null,
        sortBy: 'SortName',
        sortOrder: 'Ascending',
        nameStartsWith: 'F',
        nameLessThan: null,
        limit: any(named: 'limit'),
        fields: any(named: 'fields'),
        enableImageTypes: any(named: 'enableImageTypes'),
        imageTypeLimit: any(named: 'imageTypeLimit'),
      ),
    ).called(1);
  });

  group('voice search', () {
    void searchReturns(List<Map<String, dynamic>> found) {
      when(
        () => items.getItems(
          searchTerm: any(named: 'searchTerm'),
          includeItemTypes: any(named: 'includeItemTypes'),
          recursive: any(named: 'recursive'),
          limit: any(named: 'limit'),
          fields: any(named: 'fields'),
          enableImageTypes: any(named: 'enableImageTypes'),
          imageTypeLimit: any(named: 'imageTypeLimit'),
        ),
      ).thenAnswer((_) async => {'Items': found});
    }

    test('"play Moana on Sienna" sends Moana to Sienna', () async {
      searchReturns([
        {'Id': 'm2', 'Name': 'Moana 2', 'Type': 'Movie'},
        {'Id': 'moana', 'Name': 'Moana (2016)', 'Type': 'Movie'},
      ]);
      expect(
        await CarWatchBrowse().voiceMatch('Moana on Sienna', client),
        'lp|car|moana',
      );
      verify(
        () => items.getItems(
          searchTerm: 'moana',
          includeItemTypes: any(named: 'includeItemTypes'),
          recursive: any(named: 'recursive'),
          limit: any(named: 'limit'),
          fields: any(named: 'fields'),
          enableImageTypes: any(named: 'enableImageTypes'),
          imageTypeLimit: any(named: 'imageTypeLimit'),
        ),
      ).called(1);
    });

    test('a weak match is left to music', () async {
      searchReturns([
        {'Id': 'x', 'Name': 'The Best of Moana Songs', 'Type': 'Video'},
      ]);
      expect(await CarWatchBrowse().voiceMatch('moana', client), isNull);
    });

    test('search results list videos for Sienna', () async {
      searchReturns([
        {'Id': 'frozen', 'Name': 'Frozen', 'Type': 'Movie'},
        {'Id': 'pooh', 'Name': 'Pooh', 'Type': 'Series'},
      ]);
      final found = await CarWatchBrowse().search('fro', client);
      expect(found.map((i) => i.id), ['lp|car|frozen', 'lpseries|car|pooh']);
      expect(found.first.extras?[_group], 'On Sienna');
    });
  });

  test('titles drop a trailing year; partly watched shows time left', () async {
    expect(CarWatchBrowse.displayTitle('Moana (2016)'), 'Moana');
    expect(CarWatchBrowse.displayTitle('1917'), '1917');
    when(
      () => items.getResumeItems(
        mediaTypes: any(named: 'mediaTypes'),
        limit: any(named: 'limit'),
        fields: any(named: 'fields'),
      ),
    ).thenAnswer(
      (_) async => {
        'Items': [
          {
            'Id': 'bb',
            'Name': 'Bird Box (2018)',
            'Type': 'Movie',
            'ProductionYear': 2018,
            'RunTimeTicks': 72000000000,
            'UserData': {'PlaybackPositionTicks': 18000000000},
          },
        ],
      },
    );
    final page = await CarWatchBrowse().children(CarWatchBrowse.tabId, client);
    final bb = page.firstWhere((i) => i.id == 'lp|car|bb');
    expect(bb.title, 'Bird Box');
    expect(bb.artist, '90 min left');
  });

  test('with no server only the downloads show', () async {
    final page = await CarWatchBrowse().children(CarWatchBrowse.tabId, null);
    expect(page.map((i) => i.id), ['lp|car|moana']);
  });

  test('Watch ids cover every level', () {
    for (final id in [
      'tab|watch',
      'lpdev|car',
      'lpcat|car|movies',
      'lpseries|car|s1',
      'lp|car|x',
    ]) {
      expect(CarWatchBrowse.isWatchId(id), isTrue, reason: id);
    }
  });
}

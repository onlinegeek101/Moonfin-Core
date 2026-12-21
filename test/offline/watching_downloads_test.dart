import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/data/database/offline_database.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/models/download_source.dart';
import 'package:moonfin/data/repositories/offline_repository.dart';
import 'package:moonfin/data/services/auto_download_service.dart';
import 'package:moonfin/data/services/watching_download_planner.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'auto_download_test_support.dart';

AggregatedItem movie(String id, {int size = 100}) => AggregatedItem(
  id: id,
  serverId: server,
  rawData: {
    'Id': id,
    'Type': 'Movie',
    'Name': 'Movie $id',
    'UserData': {'Played': false},
    'MediaSources': [
      {'Id': 'src-$id', 'Size': size},
    ],
  },
);

void main() {
  group('planWatchingDownloads', () {
    WatchingDownloadPlan plan({
      List<AggregatedItem> resume = const [],
      List<AggregatedItem> nextUp = const [],
      Map<String, List<AggregatedItem>> episodes = const {},
      int ahead = 3,
      Set<String> downloaded = const {},
      Set<String> inFlight = const {},
      Map<String, String?> owned = const {},
      int? budget,
      bool complete = true,
      String? playing,
      Set<String> kept = const {},
    }) => planWatchingDownloads(
      continueWatching: resume,
      nextUp: nextUp,
      episodesBySeries: episodes,
      episodesAhead: ahead,
      downloadedIds: downloaded,
      inFlightIds: inFlight,
      owned: owned,
      storageBudgetBytes: budget,
      sizeOf: sizeOf,
      complete: complete,
      playingItemId: playing,
      keptIds: kept,
    );

    final show = [
      watched('s1', number: 1),
      episode('s2', number: 2),
      episode('s3', number: 3),
      watched('s4', number: 4),
      episode('s5', number: 5),
      episode('s6', number: 6),
    ];

    test('movies from Continue Watching, then episodes ahead per show', () {
      final p = plan(
        resume: [movie('m1')],
        nextUp: [episode('s2', number: 2)],
        episodes: {'series-1': show},
      );
      // s4 is already watched, so it is skipped and s5 fills the third slot.
      expect(p.wanted.map((i) => i.id), ['m1', 's2', 's3', 's5']);
      expect(p.toQueue.map((i) => i.id), ['m1', 's2', 's3', 's5']);
    });

    test('a show in progress starts at its resume episode', () {
      final p = plan(
        resume: [episode('s3', number: 3)],
        nextUp: [episode('s2', number: 2)],
        episodes: {'series-1': show},
        ahead: 2,
      );
      // Continue Watching names the show first, so it picks up at s3.
      expect(p.wanted.map((i) => i.id), ['s3', 's5']);
    });

    test('skips what is downloaded or in flight', () {
      final p = plan(
        nextUp: [episode('s2', number: 2)],
        episodes: {'series-1': show},
        downloaded: {'s2'},
        inFlight: {'s3'},
      );
      expect(p.toQueue.map((i) => i.id), ['s5']);
    });

    test('stops at the storage budget in row order', () {
      final p = plan(
        resume: [movie('m1', size: 60), movie('m2', size: 60)],
        budget: 100,
      );
      expect(p.toQueue.map((i) => i.id), ['m1']);
      expect(p.blocked.map((i) => i.id), ['m2']);
    });

    test('deletes only its own downloads that left the rows', () {
      final p = plan(
        resume: [movie('m1')],
        downloaded: {'m1', 'old', 'manual'},
        owned: {'m1': null, 'old': null},
      );
      expect(p.toDeleteIds, ['old']);
    });

    test('never deletes what is playing or kept', () {
      final p = plan(
        downloaded: {'a', 'b', 'c'},
        owned: {'a': null, 'b': 'series-9', 'c': null},
        playing: 'a',
        kept: {'series-9'},
      );
      expect(p.toDeleteIds, ['c']);
    });

    test('leaves out link-only items like .strm stubs', () {
      AggregatedItem stub(String id, Map<String, dynamic> source) =>
          AggregatedItem(
            id: id,
            serverId: server,
            rawData: {
              'Id': id,
              'Type': 'Movie',
              'Name': id,
              'MediaSources': [source],
            },
          );
      final p = plan(
        resume: [
          stub('strm', {'Path': '/media/Bird Box.strm', 'Protocol': 'File'}),
          stub('http', {'Protocol': 'Http'}),
          stub('remote', {'IsRemote': true}),
          movie('real'),
        ],
      );
      expect(p.wanted.map((i) => i.id), ['real']);
    });

    test('an incomplete picture deletes nothing', () {
      final p = plan(
        nextUp: [episode('s2', number: 2)],
        downloaded: {'old'},
        owned: {'old': null},
        complete: false,
      );
      expect(p.toDeleteIds, isEmpty);
      // The show's fetch failed, so its row episode is still kept.
      expect(p.wanted.map((i) => i.id), ['s2']);
    });
  });

  group('AutoDownloadService with Keep watching offline', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    late OfflineDatabase db;
    late OfflineRepository repo;
    late UserPreferences prefs;
    late FakeDownloader downloader;
    late AutoDownloadService service;

    Future<void> addDownloaded(
      String itemId, {
      DownloadSource source = DownloadSource.watching,
      String serverId = server,
    }) => repo.upsertItem(
      DownloadedItemsCompanion(
        itemId: Value(itemId),
        serverId: Value(serverId),
        type: const Value('Movie'),
        name: Value('Movie $itemId'),
        metadataJson: const Value('{}'),
        downloadStatus: const Value(2),
        downloadSource: Value(source.name),
        fileSizeBytes: const Value(100),
        downloadedAt: Value(downloadedAt),
      ),
    );

    setUp(() async {
      SharedPreferences.setMockInitialValues(const {});
      final store = PreferenceStore();
      await store.init();
      prefs = UserPreferences(store);
      db = OfflineDatabase(DatabaseConnection(NativeDatabase.memory()));
      repo = OfflineRepository(db);
      downloader = FakeDownloader();
      service = AutoDownloadService(
        repository: repo,
        downloader: downloader,
        prefs: prefs,
        serverId: server,
        userId: user,
        now: () => DateTime(2026, 9, 7, 12),
      );
    });

    tearDown(() async {
      service.dispose();
      await db.close();
    });

    test('off by default: nothing is read', () async {
      downloader.continueWatching.add(movie('m1'));
      final summary = await service.runCheck(
        trigger: AutoDownloadTrigger.manual,
      );
      expect(downloader.queuedIds, isEmpty);
      expect(summary.watchingItems, 0);
    });

    test('on: queues the rows as watching downloads', () async {
      await prefs.set(UserPreferences.watchingDownloadsEnabled, true);
      downloader.continueWatching.add(movie('m1'));
      downloader.nextUp.add(episode('e1', number: 1));
      downloader.episodesBySeries['series-1'] = [
        episode('e1', number: 1),
        episode('e2', number: 2),
      ];

      final summary = await service.runCheck(
        trigger: AutoDownloadTrigger.manual,
      );
      expect(downloader.queuedIds, ['m1', 'e1', 'e2']);
      expect(downloader.batches.single.source, DownloadSource.watching);
      expect(summary.watchingItems, 3);
      expect(summary.queued, 3);
    });

    test('removes its downloads that left the rows, not others', () async {
      await prefs.set(UserPreferences.watchingDownloadsEnabled, true);
      await addDownloaded('gone');
      await addDownloaded('mine-manual', source: DownloadSource.manual);
      await addDownloaded('elsewhere', serverId: 'server-b');
      downloader.continueWatching.add(movie('m1'));

      await service.runCheck(trigger: AutoDownloadTrigger.manual);
      expect(downloader.deleted, ['gone']);
    });

    test('a failed row read changes nothing', () async {
      await prefs.set(UserPreferences.watchingDownloadsEnabled, true);
      await addDownloaded('gone');
      downloader.failRows = true;

      final summary = await service.runCheck(
        trigger: AutoDownloadTrigger.manual,
      );
      expect(downloader.deleted, isEmpty);
      expect(downloader.queuedIds, isEmpty);
      expect(summary.error, isNotNull);
    });

    test('a failed show fetch keeps every download', () async {
      await prefs.set(UserPreferences.watchingDownloadsEnabled, true);
      await addDownloaded('gone');
      downloader.nextUp.add(episode('e1', number: 1));
      downloader.failSeries.add('series-1');

      await service.runCheck(trigger: AutoDownloadTrigger.manual);
      expect(downloader.deleted, isEmpty);
      expect(downloader.queuedIds, ['e1']);
    });

    test('waits for Wi-Fi like the other rules', () async {
      await prefs.set(UserPreferences.watchingDownloadsEnabled, true);
      downloader.wifiAllowed = false;
      downloader.continueWatching.add(movie('m1'));

      final summary = await service.runCheck(
        trigger: AutoDownloadTrigger.manual,
      );
      expect(summary.waitingForWifi, isTrue);
      expect(downloader.queuedIds, isEmpty);
    });
  });
}

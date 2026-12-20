import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/preference/home_section_config.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/server_ui/server_ui_cache.dart';
import 'package:moonfin/server_ui/server_ui_endpoint_rows.dart';
import 'package:moonfin/server_ui/server_ui_manifest.dart';
import 'package:moonfin/server_ui/server_ui_sections.dart';

class _MapStore implements ServerUiKeyValueStore {
  final values = <String, String>{};
  @override
  String? getString(String key) => values[key];
  @override
  Future<bool> setString(String key, String value) async {
    values[key] = value;
    return true;
  }

  @override
  Future<bool> remove(String key) async => values.remove(key) != null;
}

const _server = 'https://media.example';

void main() {
  group('manifest parsing', () {
    test('parses the example manifest in docs', () {
      final source = File(
        'docs/server-driven-ui/example-manifest.json',
      ).readAsStringSync();
      final m = ServerUiManifest.tryParse(source)!;
      expect(m.schemaVersion, 1);
      expect(m.topBar.first.action.target, 'search',
          reason: 'Search can sit before Home');
      expect(m.startPage?.id, 'home');
      expect(m.pages.map((p) => p.id), containsAll(['home', 'movies']));
      for (final page in m.pages) {
        // Every example section maps onto a stock row config.
        final mapped = homeSectionsForPage(page, serverId: _server);
        expect(mapped.length, page.sections.length, reason: page.id);
      }
    });

    test('pages as a map or a list, topBar as a list or {items}', () {
      final a = ServerUiManifest.tryParse(jsonEncode({
        'version': 1,
        'pages': {
          'home': {'sections': []},
        },
        'topBar': [
          {'id': 'h', 'label': 'Home', 'target': {'kind': 'page', 'page': 'home'}},
        ],
      }))!;
      final b = ServerUiManifest.tryParse(jsonEncode({
        'schemaVersion': 1,
        'pages': [
          {'id': 'home', 'sections': []},
        ],
        'topBar': {
          'items': [
            {'id': 'h', 'label': 'Home', 'target': 'page:home'},
          ],
        },
      }))!;
      for (final m in [a, b]) {
        expect(m.pages.single.id, 'home');
        expect(m.topBar.single.action.target, 'page');
        expect(m.topBar.single.action.id, 'home');
      }
    });

    test('target shorthands and action objects', () {
      ServerUiAction? parse(Object target) =>
          ServerUiNavItem.parse({'id': 'x', 'label': 'X', 'target': target})
              ?.action;
      expect(parse('search')!.target, 'search');
      expect(parse('library:abc')!.id, 'abc');
      expect(parse('https://example.com')!.isLaunch, isTrue);
      expect(parse({'kind': 'url', 'url': 'https://e.x', 'package': 'p'})!
          .package, 'p');
      final action = ServerUiNavItem.parse({
        'id': 'x',
        'label': 'X',
        'action': {'type': 'navigate', 'target': 'item', 'id': '42'},
      })!.action;
      expect(action.target, 'item');
      expect(action.id, '42');
    });

    test('rejects a newer schema, bad JSON and empty manifests', () {
      expect(ServerUiManifest.tryParse('{"schemaVersion": 2, "pages": {"a": {}}}'),
          isNull);
      expect(ServerUiManifest.tryParse('not json'), isNull);
      expect(ServerUiManifest.tryParse('{}'), isNull);
    });

    test('skips malformed entries instead of failing', () {
      final m = ServerUiManifest.tryParse(jsonEncode({
        'pages': {
          'p': {
            'sections': [
              42,
              {'type': 'row', 'variant': 'resume'},
              {'type': 'carousel3d', 'variant': 'spin'},
              {'type': 'row', 'variant': 'notARow'},
              {'type': 'nextup'},
              {'type': 'latestmedia', 'order': 'oops'},
              {'kind': 'endpoint', 'url': 'https://e.x/rows'},
            ],
          },
        },
        'topBar': [
          {'id': 'no-label', 'target': 'search'},
          {'id': 's', 'label': 'Search', 'target': 'search'},
        ],
      }))!;
      expect(m.topBar.single.id, 's');
      final configs = homeSectionsForPage(m.pages.single, serverId: _server);
      expect(configs.take(2).map((c) => c.type),
          [HomeSectionType.resume, HomeSectionType.nextUp]);
      expect(serverUiIsEndpointRow(configs[2]), isTrue);
      expect(configs.map((c) => c.order), [0, 1, 2]);
    });
  });

  group('section mapping', () {
    test('component rows become stock home section configs', () {
      final page = ServerUiPage.parse({
        'id': 'movies',
        'sections': [
          {'type': 'row', 'variant': 'latestMedia'},
          {
            'type': 'row',
            'variant': 'collection',
            'props': {'id': 'c1', 'title': 'Picks'},
          },
          {
            'type': 'row',
            'variant': 'server',
            'props': {'section': 'trending'},
          },
        ],
      })!;
      final configs = homeSectionsForPage(page, serverId: _server);
      expect(configs[0].type, HomeSectionType.latestMedia);
      expect(configs[1].kind, HomeSectionKind.pluginDynamic);
      expect(configs[1].pluginSource, HomeSectionPluginSource.collections);
      expect(configs[1].pluginAdditionalData, 'c1');
      expect(configs[1].pluginDisplayText, 'Picks');
      expect(configs[1].serverId, _server);
      expect(configs[2].pluginSource, HomeSectionPluginSource.server);
      expect(configs[2].pluginSection, 'trending');
    });

    test('Moonbase homeSections entries pass through unchanged', () {
      final entry = HomeSectionConfig.pluginDynamic(
        serverId: _server,
        pluginSection: 'collection',
        pluginAdditionalData: 'c9',
        pluginDisplayText: 'Box sets',
      ).toJson();
      final page = ServerUiPage.parse({
        'id': 'p',
        'sections': [entry],
      })!;
      final config = homeSectionsForPage(page, serverId: _server).single;
      expect(config.stableId,
          HomeSectionConfig.fromJson(entry).stableId);
    });

    test('media bar defaults peek with the first row below the fold', () {
      final page = ServerUiPage.parse({'id': 'p'})!;
      expect(page.mediaBar.heightFraction, closeTo(0.62, 0.001));
      expect(page.mediaBar.peek, isTrue);
      expect(page.heroEnabled, isNull);
      expect(
        ServerUiPage.parse({
          'id': 'p',
          'mediaBar': {'mode': 'off'},
        })!.heroEnabled,
        isFalse,
      );
      expect(
        ServerUiPage.parse({
          'id': 'p',
          'layout': {'template': 'rows'},
        })!.heroEnabled,
        isFalse,
      );
    });
  });

  group('media bar content', () {
    test('a page can pick its own banner titles, home videos included', () {
      final bar = ServerUiPage.parse({
        'id': 'p',
        'mediaBar': {
          'itemTypes': ['Video', 'Movie'],
          'libraryIds': ['lib1'],
        },
      })!.mediaBar;
      expect(bar.hasContent, isTrue);
      expect(bar.collectionTypes, ['homevideos', 'movies']);
      expect(bar.contentKey, 'lib1;;Video,Movie');
      expect(ServerUiPage.parse({'id': 'q'})!.mediaBar.hasContent, isFalse);
    });
  });

  group('endpoint rows', () {
    test('parses the rows contract and skips junk', () {
      final rows = ServerUiEndpointRow.parseAnswer({
        'rows': [
          {'title': 'Trending', 'itemIds': ['a', 'b', null], 'tmdb': [603]},
          'junk',
          {'itemIds': 'nope'},
        ],
      });
      expect(rows.length, 2);
      expect(rows[0].title, 'Trending');
      expect(rows[0].itemIds, ['a', 'b']);
      expect(rows[0].tmdb, ['603']);
      expect(rows[1].itemIds, isEmpty);
      expect(ServerUiEndpointRow.parseAnswer('x'), isEmpty);
    });

    test('an endpoint section keeps its url, ttl and row index', () {
      final page = ServerUiPage.parse({
        'id': 'p',
        'sections': [
          {'kind': 'endpoint', 'url': '/rows', 'ttlSeconds': 60, 'row': 1},
        ],
      })!;
      final cfg = homeSectionsForPage(page, serverId: _server).single;
      expect(serverUiIsEndpointRow(cfg), isTrue);
      expect(jsonDecode(cfg.pluginAdditionalData!),
          {'url': '/rows', 'ttlSeconds': 60, 'row': 1});
    });
  });

  group('cache', () {
    const raw = '{"ttlSeconds": 60, "pages": {"home": {}}}';

    test('round-trips the manifest and its validators', () async {
      final store = _MapStore();
      final cache = ServerUiCache(store);
      final at = DateTime.fromMillisecondsSinceEpoch(1700000000000);
      await cache.write(
        'srv_usr',
        ServerUiCacheEntry(
          manifest: ServerUiManifest.tryParse(raw)!,
          url: 'https://e.x/m',
          etag: '"v1"',
          fetchedAt: at,
        ),
      );
      final entry = cache.read('srv_usr')!;
      expect(entry.manifest.raw, raw);
      expect(entry.etag, '"v1"');
      expect(entry.url, 'https://e.x/m');
      expect(entry.fetchedAt, at);
      expect(cache.read('other_usr'), isNull, reason: 'scoped per account');

      expect(entry.isFresh(at.add(const Duration(seconds: 30))), isTrue);
      expect(entry.isFresh(at.add(const Duration(seconds: 61))), isFalse);

      final later = at.add(const Duration(minutes: 5));
      await cache.touch('srv_usr', later);
      expect(cache.read('srv_usr')!.fetchedAt, later);

      await cache.clear('srv_usr');
      expect(cache.read('srv_usr'), isNull);
      expect(store.values, isEmpty);
    });

    test('a stored body that no longer parses reads as no cache', () {
      final store = _MapStore()
        ..values['server_ui_manifest_json_s_u'] = '{"schemaVersion": 99}';
      expect(ServerUiCache(store).read('s_u'), isNull);
    });
  });
}

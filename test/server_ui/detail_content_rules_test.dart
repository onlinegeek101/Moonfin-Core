import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/server_ui/detail/detail_content_loader.dart';
import 'package:moonfin/server_ui/detail/detail_content_rules.dart';
import 'package:moonfin/server_ui/server_ui_manifest.dart';

const _homeVideos = 'LIB_HOME_VIDEOS';

Map<String, Object?> _video({
  String id = 'v1',
  String parentId = 'EVENT_FOLDER',
  List<String> tags = const [],
}) => {
  'Id': id,
  'Name': 'Beach day & friends',
  'Type': 'Video',
  'ParentId': parentId,
  'ProductionYear': 2019,
  'Path': '/media/Home Videos/2019/Beach/clip.mp4',
  'Tags': tags,
  'Genres': ['Family'],
  'ProviderIds': <String, Object?>{},
};

Map<String, Object?> _movie() => {
  'Id': 'm1',
  'Name': 'Whiplash',
  'Type': 'Movie',
  'ProductionYear': 2014,
  'Genres': ['Drama', 'Music'],
  'Tags': ['Netflix'],
  'ProviderIds': {'Tmdb': '244786', 'Imdb': 'tt2582802'},
};

void main() {
  group('match', () {
    test('AND across fields, OR within a list', () {
      final m = ServerUiItemMatch.parse({
        'itemTypes': ['Movie', 'Series'],
        'genres': ['comedy', 'drama'],
      });
      expect(m.matches(_movie()), isTrue);
      expect(m.matches(_video()), isFalse, reason: 'type must match');
      expect(
        ServerUiItemMatch.parse({
          'itemTypes': ['Movie'],
          'genres': ['Horror'],
        }).matches(_movie()),
        isFalse,
        reason: 'every field must match',
      );
    });

    test('libraryIds use the libraries the item is known to sit in', () {
      final m = ServerUiItemMatch.parse({
        'itemTypes': ['Video'],
        'libraryIds': [_homeVideos],
      });
      expect(m.usesLibraryIds, isTrue);
      expect(m.matches(_video()), isFalse);
      expect(m.matches(_video(), libraryIds: {_homeVideos}), isTrue);
    });

    test('tags, path and provider ids', () {
      expect(
        ServerUiItemMatch.parse({'tags': 'netflix'}).matches(_movie()),
        isTrue,
        reason: 'a single string is a one-item list, any case',
      );
      expect(
        ServerUiItemMatch.parse({
          'pathContains': ['/home videos/'],
        }).matches(_video()),
        isTrue,
      );
      expect(
        ServerUiItemMatch.parse({
          'pathContains': ['/movies/'],
        }).matches(_video()),
        isFalse,
      );
      expect(
        ServerUiItemMatch.parse({
          'providerIds': ['tmdb'],
        }).matches(_movie()),
        isTrue,
      );
      expect(
        ServerUiItemMatch.parse({'providerId': 'Netflix'}).matches(_movie()),
        isFalse,
      );
    });

    test('an empty match is every item; an unknown key is none', () {
      expect(ServerUiItemMatch.parse(null).matches(_video()), isTrue);
      expect(ServerUiItemMatch.parse({}).matches(_movie()), isTrue);
      final future = ServerUiItemMatch.parse({
        'itemTypes': ['Video'],
        'watchedBy': ['someone'],
      });
      expect(future.readable, isFalse);
      expect(future.matches(_video()), isFalse);
    });
  });

  group('templating', () {
    test('fills names, years, provider ids and raw fields', () {
      final m = _movie();
      expect(
        serverUiTemplate('/Curator/Related/{{id}}?tmdb={{providerIds.Tmdb}}', m,
            encode: true),
        '/Curator/Related/m1?tmdb=244786',
      );
      expect(serverUiTemplate('{{ name }} ({{year}})', m), 'Whiplash (2014)');
      expect(serverUiTemplate('{{ProductionYear}}', m), '2014');
      expect(
        serverUiTemplateValue('year', {'PremiereDate': '2019-07-04T00:00:00'}),
        '2019',
      );
      expect(
        serverUiTemplateValue('libraryId', m, libraryId: 'L1'),
        'L1',
      );
    });

    test('URL values are encoded; a missing one drops the URL', () {
      final v = _video();
      expect(
        serverUiTemplate('/x?name={{name}}', v, encode: true),
        '/x?name=Beach%20day%20%26%20friends',
      );
      expect(serverUiTemplate('/x/{{providerIds.Tmdb}}', v, encode: true),
          isNull);
      expect(serverUiTemplate('Tmdb {{providerIds.Tmdb}}.', v), 'Tmdb .');
    });

    test('facts are templated and empty ones left out', () {
      final facts = serverUiParseFacts(
        [
          {'label': 'Year', 'value': '{{year}}'},
          {'label': 'Tmdb', 'value': '{{providerIds.Tmdb}}'},
          {'label': 'Count', 'value': 3},
          {'label': '', 'value': 'x'},
          'junk',
        ],
        _video(),
      );
      expect(facts.map((f) => (f.label, f.value)), [
        ('Year', '2019'),
        ('Count', '3'),
      ]);
    });

    test('text answers', () {
      final t = serverUiParseText({'title': 'Why', 'body': ' Because. '});
      expect(t.title, 'Why');
      expect(t.body, 'Because.');
      expect(serverUiParseText('nope').body, isNull);
    });
  });

  group('parsing', () {
    test('typed sections, ids, shorthands and skipping', () {
      final rules = ServerUiDetailContentRule.parseAll([
        {
          'match': {'itemTypes': ['Movie']},
          'sections': [
            {'type': 'text', 'title': 'Why you will like it', 'url': '/w/{{id}}'},
            {
              'id': 'event',
              'type': 'row',
              'variant': 'collection',
              'props': {'id': '{{parentId}}', 'title': 'Same event'},
            },
            {'kind': 'endpoint', 'url': '/Curator/Rows/year', 'title': 'Year'},
            {'type': 'row', 'variant': 'collection'}, // no id: skipped
            {'type': 'row', 'variant': 'spinner'}, // unknown variant
            {'type': 'carousel3d'}, // unknown type
            {'type': 'facts', 'props': {'facts': []}},
            {'type': 'chapters'},
            {'type': 'people'},
            {'type': 'related', 'props': {'url': '/r/{{id}}', 'ttlSeconds': 60}},
          ],
          'hide': ['moreLikeThis', 'people', 'mediaInfo'],
          'order': ['people', 'event'],
        },
        'junk',
      ]);
      expect(rules, hasLength(1));
      final r = rules.single;
      expect(r.sections.map((s) => s.id), [
        'text:0',
        'event',
        'row:2',
        'facts:6',
        'chapters:7',
        'people:8',
        'related:9',
      ]);
      expect(r.sections[2].variant, 'endpoint');
      expect(r.sections[2].title, 'Year');
      expect(r.sections[4].stockId, 'chapters');
      expect(r.sections[5].stockId, 'cast');
      expect(r.sections[6].ttl, const Duration(seconds: 60));
      expect(r.hide, ['similar', 'cast', 'mediaInfoBadges']);
      expect(r.order, ['cast', 'event']);
    });

    test('reads detailContent next to the slice 2 detail key', () {
      final source = File(
        'docs/server-driven-ui/example-manifest.json',
      ).readAsStringSync();
      expect(ServerUiManifest.tryParse(source), isNotNull);
      final rules = ServerUiDetailContentRule.fromManifestSource(source);
      expect(rules, isNotEmpty);
      final home = ServerUiDetailContentPlan.resolve(
        rules,
        _video(),
        libraryIds: {'HOME_VIDEOS_LIBRARY_ID'},
      );
      expect(home.hide, containsAll(['cast', 'similar', 'mediaInfoBadges']));
      expect(home.sections.map((s) => s.title),
          containsAll(['More from this year', 'Same event']));
      expect(
        ServerUiDetailContentRule.fromManifestSource('{"detail":[]}'),
        isEmpty,
      );
      expect(ServerUiDetailContentRule.fromManifestSource('not json'), isEmpty);
    });

    test('the capability handshake lists detail content', () {
      final caps = ServerUiCapabilities.describe(const ['resume']);
      final detail = caps['detailContent']! as Map;
      expect(detail['sections'], contains('related'));
      expect(jsonEncode(caps), contains('mediaInfoBadges'));
    });
  });

  group('plan', () {
    final rules = ServerUiDetailContentRule.parseAll([
      {
        'match': {
          'itemTypes': ['Video'],
          'libraryIds': [_homeVideos],
        },
        'hide': ['cast', 'similar', 'mediaInfoBadges'],
        'sections': [
          {
            'id': 'year',
            'type': 'row',
            'variant': 'endpoint',
            'props': {'url': '/Curator/HomeVideos/Year/{{year}}', 'title': 'More from this year'},
          },
          {
            'id': 'event',
            'type': 'row',
            'variant': 'collection',
            'props': {'id': '{{parentId}}', 'title': 'Same event'},
          },
        ],
      },
      {
        'match': {'itemTypes': ['Video']},
        'hide': ['trailers'],
        'order': ['event', 'chapters'],
      },
      {
        'match': {'itemTypes': ['Movie']},
        'hide': ['extras'],
      },
    ]);

    test('every matching rule adds up, in order', () {
      final p = ServerUiDetailContentPlan.resolve(
        rules,
        _video(),
        libraryIds: {_homeVideos},
      );
      expect(p.sections.map((s) => s.id), ['year', 'event']);
      expect(p.hide, {'cast', 'similar', 'mediaInfoBadges', 'trailers'});
      expect(p.order, ['event', 'chapters']);
      expect(p.hiddenSettingIds,
          {'cast', 'moreLikeThis', 'mediaInfo', 'versionBadge'});
    });

    test('nothing matching is the stock page', () {
      expect(
        ServerUiDetailContentPlan.resolve(rules, {'Type': 'Episode'}).isEmpty,
        isTrue,
      );
      final outside = ServerUiDetailContentPlan.resolve(rules, _video());
      expect(outside.sections, isEmpty,
          reason: 'not in the home videos library');
      expect(outside.hide, {'trailers'});
    });

    test('placeholders give the order when there is none', () {
      final p = ServerUiDetailContentPlan.resolve(
        ServerUiDetailContentRule.parseAll([
          {
            'sections': [
              {'id': 'why', 'type': 'text', 'body': 'x'},
              {'type': 'people'},
            ],
          },
        ]),
        _movie(),
      );
      expect(p.effectiveOrder, ['why', 'cast']);
    });
  });

  group('arrange', () {
    List<String> arrange(List<String> stock, ServerUiDetailContentPlan plan,
            {List<String> server = const []}) =>
        serverUiArrangeSections<String>(
          stock: stock,
          idOf: (s) => s.startsWith('?') ? null : s.split('#').first,
          server: [for (final s in server) (s, 'S:$s')],
          plan: plan,
        );

    test('no plan keeps the stock order', () {
      expect(arrange(['metadata', 'cast', 'similar'], ServerUiDetailContentPlan.empty),
          ['metadata', 'cast', 'similar']);
    });

    test('hides, appends, then orders listed ids first', () {
      final plan = ServerUiDetailContentPlan(
        hide: {'cast', 'similar'},
        order: ['event', 'chapters', 'collections'],
      );
      expect(
        arrange(
          ['metadata', 'chapters', '?upNext', 'cast', 'collections#a',
              'collections#b', 'similar'],
          plan,
          server: ['year', 'event'],
        ),
        [
          'S:event',
          'chapters',
          'collections#a',
          'collections#b',
          'metadata',
          '?upNext',
          'S:year',
        ],
      );
    });

    test('Classic section labels map to stock ids', () {
      expect(serverUiClassicStockId('detailMovieCast'), 'cast');
      expect(serverUiClassicStockId('detailEpisodeSimilar'), 'similar');
      expect(serverUiClassicStockId('detailMovieMetadata'), 'metadata');
      expect(serverUiClassicStockId('detailMovieCollection:abc'), 'collections');
      expect(serverUiClassicStockId('detailSeerrCollection'), 'seerr');
      expect(serverUiClassicStockId('detailSeriesSeasons'), 'seasons');
      expect(serverUiClassicStockId('detailEpisodeSeasonEpisodes'),
          'moreEpisodes');
      expect(serverUiClassicStockId('extra:trailers'), 'trailers');
      expect(serverUiClassicStockId('extra:featurettes'), 'extras');
      expect(serverUiClassicStockId('chapters'), 'chapters');
      expect(serverUiClassicStockId('serverUi:event'), 'event');
      expect(serverUiClassicStockId('detailPersonBio'), isNull);
    });
  });

  group('answer cache', () {
    test('fresh inside the ttl, stale after (default 15 min)', () {
      final at = DateTime(2026, 12, 20, 12);
      expect(
        serverUiDetailAnswerFresh(at, at.add(const Duration(minutes: 14)), null),
        isTrue,
      );
      expect(
        serverUiDetailAnswerFresh(at, at.add(const Duration(minutes: 15)), null),
        isFalse,
      );
      expect(
        serverUiDetailAnswerFresh(
          at,
          at.add(const Duration(seconds: 61)),
          const Duration(seconds: 60),
        ),
        isFalse,
      );
    });
  });
}

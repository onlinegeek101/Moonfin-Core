import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/server_ui/search/server_ui_search_answer.dart';
import 'package:moonfin/server_ui/search/server_ui_search_answers.dart';
import 'package:moonfin/server_ui/search/server_ui_search_config.dart';
import 'package:moonfin/server_ui/server_ui_manifest.dart';

ServerUiSearchConfig _config({
  String? answerUrl = '/Curator/SearchAnswer',
  int minChars = 3,
  int debounceMs = 400,
  int cacheSeconds = 120,
}) => ServerUiSearchConfig.parse({
  'search': {
    'answerUrl': ?answerUrl,
    'minChars': minChars,
    'debounceMs': debounceMs,
    'cacheSeconds': cacheSeconds,
  },
});

ServerUiSearchResult _answer(String text) => ServerUiSearchResult(
  ServerUiSearchAnswer(sections: [ServerUiSearchAnswerText(text)]),
);

String? _text(ServerUiSearchAnswers a) {
  final sections = a.result?.answer.sections;
  if (sections == null || sections.isEmpty) return null;
  return (sections.first as ServerUiSearchAnswerText).text;
}

/// A fetch that answers after [delay] and records what it was asked.
class _FakeEndpoint {
  static const delay = Duration(seconds: 2);

  final asked = <String>[];
  final cancelled = <String>[];

  Future<ServerUiSearchResult?> call(String q, ServerUiSearchCancel cancel) {
    asked.add(q);
    cancel.onCancel(() => cancelled.add(q));
    return Future.delayed(delay, () => _answer('answer to $q'));
  }
}

void main() {
  group('search config', () {
    test('reads the search block with defaults and clamps', () {
      final c = ServerUiSearchConfig.parse({
        'search': {
          'answerUrl': '/Curator/SearchAnswer',
          'method': 'post',
          'minChars': 0,
          'debounceMs': 250,
          'placement': 'below',
          'voice': false,
          'suggestions': [
            {'label': 'Funny tonight', 'q': 'something funny for the kids'},
            'Movies like Whiplash',
            {
              'label': 'Open kids page',
              'action': {'type': 'openPage', 'page': 'kids'},
            },
            {'nope': true},
          ],
        },
      });
      expect(c.answersEnabled, isTrue);
      expect(c.post, isTrue);
      expect(c.minChars, 1);
      expect(c.debounce, const Duration(milliseconds: 250));
      expect(c.placeAbove, isFalse);
      expect(c.voice, isFalse);
      expect(c.suggestions.map((s) => s.label), [
        'Funny tonight',
        'Movies like Whiplash',
        'Open kids page',
      ]);
      expect(c.suggestions[1].q, 'Movies like Whiplash');
      expect(c.suggestions[2].q, isNull);
      expect(c.suggestions[2].action!.type, 'openPage');
    });

    test('tabs, hidden sources and group order/titles', () {
      final c = ServerUiSearchConfig.parse({
        'search': {
          'tabs': false,
          'hideSources': ['seerr', 7],
          'groups': [
            {'types': ['Video'], 'title': 'Home Videos'},
            {'types': ['Movie']},
            'junk',
          ],
        },
      });
      expect(c.tabs, isFalse);
      expect(c.hideSources, {'seerr'});
      final ordered = orderSearchGroups<List<String>>(c, [
        ['Person'],
        ['Movie'],
        ['Series'],
        ['Video'],
      ], (g) => g);
      expect(ordered, [
        ['Video'],
        ['Movie'],
        ['Person'],
        ['Series'],
      ]);
      expect(searchGroupTitle(c, ['Video']), 'Home Videos');
      expect(searchGroupTitle(c, ['Movie']), isNull);
      expect(searchGroupTitle(c, ['Series']), isNull);

      final stock = ServerUiSearchConfig.parse({});
      expect(stock.tabs, isTrue);
      expect(stock.hideSources, isEmpty);
      final same = [['Series'], ['Movie']];
      expect(orderSearchGroups<List<String>>(stock, same, (g) => g), same);
    });

    test('searchAnswerUrl is a legacy alias; search.answerUrl wins', () {
      expect(
        ServerUiSearchConfig.parse({'searchAnswerUrl': '/Old'}).answerUrl,
        '/Old',
      );
      expect(
        ServerUiSearchConfig.parse({
          'searchAnswerUrl': '/Old',
          'search': {'answerUrl': '/New'},
        }).answerUrl,
        '/New',
      );
    });

    test('no url means stock search', () {
      final c = ServerUiSearchConfig.parse({
        'search': {'voice': true},
      });
      expect(c.answersEnabled, isFalse);
      expect(c.placeAbove, isTrue);
      expect(c.minChars, ServerUiSearchConfig.defaultMinChars);
      expect(ServerUiSearchConfig.of(null).answersEnabled, isFalse);
    });

    test('reads the example manifest in docs', () {
      final raw = File('docs/server-driven-ui/example-manifest.json')
          .readAsStringSync();
      final manifest = ServerUiManifest.tryParse(raw)!;
      final c = ServerUiSearchConfig.of(manifest);
      expect(c.answersEnabled, isTrue);
      expect(c.suggestions, isNotEmpty);
      expect(identical(ServerUiSearchConfig.of(manifest), c), isTrue);
    });
  });

  group('answer parsing', () {
    test('typed sections in order, unknown and malformed skipped', () {
      final a = ServerUiSearchAnswer.parse(
        jsonDecode('''{
          "rev": 7,
          "sections": [
            {"type": "answer", "text": "Three picks for tonight."},
            {"type": "hologram", "text": "skipped"},
            {"type": "answer"},
            {"type": "row", "title": "In your library", "itemIds": ["a", 5, "", null, "b"]},
            {"type": "row", "title": "Not in the library", "tmdb": [
              {"id": 244786, "mediaType": "movie", "title": "Whiplash", "year": 2014,
               "poster": "https://img.example/w.jpg",
               "action": {"type": "endpoint", "url": "/Curator/Request", "body": {"tmdb": 244786}}},
              {"id": 1},
              {"id": 2, "title": "No action", "action": {"type": "teleport"}}
            ], "action": {"type": "openUrl", "url": "https://example.com/req"}},
            {"type": "row", "title": "empty", "itemIds": []},
            {"type": "chips", "items": [{"label": "Only comedies", "q": "funny movies"}, {}]},
            {"type": "chips", "items": []}
          ]
        }'''),
      );
      expect(a.rev, '7');
      expect(a.sections, hasLength(4));
      expect(
        (a.sections[0] as ServerUiSearchAnswerText).text,
        'Three picks for tonight.',
      );
      final lib = a.sections[1] as ServerUiSearchRow;
      expect(lib.itemIds, ['a', '5', 'b']);
      final outside = a.sections[2] as ServerUiSearchRow;
      expect(outside.tmdb.map((t) => t.id), ['244786', '2']);
      final whiplash = outside.tmdb.first;
      expect(whiplash.title, 'Whiplash');
      expect(whiplash.subtitle, '2014');
      expect(whiplash.poster, 'https://img.example/w.jpg');
      expect(whiplash.effectiveAction(outside.action).type, 'endpoint');
      expect(whiplash.action!.body, {'tmdb': 244786});
      expect(whiplash.action!.method, isNull); // POST by default when run
      // An unknown action falls back to the row's action.
      expect(outside.tmdb[1].action, isNull);
      expect(outside.tmdb[1].effectiveAction(outside.action).type, 'openUrl');
      final chips = a.sections[3] as ServerUiSearchChips;
      expect(chips.items.single.q, 'funny movies');
      expect(a.itemIds, ['a', '5', 'b']);
      expect(a.chips.single.label, 'Only comedies');
    });

    test('a tmdb card without any action opens the request page', () {
      final card = ServerUiSearchTmdbCard.parse({
        'id': '603',
        'title': 'The Matrix',
        'mediaType': 'movie',
      })!;
      final action = card.effectiveAction(null);
      expect(action.type, 'request');
      expect(action.tmdb, '603');
      expect(action.mediaType, 'movie');
    });

    test('reads the slice 1 rows shape', () {
      final a = ServerUiSearchAnswer.parse({
        'rows': [
          {
            'title': 'Funny',
            'itemIds': ['x', 'y'],
          },
          {'title': 'Nothing'},
        ],
      });
      expect(a.sections, hasLength(1));
      expect((a.sections.single as ServerUiSearchRow).itemIds, ['x', 'y']);
    });

    test('garbage is an empty answer', () {
      expect(ServerUiSearchAnswer.parse('nope').isEmpty, isTrue);
      expect(ServerUiSearchAnswer.parse({'sections': 'x'}).isEmpty, isTrue);
    });

    test('actions need the fields their type uses', () {
      ServerUiSearchAction? p(Map<String, Object?> j) =>
          ServerUiSearchAction.parse(j);
      expect(p({'type': 'play', 'itemId': 'abc'})!.itemId, 'abc');
      expect(p({'type': 'play'}), isNull);
      expect(p({'type': 'openPage', 'page': 'kids'})!.page, 'kids');
      expect(p({'type': 'openUrl', 'url': 'https://x.example'}), isNotNull);
      expect(p({'type': 'launch', 'url': 'nflx://title/1'}), isNotNull);
      expect(
        p({'type': 'endpoint', 'url': '/R', 'method': 'put'})!.method,
        'PUT',
      );
      expect(p({'type': 'search', 'q': 'more like this'})!.q, 'more like this');
      expect(p({'type': 'warp', 'url': '/x'}), isNull);
      // Slice 1's navigate shape.
      expect(
        p({'type': 'navigate', 'target': 'page', 'id': 'movies'})!.page,
        'movies',
      );
      expect(
        p({'type': 'navigate', 'target': 'item', 'id': 'i1'})!.type,
        'openItem',
      );
      expect(p({'type': 'navigate', 'target': 'settings'}), isNull);
    });
  });

  group('debounce, cancel and cache', () {
    test('waits for the debounce, then asks once', () {
      fakeAsync((async) {
        final endpoint = _FakeEndpoint();
        final a = ServerUiSearchAnswers(
          config: _config(),
          fetch: endpoint.call,
          cache: ServerUiSearchCache(),
        );
        a.setQuery('m');
        a.setQuery('mo');
        expect(a.pending, isFalse); // under minChars
        a.setQuery('mov');
        a.setQuery('movies like whiplash');
        expect(a.pending, isTrue);
        async.elapse(const Duration(milliseconds: 399));
        expect(endpoint.asked, isEmpty);
        async.elapse(const Duration(milliseconds: 1));
        expect(endpoint.asked, ['movies like whiplash']);
        async.elapse(const Duration(seconds: 2));
        expect(a.pending, isFalse);
        expect(_text(a), 'answer to movies like whiplash');
        a.dispose();
      });
    });

    test(
      'a newer query cancels the stale request and its answer is dropped',
      () {
        fakeAsync((async) {
          final endpoint = _FakeEndpoint();
          final a = ServerUiSearchAnswers(
            config: _config(),
            fetch: endpoint.call,
            cache: ServerUiSearchCache(),
          );
          a.setQuery('something funny');
          async.elapse(const Duration(milliseconds: 500)); // request out
          expect(endpoint.asked, ['something funny']);
          a.setQuery('something funny for the kids');
          expect(endpoint.cancelled, ['something funny']);
          expect(a.result, isNull);
          async.elapse(const Duration(seconds: 1)); // stale one would land here
          expect(a.result, isNull);
          async.elapse(const Duration(seconds: 2));
          expect(_text(a), 'answer to something funny for the kids');
          a.dispose();
        });
      },
    );

    test('submit skips the debounce and keeps a matching request', () {
      fakeAsync((async) {
        final endpoint = _FakeEndpoint();
        final a = ServerUiSearchAnswers(
          config: _config(),
          fetch: endpoint.call,
          cache: ServerUiSearchCache(),
        );
        a.setQuery('whiplash');
        a.submit('whiplash');
        expect(endpoint.asked, ['whiplash']);
        a.submit('whiplash ');
        expect(endpoint.asked, ['whiplash']);
        expect(endpoint.cancelled, isEmpty);
        async.elapse(const Duration(seconds: 3));
        expect(endpoint.asked, ['whiplash']);
        expect(_text(a), 'answer to whiplash');
        a.dispose();
      });
    });

    test('a cached answer shows at once until its ttl runs out', () {
      fakeAsync((async) {
        var now = DateTime(2026, 12, 20);
        final endpoint = _FakeEndpoint();
        final a = ServerUiSearchAnswers(
          config: _config(cacheSeconds: 60),
          fetch: endpoint.call,
          cache: ServerUiSearchCache(),
          now: () => now,
        );
        a.submit('family night');
        async.elapse(const Duration(seconds: 3));
        a.setQuery('');
        expect(a.result, isNull);
        a.setQuery('Family Night'); // cache is case-insensitive
        expect(a.pending, isFalse);
        expect(_text(a), 'answer to family night');
        expect(endpoint.asked, hasLength(1));
        a.setQuery('');
        now = now.add(const Duration(seconds: 61));
        a.setQuery('family night');
        expect(a.pending, isTrue);
        async.elapse(const Duration(seconds: 3));
        expect(endpoint.asked, hasLength(2));
        a.dispose();
      });
    });

    test('a failed or slow request ends pending with no answer', () {
      fakeAsync((async) {
        final a = ServerUiSearchAnswers(
          config: ServerUiSearchConfig.parse({
            'search': {'answerUrl': '/x', 'timeoutMs': 1000},
          }),
          fetch: (q, cancel) => Completer<ServerUiSearchResult?>().future,
          cache: ServerUiSearchCache(),
        );
        a.submit('never answers');
        expect(a.pending, isTrue);
        async.elapse(const Duration(seconds: 1));
        expect(a.pending, isFalse);
        expect(a.result, isNull);
        a.dispose();
      });
    });

    test('off without an answer url', () {
      fakeAsync((async) {
        final endpoint = _FakeEndpoint();
        final a = ServerUiSearchAnswers(
          config: _config(answerUrl: null),
          fetch: endpoint.call,
        );
        a.submit('anything at all');
        async.elapse(const Duration(seconds: 5));
        expect(a.enabled, isFalse);
        expect(a.pending, isFalse);
        expect(endpoint.asked, isEmpty);
        a.dispose();
      });
    });

    test('endpoint suggestions replace the manifest chips', () {
      fakeAsync((async) {
        final a = ServerUiSearchAnswers(
          config: ServerUiSearchConfig.parse({
            'search': {
              'suggestions': ['from manifest'],
            },
          }),
          fetchSuggestions: (q, cancel) async => ServerUiSearchResult(
            ServerUiSearchAnswer.parse({
              'sections': [
                {
                  'type': 'chips',
                  'items': [
                    {'label': 'Tonight', 'q': 'something for tonight'},
                  ],
                },
              ],
            }),
          ),
          cache: ServerUiSearchCache(),
        );
        expect(a.suggestions.single.label, 'from manifest');
        a.loadSuggestions();
        async.flushMicrotasks();
        expect(a.suggestions.single.label, 'Tonight');
        a.dispose();
      });
    });

    test('the cache drops its least recently used entry', () {
      final cache = ServerUiSearchCache(capacity: 2);
      final now = DateTime(2026);
      const ttl = Duration(minutes: 1);
      cache.put('a', _answer('a'), now);
      cache.put('b', _answer('b'), now);
      expect(cache.get('a', ttl, now), isNotNull); // a is now newest
      cache.put('c', _answer('c'), now);
      expect(cache.get('b', ttl, now), isNull);
      expect(cache.get('a', ttl, now), isNotNull);
      expect(cache.get('c', ttl, now), isNotNull);
    });
  });
}

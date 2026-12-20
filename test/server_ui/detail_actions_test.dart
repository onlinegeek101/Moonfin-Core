import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/server_ui/actions/detail_rules.dart';
import 'package:moonfin/server_ui/actions/server_ui_detail.dart';
import 'package:moonfin/server_ui/server_ui_manifest.dart';
import 'package:moonfin/server_ui/theme/server_ui_style.dart';

/// A Jellyfin item the way the Streaming library holds a Netflix title.
Map<String, Object?> _netflixMovie({String? netflixId = '70299043'}) => {
  'Id': 'abc123',
  'Name': 'Whiplash',
  'Type': 'Movie',
  'Path':
      '/media/streaming/Whiplash (2014)/Whiplash (2014) - Play on Netflix.strm',
  'Tags': ['Drama Picks'],
  'Genres': ['Drama', 'Music'],
  'ProductionYear': 2014,
  'ProviderIds': {'Tmdb': '244786', 'Netflix': ?netflixId},
  'MediaSources': [
    {
      'Id': 'src1',
      'Name': 'Whiplash (2014) - Play on Netflix',
      'Path': '/media/streaming/Whiplash (2014)/Whiplash (2014) - Play on Netflix.strm',
    },
  ],
};

ServerUiItemFacts _facts(
  Map<String, Object?> json, {
  List<String>? libraryIds,
  Map<String, Object?> extra = const {},
}) => ServerUiItemFacts(json, libraryIds: libraryIds, extra: extra);

ServerUiMatch _m(Map<String, Object?> json) => ServerUiMatch.parse(json);

const _tvNetflix = 'com.netflix.ninja';
const _phoneNetflix = 'com.netflix.mediaclient';

bool Function(String) _installed(Set<String> packages) => packages.contains;

ServerUiDetailConfig _exampleConfig() {
  final source = File('docs/server-driven-ui/example-manifest.json')
      .readAsStringSync();
  return ServerUiManifest.tryParse(source)!.detailConfig;
}

void main() {
  group('match rules', () {
    final item = _facts(_netflixMovie(), libraryIds: ['lib-streaming']);

    test('empty match matches everything', () {
      expect(_m({}).matches(item), isTrue);
      expect(ServerUiMatch.parse(null).matches(item), isTrue);
    });

    test('AND across keys, OR within a list, case-insensitive', () {
      expect(
        _m({
          'itemTypes': ['movie', 'Series'],
        }).matches(item),
        isTrue,
      );
      expect(
        _m({
          'itemTypes': ['Series'],
        }).matches(item),
        isFalse,
      );
      expect(
        _m({
          'itemTypes': ['Movie'],
          'genres': ['comedy'],
        }).matches(item),
        isFalse,
      );
      expect(
        _m({
          'itemTypes': ['Movie'],
          'genres': ['comedy', 'music'],
          'tags': ['drama picks'],
        }).matches(item),
        isTrue,
      );
    });

    test('path contains reads the item and media source paths', () {
      expect(
        _m({
          'pathContains': ['Play on Netflix'],
        }).matches(item),
        isTrue,
      );
      expect(
        _m({
          'pathContains': ['play on netflix'],
        }).matches(item),
        isTrue,
      );
      expect(
        _m({
          'pathContains': ['Play on Hulu'],
        }).matches(item),
        isFalse,
      );
      final sourceOnly = {..._netflixMovie()}..remove('Path');
      expect(
        _m({
          'pathContains': ['.strm'],
        }).matches(_facts(sourceOnly)),
        isTrue,
      );
    });

    test('provider ids: present, or equal to a value', () {
      expect(
        _m({
          'providerIds': ['netflix'],
        }).matches(item),
        isTrue,
      );
      expect(
        _m({
          'providerIds': ['Imdb'],
        }).matches(item),
        isFalse,
      );
      expect(
        _m({
          'providerIds': {'Tmdb': '244786'},
        }).matches(item),
        isTrue,
      );
      expect(
        _m({
          'providerIds': {'Tmdb': '1'},
        }).matches(item),
        isFalse,
      );
      expect(
        _m({
          'providerIds': {'Tmdb': '*'},
        }).matches(item),
        isTrue,
      );
      // Slice 1 spelling.
      expect(_m({'providerId': 'Netflix'}).matches(item), isTrue);
    });

    test('libraries: unknown until looked up', () {
      final match = _m({
        'libraryIds': ['lib-streaming'],
      });
      expect(match.needsLibrary, isTrue);
      expect(match.matches(item), isTrue);
      expect(match.matches(_facts(_netflixMovie())), isFalse);
      expect(
        match.matches(_facts(_netflixMovie(), libraryIds: ['lib-movies'])),
        isFalse,
      );
    });

    test('fields, any and not', () {
      expect(
        _m({
          'fields': {
            'ProductionYear': [2013, 2014],
          },
        }).matches(item),
        isTrue,
      );
      expect(
        _m({
          'fields': {'MediaSources.0.Id': 'src1'},
        }).matches(item),
        isTrue,
      );
      expect(
        _m({
          'any': [
            {
              'itemTypes': ['Series'],
            },
            {
              'nameContains': ['whip'],
            },
          ],
        }).matches(item),
        isTrue,
      );
      expect(
        _m({
          'not': {
            'pathContains': ['Play on '],
          },
        }).matches(item),
        isFalse,
      );
    });

    test('an unknown key never matches', () {
      expect(
        _m({
          'itemTypes': ['Movie'],
          'watchedBy': ['someone'],
        }).matches(item),
        isFalse,
      );
      expect(
        _m({
          'any': [
            {'futureKey': 1},
          ],
        }).matches(item),
        isFalse,
      );
    });
  });

  group('templates', () {
    final item = _facts(_netflixMovie(), extra: {'userId': 'u1'});

    test('reads dotted, case-insensitive paths', () {
      expect(
        serverUiTemplate('{{providerIds.Tmdb}}/{{ name }}/{{id}}', item),
        '244786/Whiplash/abc123',
      );
      expect(serverUiTemplate('{{PROVIDERIDS.netflix}}', item), '70299043');
      expect(serverUiTemplate('{{MediaSources.0.Id}}', item), 'src1');
      expect(serverUiTemplate('{{ProductionYear}}', item), '2014');
      expect(serverUiTemplate('{{userId}}', item), 'u1');
    });

    test('a missing value drops the whole string', () {
      expect(serverUiTemplate('x/{{providerIds.Imdb}}', item), isNull);
      expect(serverUiTemplate('{{Genres}}', item), isNull, reason: 'a list');
      expect(serverUiTemplate('no placeholders', item), 'no placeholders');
    });

    test('encodes values inside URLs, not a whole-value URL', () {
      final named = _facts({'Name': 'Tom & Jerry', 'Url': 'https://a.b/c?d=e'});
      expect(
        serverUiTemplate('https://x.y/s?q={{name}}', named, encode: true),
        'https://x.y/s?q=Tom%20%26%20Jerry',
      );
      expect(
        serverUiTemplate('{{Url}}', named, encode: true),
        'https://a.b/c?d=e',
      );
    });
  });

  group('action parsing', () {
    test('typed actions, aliases and unknown types', () {
      final launch = ServerUiDetailAction.parse({
        'id': 'n',
        'kind': 'launch',
        'label': 'Play on Netflix',
        'package': ['a', 'b'],
        'intent': {
          'data': 'https://x/{{id}}',
          'extras': {'k': 'v', 'n': 1, 'bad': {}},
        },
        'style': {'variant': 'primary', 'color': '#ff0000'},
        'requires': {'provider': 'netflix'},
      })!;
      expect(launch.type, 'launch');
      expect(launch.packages, ['a', 'b']);
      expect(launch.intent!.data, 'https://x/{{id}}');
      expect(launch.intent!.extras, {'k': 'v', 'n': 1});
      expect(launch.styleVariant, 'primary');
      expect(launch.requires.provider, 'netflix');

      final uri = ServerUiDetailAction.parse({
        'id': 'u',
        'type': 'launch',
        'uri': 'https://x',
      })!;
      expect(uri.intent!.data, 'https://x');

      expect(
        ServerUiDetailAction.parse({'id': 'x', 'type': 'teleport'}),
        isNull,
      );
      expect(ServerUiDetailAction.parse({'type': 'play'}), isNull);
    });

    test('rules sort by order, keeping list order on ties', () {
      final config = ServerUiDetailConfig.parse([
        {'id': 'b', 'order': 5},
        {'id': 'a'},
        {'id': 'c', 'order': -1},
        {'id': 'd'},
        'junk',
      ]);
      expect(config.rules.map((r) => r.id), ['c', 'a', 'd', 'b']);
    });

    test('the example manifest parses into rules and providers', () {
      final config = _exampleConfig();
      expect(config.rules.map((r) => r.id).first, 'uhd-copies');
      expect(config.provider('NETFLIX')!.packages, [_tvNetflix, _phoneNetflix]);
      expect(config.providerLinksUrl, '/Curator/ProviderLinks');
      expect(config.candidatePackages, {_tvNetflix, _phoneNetflix});
    });

    test('a manifest with only detail rules is usable', () {
      final m = ServerUiManifest.tryParse(
        '{"detail":[{"actions":[{"id":"p","type":"play"}]}]}',
      );
      expect(m, isNotNull);
      expect(m!.detailConfig.rules.single.actions.single.type, 'play');
    });
  });

  group('resolving the Netflix example', () {
    final config = _exampleConfig();

    ServerUiDetailPlan plan(
      Map<String, Object?> item,
      Set<String> installed, {
      List<ServerUiProviderLink> links = const [],
    }) => resolveDetailPlan(
      config,
      _facts(item),
      isInstalled: _installed(installed),
      links: links,
    );

    test('TV app installed: launches it, Play and trailer hidden', () {
      final p = plan(_netflixMovie(), {_tvNetflix});
      final lead = p.primary!;
      expect(lead.id, 'netflix');
      expect(lead.type, 'launch');
      expect(lead.label, 'Play on Netflix');
      expect(lead.launch!.action, 'android.intent.action.VIEW');
      expect(lead.launch!.data, 'https://www.netflix.com/watch/70299043');
      expect(lead.launch!.package, _tvNetflix);
      expect(
        lead.launch!.fallbackUri,
        'https://www.netflix.com/title/70299043',
      );
      expect(p.hidePlay, isTrue);
      expect(p.hidden, containsAll(['trailer', 'version', 'download']));
      expect(p.hidden, isNot(contains('play')));
    });

    test('phone app installed: same action, phone package', () {
      final p = plan(_netflixMovie(), {_phoneNetflix});
      expect(p.primary!.launch!.package, _phoneNetflix);
    });

    test('no app: falls back to the title page in the browser', () {
      final p = plan(_netflixMovie(), {});
      expect(p.primary!.type, 'openUrl');
      expect(p.primary!.url, 'https://www.netflix.com/title/70299043');
    });

    test('no Netflix id yet: nothing to launch, stock Play stays', () {
      final p = plan(_netflixMovie(netflixId: null), {_tvNetflix});
      expect(p.actions, isEmpty);
      expect(p.hidePlay, isFalse);
      expect(p.hidden, contains('trailer'));
    });

    test('other movies: curator tools, requires hides the endpoint', () {
      final movie = {
        'Id': 'm1',
        'Name': 'Heat',
        'Type': 'Movie',
        'Path': '/media/movies/Heat (1995)/Heat.mkv',
        'ProviderIds': {'Tmdb': '949'},
      };
      final without = plan(movie, {});
      expect(without.actions.map((a) => a.id), ['more-movies']);
      expect(without.primary, isNull);

      final withApp = plan(movie, {_tvNetflix});
      expect(withApp.actions.map((a) => a.id), [
        'find-on-netflix',
        'more-movies',
      ]);
      final find = withApp.actions.first;
      expect(find.type, 'endpoint');
      expect(find.url, '/Curator/Match/m1?provider=netflix&tmdb=949');
      expect(find.successMessage, 'Looking for Heat on Netflix');
      expect(find.method, 'POST');
      expect(withApp.actions.last.page, 'movies');
      expect(withApp.actions.last.styleVariant, 'ghost');
    });

    test('playVersion picks the media source by name', () {
      final movie = {
        'Id': 'm2',
        'Type': 'Movie',
        'Tags': ['4K'],
        'MediaSources': [
          {'Id': 'hd', 'Name': '1080p'},
          {'Id': 'uhd', 'Name': '2160p HDR'},
        ],
      };
      final p = plan(movie, {});
      final play4k = p.actions.firstWhere((a) => a.id == 'play-4k');
      expect(play4k.type, 'playVersion');
      expect(play4k.mediaSourceId, 'uhd');
      expect(play4k.label, 'Play 4K');

      final noUhd = {
        ...movie,
        'MediaSources': [
          {'Id': 'hd', 'Name': '1080p'},
        ],
      };
      expect(
        plan(noUhd, {}).actions.map((a) => a.id),
        isNot(contains('play-4k')),
      );
    });

    test('server-supplied links become Play on <Provider>', () {
      final show = {
        'Id': 's1',
        'Name': 'Dark',
        'Type': 'Series',
        'Path': '/media/shows/Dark',
        'ExternalUrls': [
          {'Name': 'IMDb', 'Url': 'https://www.imdb.com/title/tt5753856'},
          {'Name': 'Web', 'Url': 'https://www.netflix.com/title/80100172'},
        ],
      };
      final p = plan(show, {_tvNetflix});
      final link = p.actions.firstWhere((a) => a.id.startsWith('link:'));
      expect(link.label, 'Play on Netflix');
      expect(link.launch!.data, 'https://www.netflix.com/title/80100172');
      expect(link.launch!.package, _tvNetflix);
      expect(link.styleVariant, 'provider');
      expect(
        p.actions.where((a) => a.id.startsWith('link:')),
        hasLength(1),
        reason: 'IMDb is no provider',
      );

      // Not installed and no fallback: no button.
      expect(
        plan(show, {}).actions.where((a) => a.id.startsWith('link:')),
        isEmpty,
      );

      // The links endpoint's answer, deduplicated against ExternalUrls.
      final answered = plan(
        show,
        {_phoneNetflix},
        links: ServerUiProviderLink.parseAnswer({
          'links': [
            {
              'provider': 'netflix',
              'uri': 'https://www.netflix.com/watch/1',
              'label': 'Watch on Netflix',
            },
            {
              'provider': 'other',
              'package': 'com.other.app',
              'uri': 'other://x',
            },
          ],
        }),
      );
      final links = answered.actions.where((a) => a.id.startsWith('link:'));
      expect(links, hasLength(1), reason: 'other app not installed');
      expect(links.single.launch!.package, _phoneNetflix);
    });

    test('a rule offering the provider suppresses its auto link', () {
      final item = {
        ..._netflixMovie(),
        'ExternalUrls': [
          {'Name': 'Netflix', 'Url': 'https://www.netflix.com/title/70299043'},
        ],
      };
      final p = plan(item, {_tvNetflix});
      expect(p.actions.map((a) => a.id), ['netflix']);
    });
  });

  group('primary and hide', () {
    ServerUiDetailPlan plan(List<Object?> rules) => resolveDetailPlan(
      ServerUiDetailConfig.parse(rules),
      _facts(_netflixMovie()),
      isInstalled: (_) => false,
    );

    test('hiding play without a replacement keeps stock Play', () {
      final p = plan([
        {
          'hide': ['play', 'request'],
        },
      ]);
      expect(p.hidePlay, isFalse);
      expect(p.hidden, {'seerrRequest', 'seerrRequest4k'});
    });

    test('hiding play promotes the first action', () {
      final p = plan([
        {
          'hide': ['play'],
          'actions': [
            {'id': 'a', 'type': 'openUrl', 'label': 'A', 'url': 'https://a'},
            {'id': 'b', 'type': 'openUrl', 'label': 'B', 'url': 'https://b'},
          ],
        },
      ]);
      expect(p.hidePlay, isTrue);
      expect(p.primary!.id, 'a');
      expect(p.secondary.map((a) => a.id), ['b']);
    });

    test('one primary at most; duplicate ids keep the first', () {
      final p = plan([
        {
          'actions': [
            {
              'id': 'a',
              'type': 'openUrl',
              'label': 'A',
              'url': 'https://a',
              'primary': true,
            },
          ],
        },
        {
          'actions': [
            {
              'id': 'b',
              'type': 'openUrl',
              'label': 'B',
              'url': 'https://b',
              'primary': true,
            },
            {'id': 'a', 'type': 'openUrl', 'label': 'A2', 'url': 'https://c'},
          ],
        },
      ]);
      expect(p.actions.map((a) => '${a.id}:${a.primary}'), [
        'a:true',
        'b:false',
      ]);
      expect(p.hidePlay, isFalse);
    });

    test('requires.package and play keep the stock label', () {
      final p = plan([
        {
          'actions': [
            {'id': 'play', 'type': 'play'},
            {
              'id': 'x',
              'type': 'openUrl',
              'label': 'X',
              'url': 'https://x',
              'requires': {'package': 'com.missing'},
            },
          ],
        },
      ]);
      expect(p.actions.single.id, 'play');
      expect(p.actions.single.label, isNull);
    });
  });

  group('button style', () {
    const theme = <String, Object?>{
      'tokens': {
        'colors': {'accent': '#E50914'},
      },
      'components': {
        'button.provider': {'foreground': 'colors.accent'},
        'button.loud': {'emphasis': 'primary'},
      },
    };
    final resolver = ServerUiStyleResolver.fromTheme(theme);
    ServerUiResolvedAction action(
      String? variant, [
      Map<String, Object?> style = const {},
    ]) => ServerUiResolvedAction(
      id: 'a',
      type: 'openUrl',
      label: 'A',
      styleVariant: variant,
      style: style,
    );
    Color? tint(ServerUiResolvedAction a) => resolver
        .resolve(
          'button',
          variant: 'secondary',
          instance: serverUiActionStyleRef(a),
        )
        .foreground;

    test('variants resolve through the theme resolver', () {
      expect(tint(action('provider')), const Color(0xFFE50914));
      expect(serverUiActionIsPrimary(action('provider'), resolver), isFalse);
      expect(serverUiActionIsPrimary(action('primary'), resolver), isTrue);
      expect(serverUiActionIsPrimary(action('loud'), resolver), isTrue);
      expect(tint(action('unknown')), isNull);
      expect(serverUiActionStyleRef(action(null)), isNull);
      expect(serverUiActionIsPrimary(action(null), resolver), isFalse);
    });

    test('per-instance overrides win; color is the old name of foreground', () {
      expect(
        tint(action('provider', {'variant': 'provider', 'color': '#8000FF00'})),
        const Color(0x8000FF00),
      );
      expect(
        serverUiActionIsPrimary(
          action(null, {'emphasis': 'primary'}),
          resolver,
        ),
        isTrue,
      );
    });

    test('styleOverrides parse into the action style', () {
      final a = ServerUiDetailAction.parse({
        'id': 'x',
        'type': 'openUrl',
        'label': 'X',
        'url': 'https://example.com',
        'style': 'provider',
        'styleOverrides': {'radius': 4},
      })!;
      expect(a.styleVariant, 'provider');
      expect(a.style['radius'], 4);
    });
  });

  test('capabilities report detail actions and installed apps', () {
    final caps = ServerUiCapabilities.describe(
      const ['resume'],
      installedPackages: const [_tvNetflix],
      installedProviders: const ['netflix'],
    );
    expect((caps['detail'] as Map)['actions'], contains('launch'));
    expect(caps['installedPackages'], [_tvNetflix]);
    expect(caps['installedProviders'], ['netflix']);
  });
}

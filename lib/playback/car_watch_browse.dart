import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:get_it/get_it.dart';
import 'package:server_core/server_core.dart';

import '../data/models/aggregated_item.dart';
import '../data/services/cast/cast_service.dart';
import '../data/services/cast/cast_target.dart';
import '../data/services/linked_player/linked_player_controller.dart';
import '../data/services/linked_player/linked_player_store.dart';
import '../l10n/current_app_localizations.dart';
import '../preference/user_preferences.dart';
import '../ui/widgets/remote_play_to_session_dialog.dart'
    show playTargetKey, rememberPlayTarget;
import 'car_artwork.dart';

/// The car dashboard's Watch tab: videos that play on a paired linked
/// player (a phone left in the car), never on this phone or the dash.
///
/// Each player lists what it has downloaded, read from it over Nearby, so
/// the list works with no internet. When the player can't be reached that
/// way, it lists this account's Continue Watching and Next Up from the
/// server instead, which the player streams.
///
/// Media ids: `tab|watch`, `lpdev|<deviceId>` for a player, and
/// `lp|<deviceId>|<itemId>` for a video to play there.
class CarWatchBrowse {
  CarWatchBrowse({this.catalogTimeout = const Duration(seconds: 10)});

  final Duration catalogTimeout;

  /// The last listed raw item per id, so a pick shows its title and art on
  /// Now Playing straight away instead of waiting for the car player.
  final Map<String, Map<String, dynamic>> _listed = {};
  final Map<String, MediaItem> _listedLeaves = {};

  static const tabId = 'tab|watch';

  static bool get isAvailable =>
      GetIt.instance.isRegistered<LinkedPlayerStore>() &&
      GetIt.instance<LinkedPlayerStore>().paired.isNotEmpty;

  static bool isWatchId(String mediaId) =>
      mediaId == tabId ||
      mediaId.startsWith('lpdev|') ||
      mediaId.startsWith('lpcat|') ||
      mediaId.startsWith('lpseries|') ||
      mediaId.startsWith('lp|');

  // Description extras the car hosts read, mirroring
  // androidx.media.utils.MediaConstants.
  static const _kGroupTitle =
      'android.media.browse.CONTENT_STYLE_GROUP_TITLE_HINT';
  static const _kSingleItemStyle =
      'android.media.browse.CONTENT_STYLE_SINGLE_ITEM_HINT';
  static const _kCompletionStatus = 'android.media.extra.PLAYBACK_STATUS';
  static const _kCompletionPercentage =
      'androidx.media.MediaItem.Extras.COMPLETION_PERCENTAGE';
  static const _kDownloadStatus = 'android.media.extra.DOWNLOAD_STATUS';
  static const _notPlayed = 0;
  static const _partiallyPlayed = 1;
  static const _fullyPlayed = 2;
  static const _downloaded = 2;

  /// Shelves on a player's page stay short so the page fits one glance;
  /// Browse holds the full lists.
  static const shelfMax = 12;
  static const _gridLimit = 300;
  static const _fields =
      'PrimaryImageAspectRatio,UserData,SeriesPrimaryImageTag,ImageTags,'
      'RunTimeTicks,SeriesName,ParentIndexNumber,IndexNumber,SeriesId,'
      'BackdropImageTags,ParentBackdropImageTags,ParentBackdropItemId,'
      'ParentLogoItemId,ParentLogoImageTag,ProductionYear,'
      'CommunityRating,OfficialRating,Genres';
  static const _imageTypes = 'Primary,Backdrop,Logo';

  static const Map<String, dynamic> _gridHints = {
    AndroidContentStyle.supportedKey: true,
    AndroidContentStyle.playableHintKey: AndroidContentStyle.gridItemHintValue,
    AndroidContentStyle.browsableHintKey: AndroidContentStyle.gridItemHintValue,
  };

  static const Map<String, dynamic> _listHints = {
    AndroidContentStyle.supportedKey: true,
    AndroidContentStyle.playableHintKey: AndroidContentStyle.listItemHintValue,
    AndroidContentStyle.browsableHintKey: AndroidContentStyle.listItemHintValue,
  };

  MediaItem rootNode() => MediaItem(
    id: tabId,
    title: currentAppLocalizations().carWatch,
    playable: false,
    artUri: CarArtwork.instance.icon('ic_car_movie'),
    extras: _gridHints,
  );

  /// Players, the last one played to first. With one player its page
  /// shows straight away.
  List<PairedLinkedPlayer> _players() {
    final players = [...GetIt.instance<LinkedPlayerStore>().paired];
    final last = GetIt.instance<UserPreferences>().get(
      UserPreferences.lastPlayTarget,
    );
    players.sort((a, b) {
      int rank(PairedLinkedPlayer p) =>
          '${CastTargetKind.linkedPlayer.name}:${p.deviceId}' == last ? 0 : 1;
      return rank(a).compareTo(rank(b));
    });
    return players;
  }

  PairedLinkedPlayer? _player(String deviceId) =>
      GetIt.instance<LinkedPlayerStore>().find(deviceId);

  Future<List<MediaItem>> children(
    String parentMediaId,
    MediaServerClient? client,
  ) async {
    final parts = parentMediaId.split('|');
    if (parentMediaId == tabId) {
      final players = _players();
      if (players.length == 1) return _playerPage(players.single, client);
      return [
        for (final p in players)
          MediaItem(
            id: 'lpdev|${p.deviceId}',
            title: p.name,
            playable: false,
            artUri: CarArtwork.instance.icon('ic_car_movie'),
            extras: _listHints,
          ),
      ];
    }
    final player = parts.length > 1 ? _player(parts[1]) : null;
    if (player == null) return const [];
    switch (parts.first) {
      case 'lpdev':
        return _playerPage(player, client);
      case 'lpcat':
        if (client == null || parts.length < 3) return const [];
        final category = parts[2];
        if (parts.length > 3) {
          return _category(player, client, category, letter: parts[3]);
        }
        // A whole library is too long to scroll in a car, so Movies and
        // TV Shows open on what's new, then a letter to jump to.
        if (category == 'favorites') return _category(player, client, category);
        return _letterPage(player, client, category);
      case 'lpseries':
        if (client == null || parts.length < 3) return const [];
        return _episodes(player, client, parts.sublist(2).join('|'));
    }
    return const [];
  }

  /// A player's page: what's downloaded on it, then Continue Watching and
  /// Next Up as poster shelves, then tiles into the whole library. With no
  /// server only the downloaded shelf shows, read from the player over
  /// Nearby.
  Future<List<MediaItem>> _playerPage(
    PairedLinkedPlayer player,
    MediaServerClient? client,
  ) async {
    final l10n = currentAppLocalizations();
    final results = await Future.wait([
      _catalog(player),
      if (client != null) _rows(client, resume: true),
      if (client != null) _rows(client, resume: false),
    ]);
    final downloaded = results[0];
    final resume = client != null ? results[1] : null;
    final nextUp = client != null ? results[2] : null;

    final seen = <String>{};
    List<MediaItem> shelf(
      List<Map<String, dynamic>>? raw,
      String title, {
      bool onPlayer = false,
    }) => [
      for (final entry in raw ?? const <Map<String, dynamic>>[])
        if (entry['Id'] != null && seen.add('$title:${entry['Id']}'))
          _leaf(
            player,
            entry,
            client: client,
            group: title,
            cover: true,
            onPlayer: onPlayer,
          ),
    ].take(shelfMax).toList();

    final downloadedIds = {
      for (final e in downloaded ?? const <Map<String, dynamic>>[])
        e['Id']?.toString(),
    };
    final items = [
      ...shelf(downloaded, l10n.carWatchOnPlayer(player.name), onPlayer: true),
      // One Up Next shelf, as on Apple TV: what's half watched, then the
      // next episode of each show.
      ...shelf([
        ...?resume,
        ...?nextUp,
      ], l10n.upNext).map((i) => _markDownloaded(i, downloadedIds)),
      if (client != null) ...[
        _tile(player, 'movies', l10n.movies, 'ic_car_movie', l10n.browse),
        _tile(player, 'shows', l10n.tvShows, 'ic_car_tv', l10n.browse),
        _tile(
          player,
          'favorites',
          l10n.favorites,
          'ic_car_favorite',
          l10n.browse,
        ),
      ],
    ];
    if (items.isEmpty) {
      return [
        MediaItem(
          id: 'msg|watch-empty',
          title: l10n.carWatchNothing(player.name),
          playable: false,
        ),
      ];
    }
    return items;
  }

  /// What the player has downloaded, or null when it can't be reached.
  Future<List<Map<String, dynamic>>?> _catalog(
    PairedLinkedPlayer player,
  ) async {
    try {
      return await GetIt.instance<LinkedPlayerController>()
          .fetchCatalog(player.deviceId, player.code)
          .timeout(catalogTimeout);
    } catch (_) {
      return null;
    }
  }

  Future<List<Map<String, dynamic>>?> _rows(
    MediaServerClient client, {
    required bool resume,
  }) async {
    try {
      final data = resume
          ? await client.itemsApi
                .getResumeItems(
                  mediaTypes: 'Video',
                  limit: shelfMax,
                  fields: _fields,
                )
                .timeout(catalogTimeout)
          : await client.itemsApi
                .getNextUp(
                  limit: shelfMax,
                  enableResumable: false,
                  fields: _fields,
                )
                .timeout(catalogTimeout);
      return _itemsOf(data);
    } catch (_) {
      return null;
    }
  }

  static List<Map<String, dynamic>> _itemsOf(Map<String, dynamic> data) => [
    for (final item in (data['Items'] as List?) ?? const [])
      if (item is Map<String, dynamic> && item['Id'] != null) item,
  ];

  MediaItem _tile(
    PairedLinkedPlayer player,
    String category,
    String title,
    String icon,
    String group,
  ) => MediaItem(
    id: 'lpcat|${player.deviceId}|$category',
    title: title,
    playable: false,
    artUri: CarArtwork.instance.icon(icon),
    extras: {
      ..._gridHints,
      _kGroupTitle: group,
      _kSingleItemStyle: AndroidContentStyle.categoryGridItemHintValue,
    },
  );

  // dart format off
  static const _letters = [
    '#', 'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L', 'M',
    'N', 'O', 'P', 'Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z',
  ];
  // dart format on

  Future<List<MediaItem>> _letterPage(
    PairedLinkedPlayer player,
    MediaServerClient client,
    String category,
  ) async {
    final l10n = currentAppLocalizations();
    final shelves = await Future.wait([
      _category(
        player,
        client,
        category,
        recent: true,
        group: l10n.recentlyAdded,
      ),
      _category(
        player,
        client,
        category,
        unwatched: true,
        group: l10n.carWatchUnwatched,
      ),
    ]);
    return [
      ...shelves[0],
      ...shelves[1],
      for (final letter in _letters)
        MediaItem(
          id: 'lpcat|${player.deviceId}|$category|$letter',
          title: letter,
          playable: false,
          artUri: CarArtwork.instance.letter(letter),
          extras: {
            ..._gridHints,
            _kGroupTitle: l10n.browseByLetter,
            _kSingleItemStyle: AndroidContentStyle.categoryGridItemHintValue,
          },
        ),
    ];
  }

  Future<List<MediaItem>> _category(
    PairedLinkedPlayer player,
    MediaServerClient client,
    String category, {
    String? letter,
    bool recent = false,
    bool unwatched = false,
    String? group,
  }) async {
    final shelf = recent || unwatched;
    try {
      final data = await client.itemsApi
          .getItems(
            recursive: true,
            includeItemTypes: switch (category) {
              'shows' => const ['Series'],
              'favorites' => const ['Movie', 'Series', 'Video'],
              _ => const ['Movie'],
            },
            isFavorite: category == 'favorites' ? true : null,
            filters: unwatched ? const ['IsUnplayed'] : null,
            sortBy: recent
                ? 'DateCreated'
                : unwatched
                ? 'Random'
                : 'SortName',
            sortOrder: recent ? 'Descending' : 'Ascending',
            nameStartsWith: letter == null || letter == '#' ? null : letter,
            nameLessThan: letter == '#' ? 'A' : null,
            limit: shelf ? shelfMax : _gridLimit,
            fields: _fields,
            enableImageTypes: _imageTypes,
            imageTypeLimit: 1,
          )
          .timeout(catalogTimeout);
      final found = _itemsOf(data);
      if (found.isEmpty && !shelf) return [_nothing(player)];
      return [
        for (final raw in found)
          if (raw['Type'] == 'Series')
            MediaItem(
              id: 'lpseries|${player.deviceId}|${raw['Id']}',
              title: raw['Name']?.toString() ?? '',
              playable: false,
              artUri: _tileFor(client, _asItem(raw)),
              extras: {
                ..._gridHints,
                _kGroupTitle: ?group,
                _kSingleItemStyle: AndroidContentStyle.gridItemHintValue,
              },
            )
          else
            _leaf(player, raw, client: client, cover: true, group: group),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// A show's episodes in order, the next one to watch first.
  Future<List<MediaItem>> _episodes(
    PairedLinkedPlayer player,
    MediaServerClient client,
    String seriesId,
  ) async {
    try {
      final data = await client.itemsApi
          .getItems(
            parentId: seriesId,
            recursive: true,
            includeItemTypes: const ['Episode'],
            sortBy: 'ParentIndexNumber,IndexNumber,SortName',
            sortOrder: 'Ascending',
            limit: _gridLimit,
            fields: _fields,
          )
          .timeout(catalogTimeout);
      final raw = _itemsOf(data);
      if (raw.isEmpty) return [_nothing(player)];
      final next = raw.indexWhere((e) => !_asItem(e).isPlayed);
      final ordered = next <= 0
          ? raw
          : [...raw.sublist(next), ...raw.sublist(0, next)];
      return [
        for (final entry in ordered) _leaf(player, entry, client: client),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// Stands in for an empty list, which the car would otherwise show as
  /// its stock "Media isn't available".
  MediaItem _nothing(PairedLinkedPlayer player) => MediaItem(
    id: 'msg|watch-empty',
    title: currentAppLocalizations().carWatchNothing(player.name),
    playable: false,
    // A list row, so the sentence isn't cut to fit under a poster.
    extras: const {_kSingleItemStyle: AndroidContentStyle.listItemHintValue},
  );

  static AggregatedItem _asItem(Map<String, dynamic> raw) =>
      AggregatedItem(id: raw['Id'].toString(), serverId: '', rawData: raw);

  MediaItem _markDownloaded(MediaItem item, Set<String?> downloadedIds) {
    final id = item.id.split('|').last;
    if (!downloadedIds.contains(id)) return item;
    return item.copyWith(
      extras: {...?item.extras, _kDownloadStatus: _downloaded},
    );
  }

  MediaItem _leaf(
    PairedLinkedPlayer player,
    Map<String, dynamic> raw, {
    String? group,
    MediaServerClient? client,
    bool cover = false,
    bool onPlayer = false,
  }) {
    final item = _asItem(raw);
    if (_listed.length > 2000) _listed.clear();
    _listed[item.id] = raw;
    final series = item.seriesName;
    final season = item.parentIndexNumber;
    final episode = item.indexNumber;
    final isEpisode = item.type == 'Episode';
    final percent = item.playedPercentage;
    final left = _minutesLeft(item);
    final label = isEpisode
        ? [
            ?(cover ? null : series),
            if (season != null && episode != null) 'S$season E$episode',
            // A stub episode named after its show adds nothing.
            ?(cover
                ? (left ?? (item.name == series ? null : item.name))
                : null),
          ].join(' · ')
        : left ?? item.productionYear?.toString();
    final status = item.isPlayed
        ? _fullyPlayed
        : (percent != null && percent > 0)
        ? _partiallyPlayed
        : _notPlayed;
    if (_listedLeaves.length > 2000) _listedLeaves.clear();
    return _listedLeaves['lp|${player.deviceId}|${item.id}'] = MediaItem(
      id: 'lp|${player.deviceId}|${item.id}',
      // On a poster an episode reads best under its show's name.
      title: isEpisode && cover && series != null
          ? series
          : displayTitle(item.name),
      artist: label,
      duration: item.runtime,
      artUri: client == null
          ? null
          : cover
          ? _tileFor(client, item)
          : CarArtwork.instance.wrap(_artFor(client, item)),
      playable: true,
      extras: {
        _kGroupTitle: ?group,
        if (cover) _kSingleItemStyle: AndroidContentStyle.gridItemHintValue,
        // Unwatched gets no marker: the car would draw a "new" dot on
        // every tile, which Apple TV doesn't.
        if (status != _notPlayed) _kCompletionStatus: status,
        if (status == _partiallyPlayed) _kCompletionPercentage: percent! / 100,
        if (onPlayer) _kDownloadStatus: _downloaded,
      },
    );
  }

  static const _searchTypes = ['Movie', 'Series', 'Episode', 'Video'];

  /// [query] without a trailing "on <player>" or "in the car", which a
  /// spoken request often carries.
  static String _cleanQuery(
    String query,
    Iterable<PairedLinkedPlayer> players,
  ) {
    var q = query.trim().toLowerCase();
    for (final suffix in [
      for (final p in players) ...[
        ' on ${p.name.toLowerCase()}',
        ' in ${p.name.toLowerCase()}',
      ],
      ' in the car',
      ' on the car',
      ' on the tv',
    ]) {
      if (q.endsWith(suffix))
        q = q.substring(0, q.length - suffix.length).trim();
    }
    return q;
  }

  Future<List<Map<String, dynamic>>> _searchVideos(
    MediaServerClient client,
    String query,
  ) async {
    final data = await client.itemsApi
        .getItems(
          searchTerm: query,
          includeItemTypes: _searchTypes,
          recursive: true,
          limit: 24,
          fields: _fields,
          enableImageTypes: _imageTypes,
          imageTypeLimit: 1,
        )
        .timeout(catalogTimeout);
    return _itemsOf(data);
  }

  /// Videos matching [query] for the car's search results, to play on the
  /// car player used last. Empty when no car player is paired.
  Future<List<MediaItem>> search(String query, MediaServerClient client) async {
    if (!isAvailable) return const [];
    final player = _players().first;
    final q = _cleanQuery(query, [player]);
    if (q.isEmpty) return const [];
    try {
      final group = currentAppLocalizations().carWatchOnPlayer(player.name);
      return [
        for (final raw in await _searchVideos(client, q))
          if (raw['Type'] == 'Series')
            MediaItem(
              id: 'lpseries|${player.deviceId}|${raw['Id']}',
              title: raw['Name']?.toString() ?? '',
              playable: false,
              artUri: _tileFor(client, _asItem(raw)),
              extras: {..._listHints, _kGroupTitle: group},
            )
          else
            _leaf(player, raw, client: client, group: group),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// The video a spoken request like "play Moana" means, as a Watch media
  /// id for the car player used last, or null when nothing's title matches
  /// well enough (the request is then treated as music). A show plays its
  /// next episode.
  Future<String?> voiceMatch(String query, MediaServerClient client) async {
    if (!isAvailable) return null;
    final players = _players();
    final player = players.first;
    final q = _cleanQuery(query, players);
    if (q.isEmpty) return null;
    try {
      final results = await _searchVideos(client, q);
      int score(Map<String, dynamic> raw) {
        final name = raw['Name']?.toString().toLowerCase() ?? '';
        final bare = name.replaceAll(RegExp(r'\s*\(\d{4}\)$'), '');
        if (name == q || bare == q) return 3;
        if (name.startsWith(q) || bare.startsWith(q)) return 2;
        return name.contains(q) ? 1 : 0;
      }

      Map<String, dynamic>? best;
      var bestScore = 0;
      for (final raw in results) {
        final s = score(raw);
        if (s > bestScore) {
          best = raw;
          bestScore = s;
        }
      }
      // A title that only contains the words is too weak to beat music.
      if (best == null || bestScore < 2) return null;
      var itemId = best['Id'].toString();
      if (best['Type'] == 'Series') {
        final episodes = await _episodes(player, client, itemId);
        if (episodes.isEmpty) return null;
        return episodes.first.id;
      }
      _listed[itemId] = best;
      return 'lp|${player.deviceId}|$itemId';
    } catch (_) {
      return null;
    }
  }

  /// [name] without a trailing "(2018)", which the subtitle already says.
  static String displayTitle(String name) =>
      name.replaceFirst(RegExp(r'\s*\(\d{4}\)$'), '');

  /// "34 min left" for something partly watched, else null.
  static String? _minutesLeft(AggregatedItem item) {
    final runtime = item.runtime;
    final position =
        (item.rawData['UserData'] as Map?)?['PlaybackPositionTicks'] as num?;
    if (runtime == null || position == null || position <= 0) return null;
    final left = runtime - Duration(microseconds: position ~/ 10);
    final minutes = left.inMinutes;
    if (minutes < 1) return null;
    return currentAppLocalizations().carWatchMinutesLeft(minutes);
  }

  /// The Apple TV-style tile for [item]: its (or its show's) backdrop and
  /// logo, else its poster, else its name on a gradient.
  static Uri? _tileFor(MediaServerClient client, AggregatedItem item) {
    final raw = item.rawData;
    String? authed(String Function() build) {
      try {
        return carAuthedImageUrl(client, build());
      } catch (_) {
        return null;
      }
    }

    final ownBackdrop = (raw['BackdropImageTags'] as List?)?.firstOrNull;
    final parentBackdrop =
        (raw['ParentBackdropImageTags'] as List?)?.firstOrNull;
    final parentBackdropId = raw['ParentBackdropItemId']?.toString();
    final backdrop = ownBackdrop != null
        ? authed(
            () => client.imageApi.getBackdropImageUrl(
              item.id,
              maxWidth: 1280,
              tag: ownBackdrop.toString(),
            ),
          )
        : parentBackdrop != null && parentBackdropId != null
        ? authed(
            () => client.imageApi.getBackdropImageUrl(
              parentBackdropId,
              maxWidth: 1280,
              tag: parentBackdrop.toString(),
            ),
          )
        : null;
    final ownLogo = (raw['ImageTags'] as Map?)?['Logo']?.toString();
    final parentLogo = raw['ParentLogoImageTag']?.toString();
    final parentLogoId = raw['ParentLogoItemId']?.toString();
    final logo = ownLogo != null
        ? authed(
            () => client.imageApi.getLogoImageUrl(
              item.id,
              maxWidth: 600,
              tag: ownLogo,
            ),
          )
        : parentLogo != null && parentLogoId != null
        ? authed(
            () => client.imageApi.getLogoImageUrl(
              parentLogoId,
              maxWidth: 600,
              tag: parentLogo,
            ),
          )
        : null;
    final isEpisode = item.type == 'Episode';
    final poster = _artFor(client, item, preferSeries: isEpisode);
    if (_layers.length > 2000) _layers.clear();
    _layers[item.id] = {
      'backdrop': CarArtwork.instance.wrap(backdrop)?.toString(),
      'logo': CarArtwork.instance.wrap(logo)?.toString(),
      'poster': CarArtwork.instance.wrap(poster)?.toString(),
    };
    return CarArtwork.instance.tile(
      backdrop: backdrop,
      logo: logo,
      poster: poster,
      title: isEpisode && item.seriesName != null
          ? item.seriesName!
          : displayTitle(item.name),
    );
  }

  /// The tile shown for [itemId] when it was listed on the dash, for the
  /// car player's Now Playing.
  /// The separate art layers behind a tile (backdrop, title logo, poster),
  /// for the car app that draws its own screens.
  static final Map<String, Map<String, String?>> _layers = {};

  Map<String, String?>? artLayers(String itemId) => _layers[itemId];

  /// What the server sent for a listed item.
  Map<String, dynamic>? listedRaw(String itemId) => _listed[itemId];

  Uri? listedArt(String itemId) {
    for (final leaf in _listedLeaves.values) {
      if (leaf.id.endsWith('|$itemId')) return leaf.artUri;
    }
    return null;
  }

  /// The video's own image, else its show's poster. Null when neither has
  /// one, so the dash keeps its placeholder.
  static String? _artFor(
    MediaServerClient client,
    AggregatedItem item, {
    bool preferSeries = false,
  }) {
    try {
      final hasSeriesArt =
          item.rawData['SeriesId'] != null &&
          item.rawData['SeriesPrimaryImageTag'] != null;
      if (item.primaryImageTag != null && !(preferSeries && hasSeriesArt)) {
        return carAuthedImageUrl(
          client,
          client.imageApi.getPrimaryImageUrl(
            item.id,
            maxHeight: 300,
            tag: item.primaryImageTag,
          ),
        );
      }
      final seriesId = item.rawData['SeriesId']?.toString();
      final seriesTag = item.rawData['SeriesPrimaryImageTag'] as String?;
      if (seriesId != null && seriesTag != null) {
        return carAuthedImageUrl(
          client,
          client.imageApi.getPrimaryImageUrl(
            seriesId,
            maxHeight: 300,
            tag: seriesTag,
          ),
        );
      }
    } catch (_) {}
    return null;
  }

  /// What Now Playing shows for [mediaId] while it's being sent: the
  /// listed title and art, on the player. Null when it wasn't listed.
  MediaItem? nowPlayingItem(String mediaId) {
    final leaf = _listedLeaves[mediaId];
    final player = _player(mediaId.split('|').elementAtOrNull(1) ?? '');
    if (leaf == null || player == null) return null;
    return leaf.copyWith(
      album: currentAppLocalizations().carWatchOnPlayer(player.name),
    );
  }

  /// The name of the player [mediaId] plays on, or null when it isn't a
  /// Watch video of a paired player.
  static String? playerNameFor(String mediaId) {
    final parts = mediaId.split('|');
    if (parts.length < 3 || parts.first != 'lp') return null;
    if (!GetIt.instance.isRegistered<LinkedPlayerStore>()) return null;
    return GetIt.instance<LinkedPlayerStore>().find(parts[1])?.name;
  }

  /// Sends the video in [mediaId] to its player and remembers that player
  /// as the last one used. False when it couldn't be sent.
  Future<bool> play(
    String mediaId, {
    required String serverId,
    int? startPositionTicks,
    Duration timeout = const Duration(seconds: 40),
  }) async {
    final parts = mediaId.split('|');
    if (parts.length < 3 || parts.first != 'lp') return false;
    final deviceId = parts[1];
    final itemId = parts.sublist(2).join('|');
    final player = GetIt.instance<LinkedPlayerStore>().find(deviceId);
    if (player == null) return false;
    final target = CastTarget(
      id: deviceId,
      kind: CastTargetKind.linkedPlayer,
      title: player.name,
    );
    try {
      // Finding a player over Nearby can take a while and, on a device
      // without working Nearby, never finish, so the dash gets an answer
      // either way.
      await GetIt.instance<CastService>()
          .playToTarget(
            target,
            item: AggregatedItem(
              id: itemId,
              serverId: serverId,
              rawData: {
                'MediaType': 'Video',
                ...?_listed[itemId],
                'Id': itemId,
              },
            ),
            startPositionTicks: startPositionTicks,
          )
          .timeout(timeout);
      await rememberPlayTarget(target);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// For tests and the picker: the key the last-used player is stored as.
  static String keyFor(String deviceId) => playTargetKey(
    CastTarget(id: deviceId, kind: CastTargetKind.linkedPlayer, title: ''),
  );
}

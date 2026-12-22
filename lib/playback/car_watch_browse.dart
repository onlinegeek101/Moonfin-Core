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

  static const tabId = 'tab|watch';

  static bool get isAvailable =>
      GetIt.instance.isRegistered<LinkedPlayerStore>() &&
      GetIt.instance<LinkedPlayerStore>().paired.isNotEmpty;

  static bool isWatchId(String mediaId) =>
      mediaId == tabId ||
      mediaId.startsWith('lpdev|') ||
      mediaId.startsWith('lp|');

  static const Map<String, dynamic> _listHints = {
    AndroidContentStyle.supportedKey: true,
    AndroidContentStyle.playableHintKey: AndroidContentStyle.listItemHintValue,
    AndroidContentStyle.browsableHintKey: AndroidContentStyle.listItemHintValue,
  };

  MediaItem rootNode() => MediaItem(
    id: tabId,
    title: currentAppLocalizations().carWatch,
    playable: false,
    extras: _listHints,
  );

  /// Players, the last one played to first. With one player its videos
  /// show straight away.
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

  Future<List<MediaItem>> children(
    String parentMediaId,
    MediaServerClient? client,
  ) async {
    if (parentMediaId == tabId) {
      final players = _players();
      if (players.length == 1) return _videos(players.single, client);
      return [
        for (final p in players)
          MediaItem(
            id: 'lpdev|${p.deviceId}',
            title: p.name,
            playable: false,
            extras: _listHints,
          ),
      ];
    }
    if (parentMediaId.startsWith('lpdev|')) {
      final deviceId = parentMediaId.substring('lpdev|'.length);
      final player = GetIt.instance<LinkedPlayerStore>().find(deviceId);
      if (player == null) return const [];
      return _videos(player, client);
    }
    return const [];
  }

  Future<List<MediaItem>> _videos(
    PairedLinkedPlayer player,
    MediaServerClient? client,
  ) async {
    final l10n = currentAppLocalizations();
    List<Map<String, dynamic>>? raw;
    try {
      raw = await GetIt.instance<LinkedPlayerController>()
          .fetchCatalog(player.deviceId, player.code)
          .timeout(catalogTimeout);
    } catch (_) {}
    String? group;
    if (raw == null && client != null) {
      raw = await _serverRows(client);
      group = l10n.carWatchFromServer;
    }
    if (raw == null || raw.isEmpty) {
      return [
        MediaItem(
          id: 'msg|watch-empty',
          title: l10n.carWatchNothing(player.name),
          playable: false,
        ),
      ];
    }
    return [
      for (final entry in raw)
        if (entry['Id'] != null)
          _leaf(player, entry, group: group, client: client),
    ];
  }

  Future<List<Map<String, dynamic>>?> _serverRows(
    MediaServerClient client,
  ) async {
    try {
      final resume = await client.itemsApi
          .getResumeItems(mediaTypes: 'Video', limit: 20)
          .timeout(catalogTimeout);
      final nextUp = await client.itemsApi
          .getNextUp(limit: 20, enableResumable: false)
          .timeout(catalogTimeout);
      final seen = <String>{};
      return [
        for (final data in [resume, nextUp])
          for (final item in (data['Items'] as List?) ?? const [])
            if (item is Map<String, dynamic> &&
                item['Id'] != null &&
                seen.add(item['Id'].toString()))
              item,
      ];
    } catch (_) {
      return null;
    }
  }

  MediaItem _leaf(
    PairedLinkedPlayer player,
    Map<String, dynamic> raw, {
    String? group,
    MediaServerClient? client,
  }) {
    final item = AggregatedItem(
      id: raw['Id'].toString(),
      serverId: '',
      rawData: raw,
    );
    final series = item.seriesName;
    final season = item.parentIndexNumber;
    final episode = item.indexNumber;
    final label = item.type == 'Episode' && series != null
        ? [
            series,
            if (season != null && episode != null) 'S$season E$episode',
          ].join(' · ')
        : null;
    return MediaItem(
      id: 'lp|${player.deviceId}|${item.id}',
      title: item.name,
      artist: label,
      duration: item.runtime,
      artUri: client == null
          ? null
          : CarArtwork.instance.wrap(_artFor(client, item)),
      playable: true,
      extras: {'android.media.browse.CONTENT_STYLE_GROUP_TITLE_HINT': ?group},
    );
  }

  /// The video's own image, else its show's poster. Null when neither has
  /// one, so the dash keeps its placeholder.
  static String? _artFor(MediaServerClient client, AggregatedItem item) {
    try {
      if (item.primaryImageTag != null) {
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
              rawData: {'Id': itemId, 'MediaType': 'Video'},
            ),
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

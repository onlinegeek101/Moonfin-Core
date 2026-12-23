import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:server_core/server_core.dart';

import '../auth/repositories/session_repository.dart';
import '../data/models/aggregated_item.dart';
import '../data/services/linked_player/linked_player_store.dart';
import '../l10n/current_app_localizations.dart';
import '../util/platform_detection.dart';
import 'car_artwork.dart';
import 'car_watch_browse.dart';
import 'media_browse_service.dart';

/// Feeds the car's "Roxy TV" templated app (RoxyCarAppService on Android):
/// Apple TV-style shelves to browse, a detail page per title, and a remote
/// for what plays on the car player, with what the driver can't see on the
/// rear screen: artwork, progress, and the synopsis.
///
/// Everything is plain maps over a method channel, so the native side only
/// draws. Ids are the Watch tab's media ids (see [CarWatchBrowse]).
class CarRemoteBridge {
  CarRemoteBridge();

  static const channel = MethodChannel('roxy/car_remote');
  static const _kGroupTitle =
      'android.media.browse.CONTENT_STYLE_GROUP_TITLE_HINT';
  static const _kCompletion =
      'androidx.media.MediaItem.Extras.COMPLETION_PERCENTAGE';
  static const _kDownload = 'android.media.extra.DOWNLOAD_STATUS';
  static const _ticksPerMs = 10000;

  bool _started = false;

  void start() {
    if (_started || !PlatformDetection.isAndroid) return;
    _started = true;
    channel.setMethodCallHandler(_handle);
  }

  MediaBrowseService get _browse => GetIt.instance<MediaBrowseService>();
  CarWatchBrowse get _watch => _browse.watch;

  Future<Object?> _handle(MethodCall call) async {
    final args = (call.arguments as Map?)?.cast<String, Object?>() ?? const {};
    await CarArtwork.instance.ensureReady();
    try {
      switch (call.method) {
        case 'home':
          return await _home();
        case 'children':
          return await _children(args['id'] as String);
        case 'detail':
          return await _detail(args['id'] as String);
        case 'play':
          return await _play(
            args['id'] as String,
            startMs: (args['startMs'] as num?)?.toInt() ?? 0,
          );
        case 'nowPlaying':
          return await _nowPlaying();
        case 'control':
          return await _control(args['command'] as String);
        case 'search':
          return await _search(args['query'] as String? ?? '');
      }
      throw MissingPluginException(call.method);
    } finally {
      await CarArtwork.instance.persistHosts();
    }
  }

  Future<MediaServerClient?> _client() => _browse.activeClient();

  String get _serverId => GetIt.instance.isRegistered<SessionRepository>()
      ? GetIt.instance<SessionRepository>().activeServerId ?? ''
      : '';

  PairedLinkedPlayer? get _player {
    if (!CarWatchBrowse.isAvailable) return null;
    final store = GetIt.instance<LinkedPlayerStore>();
    final last = store.paired;
    return last.isEmpty ? null : last.first;
  }

  /// Shelves for a page: items grouped under their shelf titles, in order.
  List<Map<String, Object?>> _shelves(List<MediaItem> items) {
    final shelves = <Map<String, Object?>>[];
    for (final item in items) {
      if (item.id.startsWith('msg|')) continue;
      final title = item.extras?[_kGroupTitle] as String? ?? '';
      if (shelves.isEmpty || shelves.last['title'] != title) {
        shelves.add({'title': title, 'items': <Map<String, Object?>>[]});
      }
      (shelves.last['items']! as List).add(_tile(item));
    }
    return shelves;
  }

  Map<String, Object?> _tile(MediaItem item) {
    final itemId = item.id.split('|').last;
    final layers = item.id.startsWith('lp|') ? _watch.artLayers(itemId) : null;
    final raw = item.id.startsWith('lp|') ? _watch.listedRaw(itemId) : null;
    return {
      'id': item.id,
      'title': item.title,
      'subtitle': item.artist,
      'art': item.artUri?.toString(),
      'backdrop': layers?['backdrop'],
      'logo': layers?['logo'],
      'poster': layers?['poster'],
      'meta': raw == null ? null : metaLine(raw),
      'progress': item.extras?[_kCompletion],
      'onPlayer': item.extras?[_kDownload] != null,
      'playable': item.playable ?? false,
    };
  }

  Future<Map<String, Object?>> _home() async {
    final client = await _client();
    final items = await _watch.children(CarWatchBrowse.tabId, client);
    return {'player': _player?.name, 'shelves': _shelves(items)};
  }

  Future<Map<String, Object?>> _children(String id) async {
    final client = await _client();
    final items = await _watch.children(id, client);
    return {'shelves': _shelves(items)};
  }

  Future<Map<String, Object?>> _search(String query) async {
    final client = await _client();
    if (client == null) return {'shelves': const []};
    return {'shelves': _shelves(await _watch.search(query, client))};
  }

  /// One title: hero art, a meta line, the synopsis, and whether it can
  /// resume.
  Future<Map<String, Object?>?> _detail(String id) async {
    final itemId = id.split('|').last;
    final client = await _client();
    if (client == null) return null;
    final raw = await client.itemsApi.getItem(itemId);
    final item = AggregatedItem(id: itemId, serverId: _serverId, rawData: raw);
    final position =
        ((raw['UserData'] as Map?)?['PlaybackPositionTicks'] as num?)
            ?.toInt() ??
        0;
    return {
      'id': id,
      'title': item.type == 'Episode' && item.seriesName != null
          ? item.seriesName
          : CarWatchBrowse.displayTitle(item.name),
      'episode': item.type == 'Episode'
          ? [
              if (item.parentIndexNumber != null && item.indexNumber != null)
                'S${item.parentIndexNumber} E${item.indexNumber}',
              item.name,
            ].join(' · ')
          : null,
      'meta': metaLine(raw),
      'overview': raw['Overview'],
      'hero': _hero(client, item)?.toString(),
      'logo': _logo(client, item)?.toString(),
      'type': item.type,
      'resumeMs': position > 0 ? position ~/ _ticksPerMs : null,
      'durationMs': item.runtime?.inMilliseconds,
      'player': _player?.name,
    };
  }

  /// "★ 7.4 · 2004 · Comedy, Drama · 1h 52m", as on Apple TV.
  @visibleForTesting
  static String metaLine(Map<String, dynamic> raw) {
    final rating = (raw['CommunityRating'] as num?)?.toDouble();
    final year = raw['ProductionYear'];
    final genres = (raw['Genres'] as List?)?.take(2).join(', ');
    final ticks = (raw['RunTimeTicks'] as num?)?.toInt();
    String? runtime;
    if (ticks != null && ticks > 0) {
      final minutes = ticks ~/ (_ticksPerMs * 60000);
      runtime = minutes >= 60
          ? '${minutes ~/ 60}h ${minutes % 60}m'
          : '${minutes}m';
    }
    return [
      if (rating != null && rating > 0) '★ ${rating.toStringAsFixed(1)}',
      ?year?.toString(),
      if (genres != null && genres.isNotEmpty) genres,
      ?(raw['OfficialRating'] as String?),
      ?runtime,
    ].join(' · ');
  }

  /// A wide backdrop for the detail and remote screens: the title's own,
  /// else its show's, else its poster.
  static Uri? _hero(MediaServerClient client, AggregatedItem item) {
    final raw = item.rawData;
    String? id;
    String? tag;
    final own = (raw['BackdropImageTags'] as List?)?.firstOrNull;
    if (own != null) {
      id = item.id;
      tag = own.toString();
    } else if ((raw['ParentBackdropImageTags'] as List?)?.firstOrNull
        case final parent?) {
      id = raw['ParentBackdropItemId']?.toString();
      tag = parent.toString();
    }
    try {
      final url = id != null
          ? client.imageApi.getBackdropImageUrl(id, maxWidth: 1280, tag: tag)
          : client.imageApi.getPrimaryImageUrl(item.id, maxHeight: 720);
      return CarArtwork.instance.wrap(carAuthedImageUrl(client, url));
    } catch (_) {
      return null;
    }
  }

  /// The title's logo, else its show's: drawn in place of the title, as on
  /// Apple TV.
  static Uri? _logo(MediaServerClient client, AggregatedItem item) {
    final raw = item.rawData;
    String? id;
    String? tag;
    final own = (raw['ImageTags'] as Map?)?['Logo'];
    if (own != null) {
      id = item.id;
      tag = own.toString();
    } else if (raw['ParentLogoImageTag'] != null) {
      id = raw['ParentLogoItemId']?.toString();
      tag = raw['ParentLogoImageTag'].toString();
    }
    if (id == null) return null;
    try {
      return CarArtwork.instance.wrap(
        carAuthedImageUrl(
          client,
          client.imageApi.getLogoImageUrl(id, maxWidth: 800, tag: tag),
        ),
      );
    } catch (_) {
      return null;
    }
  }

  Future<bool> _play(String id, {required int startMs}) async {
    if (!id.startsWith('lp|')) return false;
    return _watch.play(
      id,
      serverId: _serverId,
      startPositionTicks: startMs * _ticksPerMs,
    );
  }

  /// The car player's server session, if it has one.
  Future<(MediaServerClient, Map<String, dynamic>)?> _playerSession() async {
    final player = _player;
    final client = await _client();
    if (player == null || client == null) return null;
    try {
      final sessions = await client.sessionApi
          .getSessions(activeWithinSeconds: 600)
          .timeout(const Duration(seconds: 4));
      for (final s in sessions) {
        if (s['DeviceId']?.toString() == player.deviceId) return (client, s);
      }
    } catch (_) {}
    return null;
  }

  /// What the car player is on, for the remote: art, titles, the synopsis,
  /// and the player bar.
  Future<Map<String, Object?>?> _nowPlaying() async {
    final found = await _playerSession();
    if (found == null) return {'player': _player?.name, 'playing': false};
    final (client, session) = found;
    final now = session['NowPlayingItem'] as Map<String, dynamic>?;
    if (now == null) return {'player': _player?.name, 'playing': false};
    final playState = session['PlayState'] as Map?;
    final itemId = now['Id'].toString();
    final item = AggregatedItem(id: itemId, serverId: _serverId, rawData: now);
    Map<String, dynamic> full = now;
    try {
      full = {...now, ...await client.itemsApi.getItem(itemId)};
    } catch (_) {}
    final fullItem = AggregatedItem(
      id: itemId,
      serverId: _serverId,
      rawData: full,
    );
    return {
      'player': _player?.name,
      'playing': true,
      'id': 'lp|${_player?.deviceId}|$itemId',
      'title': item.type == 'Episode' && item.seriesName != null
          ? item.seriesName
          : CarWatchBrowse.displayTitle(item.name),
      'episode': item.type == 'Episode' ? item.name : null,
      'meta': metaLine(full),
      'overview': full['Overview'],
      'hero': _hero(client, fullItem)?.toString(),
      'logo': _logo(client, fullItem)?.toString(),
      'positionMs':
          ((playState?['PositionTicks'] as num?)?.toInt() ?? 0) ~/ _ticksPerMs,
      'durationMs': fullItem.runtime?.inMilliseconds,
      'paused': playState?['IsPaused'] == true,
      'label': currentAppLocalizations().carWatchOnPlayer(_player?.name ?? ''),
    };
  }

  /// play_pause, back10, forward30 or stop, sent to the car player's
  /// session.
  Future<bool> _control(String command) async {
    final found = await _playerSession();
    if (found == null) return false;
    final (client, session) = found;
    final sessionId = session['Id'].toString();
    final position =
        ((session['PlayState'] as Map?)?['PositionTicks'] as num?)?.toInt() ??
        0;
    const second = 10000000;
    try {
      switch (command) {
        case 'play_pause':
          await client.sessionApi.sendPlayStateCommand(sessionId, 'PlayPause');
        case 'stop':
          await client.sessionApi.sendPlayStateCommand(sessionId, 'Stop');
        case 'back10':
          await client.sessionApi.sendPlayStateCommand(
            sessionId,
            'Seek',
            seekPositionTicks: (position - 10 * second).clamp(0, 1 << 62),
          );
        case 'forward30':
          await client.sessionApi.sendPlayStateCommand(
            sessionId,
            'Seek',
            seekPositionTicks: position + 30 * second,
          );
        default:
          return false;
      }
      return true;
    } catch (_) {
      return false;
    }
  }
}

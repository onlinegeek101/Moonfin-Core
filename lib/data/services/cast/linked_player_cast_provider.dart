import 'dart:async';

import 'package:server_core/server_core.dart';

import '../../models/aggregated_item.dart';
import '../linked_player/linked_player_controller.dart';
import '../linked_player/linked_player_protocol.dart';
import '../linked_player/linked_player_store.dart';
import 'cast_provider.dart';
import 'cast_target.dart';
import 'cast_transport_controls.dart';

/// How a command reached the linked player last.
enum LinkedPlayerRoute { server, nearby }

/// Casts to a paired linked player (a phone left in a car), over whichever
/// channel works: the media server when this phone can reach it and the
/// player has a live session there, otherwise Nearby (Bluetooth or a direct
/// Wi-Fi link, no internet). A command that fails on one channel is tried
/// once on the other, so a link that drops mid-trip keeps working.
class LinkedPlayerCastProvider
    implements
        CastProvider,
        CastTransportControls,
        CastTrackSkipControls,
        PollableRemoteState {
  LinkedPlayerCastProvider({
    required this.store,
    required this.controller,
    required this.clientFor,
    this.serverTimeout = const Duration(seconds: 4),
    bool Function()? isEnabled,
  }) : isEnabled = isEnabled ?? _always;

  static bool _always() => true;

  final LinkedPlayerStore store;
  final LinkedPlayerController controller;

  /// The server client an item plays from, or null when there is none.
  final MediaServerClient? Function(String serverId) clientFor;
  final Duration serverTimeout;

  /// False hides car players from the picker, such as on a TV where the
  /// user hasn't turned them on.
  final bool Function() isEnabled;

  String? _deviceId;
  String? _serverId;
  String? _sessionId;
  LinkedPlayerRoute? _route;

  /// Whether the player has reported the video playing since it was sent.
  /// Until then an empty report means it's still starting; after, it means
  /// playback ended, which the dash must show instead of a spinner.
  bool _sawPlaying = false;

  LinkedPlayerRoute? get activeRoute => _route;

  @override
  Set<CastTargetKind> get supportedKinds => {CastTargetKind.linkedPlayer};

  @override
  Set<CastTargetKind> get controllableKinds => {CastTargetKind.linkedPlayer};

  @override
  Future<List<CastTarget>> discoverTargets(AggregatedItem item) async {
    if (!isEnabled()) return const [];
    final players = store.paired;
    if (players.isEmpty) return const [];
    // Starting discovery now makes the Nearby route quick if it's needed.
    unawaited(controller.startDiscovery());
    return [
      for (final player in players)
        CastTarget(
          id: player.deviceId,
          kind: CastTargetKind.linkedPlayer,
          title: player.name,
        ),
    ];
  }

  /// The player's live session on the server, or null when the server or
  /// the session can't be reached in time.
  Future<String?> _findSession(
    MediaServerClient client,
    String deviceId,
  ) async {
    try {
      final sessions = await client.sessionApi
          .getSessions(activeWithinSeconds: 600)
          .timeout(serverTimeout);
      for (final session in sessions) {
        if (session['DeviceId']?.toString() == deviceId &&
            session['SupportsMediaControl'] != false) {
          return session['Id']?.toString();
        }
      }
    } catch (_) {}
    return null;
  }

  @override
  Future<void> playToTarget(
    CastTarget target, {
    required AggregatedItem item,
    List<AggregatedItem>? queueItems,
    int? startPositionTicks,
    String? mediaSourceId,
    bool pinMediaSource = false,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
  }) async {
    final player = store.find(target.id);
    if (player == null) throw StateError('Not paired with ${target.title}');
    _deviceId = player.deviceId;
    _serverId = item.serverId;
    _sessionId = null;
    _sawPlaying = false;
    final itemIds = (queueItems == null || queueItems.isEmpty)
        ? <String>[item.id]
        : [for (final entry in queueItems) entry.id];
    final startIndex = queueItems == null || queueItems.isEmpty
        ? 0
        : queueItems.indexWhere((e) => e.id == item.id).clamp(0, 1 << 30);

    final client = clientFor(item.serverId);
    if (client != null) {
      final sessionId = await _findSession(client, player.deviceId);
      if (sessionId != null) {
        try {
          await client.sessionApi
              .sendPlayCommand(
                sessionId,
                playCommand: 'PlayNow',
                itemIds: itemIds,
                startIndex: startIndex,
                startPositionTicks: startPositionTicks,
                mediaSourceId: mediaSourceId,
                audioStreamIndex: audioStreamIndex,
                subtitleStreamIndex: subtitleStreamIndex,
              )
              .timeout(serverTimeout);
          _sessionId = sessionId;
          _route = LinkedPlayerRoute.server;
          return;
        } catch (_) {
          // Falls through to Nearby.
        }
      }
    }

    await controller.send(
      player.deviceId,
      player.code,
      LinkedPlay(
        itemIds: itemIds,
        startIndex: startIndex,
        startPositionTicks: startPositionTicks,
        mediaSourceId: mediaSourceId,
        audioStreamIndex: audioStreamIndex,
        subtitleStreamIndex: subtitleStreamIndex,
      ),
    );
    _route = LinkedPlayerRoute.nearby;
  }

  /// Sends a transport [command] over the active route, then the other
  /// one if that fails.
  Future<void> _command(String command, {int? seekPositionTicks}) async {
    final deviceId = _deviceId;
    if (deviceId == null) return;
    final player = store.find(deviceId);
    if (player == null) return;

    Future<bool> viaServer() async {
      final serverId = _serverId;
      final client = serverId == null ? null : clientFor(serverId);
      if (client == null) return false;
      final sessionId = _sessionId ?? await _findSession(client, deviceId);
      if (sessionId == null) return false;
      try {
        await client.sessionApi
            .sendPlayStateCommand(
              sessionId,
              command,
              seekPositionTicks: seekPositionTicks,
            )
            .timeout(serverTimeout);
        _sessionId = sessionId;
        _route = LinkedPlayerRoute.server;
        return true;
      } catch (_) {
        return false;
      }
    }

    Future<bool> viaNearby() async {
      try {
        await controller.send(
          deviceId,
          player.code,
          LinkedCommand(command: command, seekPositionTicks: seekPositionTicks),
        );
        _route = LinkedPlayerRoute.nearby;
        return true;
      } on LinkedPlayerUnreachable {
        return false;
      }
    }

    final first = _route == LinkedPlayerRoute.nearby ? viaNearby : viaServer;
    final second = _route == LinkedPlayerRoute.nearby ? viaServer : viaNearby;
    if (await first()) return;
    if (await second()) return;
    throw LinkedPlayerUnreachable('$command not delivered');
  }

  @override
  Future<void> play(CastTargetKind kind) => _command('Unpause');

  @override
  Future<void> pause(CastTargetKind kind) => _command('Pause');

  @override
  Future<void> seek(CastTargetKind kind, {required int positionTicks}) =>
      _command('Seek', seekPositionTicks: positionTicks);

  @override
  Future<void> nextTrack(CastTargetKind kind) => _command('NextTrack');

  @override
  Future<void> previousTrack(CastTargetKind kind) => _command('PreviousTrack');

  @override
  Future<void> stop(CastTargetKind kind) async {
    try {
      await _command('Stop');
    } finally {
      _deviceId = null;
      _serverId = null;
      _sessionId = null;
      _route = null;
    }
  }

  @override
  Future<double?> getVolume(CastTargetKind kind) async => null;

  @override
  Future<void> setVolume(CastTargetKind kind, {required double volume}) async {
    // The car's own volume knob owns the volume.
  }

  @override
  Future<RemotePlaybackSnapshot?> fetchRemoteSnapshot(
    CastTargetKind kind,
  ) async {
    final deviceId = _deviceId;
    if (deviceId == null) return null;
    if (_route == LinkedPlayerRoute.nearby) {
      final state = controller.stateOf(deviceId);
      if (state == null) return null;
      if (state.itemId != null) _sawPlaying = true;
      return RemotePlaybackSnapshot(
        state: state.itemId == null && _sawPlaying ? 'idle' : state.state,
        positionTicks: state.positionTicks,
        item: state.itemId == null
            ? null
            : AggregatedItem(
                id: state.itemId!,
                serverId: _serverId ?? '',
                rawData: {
                  'Id': state.itemId,
                  'Name': ?state.itemName,
                  'RunTimeTicks': ?state.durationTicks,
                },
              ),
      );
    }
    final serverId = _serverId;
    final sessionId = _sessionId;
    final client = serverId == null ? null : clientFor(serverId);
    if (client == null || sessionId == null) return null;
    try {
      final sessions = await client.sessionApi.getSessions().timeout(
        serverTimeout,
      );
      final session = sessions.cast<Map<String, dynamic>?>().firstWhere(
        (s) => s?['Id']?.toString() == sessionId,
        orElse: () => null,
      );
      if (session == null) {
        return _sawPlaying
            ? const RemotePlaybackSnapshot(state: 'idle', positionTicks: 0)
            : null;
      }
      final playState = session['PlayState'] as Map<String, dynamic>?;
      final nowPlaying = session['NowPlayingItem'] as Map<String, dynamic>?;
      final nowPlayingId = nowPlaying?['Id']?.toString();
      if (nowPlaying != null) _sawPlaying = true;
      return RemotePlaybackSnapshot(
        state: nowPlaying == null
            ? (_sawPlaying ? 'idle' : null)
            : (playState?['IsPaused'] as bool? ?? false)
            ? 'paused'
            : 'playing',
        positionTicks: (playState?['PositionTicks'] as num?)?.toInt() ?? 0,
        item: nowPlayingId == null
            ? null
            : AggregatedItem(
                id: nowPlayingId,
                serverId: serverId!,
                rawData: nowPlaying!,
              ),
      );
    } catch (_) {
      // The server dropped out; Nearby takes over the reports.
      _route = LinkedPlayerRoute.nearby;
      return null;
    }
  }
}

import 'dart:async';
import 'dart:convert';

import 'package:get_it/get_it.dart';
import 'package:playback_core/playback_core.dart';
import 'package:server_core/server_core.dart';

import '../../../auth/repositories/session_repository.dart';
import '../../../preference/user_preferences.dart';
import '../../models/aggregated_item.dart';
import '../../repositories/offline_repository.dart';
import 'linked_player_protocol.dart';
import 'linked_player_receiver.dart';
import 'linked_player_store.dart';
import 'nearby_link.dart';
import 'car_player_foreground.dart';

/// Runs this device as a linked player while the setting is on and someone
/// is signed in: advertises over Nearby, hands commands to the session's
/// remote-command handler, and reports playback.
class LinkedPlayerHost {
  LinkedPlayerHost(this._prefs);

  final UserPreferences _prefs;
  LinkedPlayerReceiver? _receiver;
  String? _advertisedAs;
  bool _syncing = false;
  bool _again = false;

  /// Starts following the setting. Idempotent.
  void start() {
    _prefs.removeListener(_onPrefs);
    _prefs.addListener(_onPrefs);
    _onPrefs();
  }

  void _onPrefs() => unawaited(_sync());

  Future<void> _sync() async {
    if (_syncing) {
      _again = true;
      return;
    }
    _syncing = true;
    try {
      do {
        _again = false;
        await _apply();
      } while (_again);
    } finally {
      _syncing = false;
    }
  }

  Future<void> _apply() async {
    await CarPlayerForeground.keepAlive(
      PlayServicesNearbyLink.isSupported &&
          _prefs.get(UserPreferences.linkedPlayerReceiverEnabled),
    );
    final getIt = GetIt.instance;
    final enabled =
        PlayServicesNearbyLink.isSupported &&
        _prefs.get(UserPreferences.linkedPlayerReceiverEnabled) &&
        getIt.isRegistered<MediaServerClient>() &&
        getIt.isRegistered<SessionRepository>();
    final client = enabled ? getIt<MediaServerClient>() : null;
    final name = _displayName(client);
    final want = client == null ? null : '$name|${client.deviceInfo.id}';
    if (want == _advertisedAs) return;

    await _receiver?.stop();
    _receiver = null;
    _advertisedAs = null;
    if (client == null) return;

    final store = getIt<LinkedPlayerStore>();
    await store.ensurePairingCode();
    final manager = getIt<PlaybackManager>();
    final receiver = LinkedPlayerReceiver(
      link: getIt<NearbyLink>(),
      pairingCode: () => _prefs.get(UserPreferences.linkedPlayerPairingCode),
      handleCommand: getIt<SessionRepository>().handleLinkedPlayerCommand,
      readState: () => _readState(manager),
      loadCatalog: _loadCatalog,
      stateChanges: _merge([
        manager.state.playingStream.map((_) {}),
        manager.state.durationStream.map((_) {}),
      ]),
    );
    if (await receiver.start(name: name, deviceId: client.deviceInfo.id)) {
      _receiver = receiver;
      _advertisedAs = want;
    }
  }

  static Stream<void> _merge(List<Stream<void>> streams) {
    late final StreamController<void> controller;
    final subs = <StreamSubscription<void>>[];
    controller = StreamController<void>.broadcast(
      onListen: () {
        for (final stream in streams) {
          subs.add(stream.listen(controller.add));
        }
      },
      onCancel: () {
        for (final sub in subs) {
          unawaited(sub.cancel());
        }
        subs.clear();
      },
    );
    return controller.stream;
  }

  String _displayName(MediaServerClient? client) {
    final custom = _prefs.get(UserPreferences.linkedPlayerReceiverName).trim();
    if (custom.isNotEmpty) return custom;
    return client?.deviceInfo.name ?? 'Car player';
  }

  static LinkedState _readState(PlaybackManager manager) {
    final item = manager.queueService.currentItem;
    final raw = item is AggregatedItem ? item.rawData : null;
    final id = raw?['Id']?.toString();
    final state = manager.state;
    return LinkedState(
      state: id == null ? null : (state.isPaused ? 'paused' : 'playing'),
      itemId: id,
      itemName: raw?['Name'] as String?,
      positionTicks: state.position.inMicroseconds * 10,
      durationTicks: state.duration == Duration.zero
          ? null
          : state.duration.inMicroseconds * 10,
    );
  }

  /// This device's downloaded videos, newest first, trimmed for the link.
  static Future<List<Map<String, dynamic>>> _loadCatalog() async {
    final rows = await GetIt.instance<OfflineRepository>().getItems(
      onlyCompleted: true,
    );
    rows.sort(
      (a, b) => (b.downloadedAt ?? DateTime(0)).compareTo(
        a.downloadedAt ?? DateTime(0),
      ),
    );
    return [
      for (final row in rows)
        if (row.type == 'Movie' || row.type == 'Episode' || row.type == 'Video')
          if (_decode(row.metadataJson) case final raw?)
            trimForLinkedCatalog(raw),
    ];
  }

  static Map<String, dynamic>? _decode(String json) {
    try {
      final value = jsonDecode(json);
      return value is Map<String, dynamic> ? value : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> dispose() async {
    _prefs.removeListener(_onPrefs);
    await _receiver?.stop();
    _receiver = null;
  }
}

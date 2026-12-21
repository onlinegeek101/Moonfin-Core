import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:server_core/server_core.dart';

import 'linked_player_protocol.dart';
import 'nearby_link.dart';

/// The player end of a linked-player link: a phone left in a car that
/// takes play and transport commands from a paired phone nearby, with no
/// internet, and reports what it is playing.
///
/// A controller only gets anything done after its first message carries
/// this player's pairing code. Commands are handed to [handleCommand] as
/// the server's own PlayNow and Playstate messages, so they run exactly
/// like a remote command from the server would, downloaded copies
/// included.
class LinkedPlayerReceiver {
  LinkedPlayerReceiver({
    required this.link,
    required this.pairingCode,
    required this.handleCommand,
    required this.readState,
    required this.loadCatalog,
    this.stateChanges,
    this.helloTimeout = const Duration(seconds: 10),
    this.stateInterval = const Duration(seconds: 3),
  });

  final NearbyLink link;

  /// The code a controller must send, read on every hello so a new code
  /// takes effect at once.
  final String Function() pairingCode;
  final Future<void> Function(ServerWebSocketMessage message) handleCommand;
  final LinkedState Function() readState;
  final Future<List<Map<String, dynamic>>> Function() loadCatalog;

  /// Fires when playback changes, for a prompt state report.
  final Stream<void>? stateChanges;
  final Duration helloTimeout;
  final Duration stateInterval;

  final _pending = <String, Timer>{};
  final _paired = <String>{};
  StreamSubscription<NearbyLinkEvent>? _eventsSub;
  StreamSubscription<void>? _stateSub;
  Timer? _stateTimer;
  bool _advertising = false;

  bool get isAdvertising => _advertising;
  Set<String> get pairedEndpoints => Set.unmodifiable(_paired);

  /// Starts advertising as [name] / [deviceId]. False when the radios
  /// could not be used (no permission, no Play services).
  Future<bool> start({required String name, required String deviceId}) async {
    if (_advertising) return true;
    if (!await link.ensurePermissions()) return false;
    _eventsSub ??= link.events.listen(_onEvent);
    _advertising = await link.startAdvertising(
      encodeLinkedPlayerName(name, deviceId),
    );
    if (_advertising) {
      _stateSub ??= stateChanges?.listen((_) => _pushState());
    }
    return _advertising;
  }

  Future<void> stop() async {
    _advertising = false;
    await link.stopAdvertising();
    for (final id in [..._paired, ..._pending.keys]) {
      await link.disconnect(id);
    }
    _clear();
    await _eventsSub?.cancel();
    _eventsSub = null;
    await _stateSub?.cancel();
    _stateSub = null;
  }

  void _clear() {
    for (final timer in _pending.values) {
      timer.cancel();
    }
    _pending.clear();
    _paired.clear();
    _stateTimer?.cancel();
    _stateTimer = null;
  }

  void _onEvent(NearbyLinkEvent event) {
    switch (event) {
      case NearbyConnected(:final endpointId):
        // Unpaired links get [helloTimeout] to say the code, then are
        // dropped so a stranger can't hold the radio.
        _pending[endpointId]?.cancel();
        _pending[endpointId] = Timer(helloTimeout, () {
          _pending.remove(endpointId);
          unawaited(link.disconnect(endpointId));
        });
      case NearbyDisconnected(:final endpointId):
        _pending.remove(endpointId)?.cancel();
        _paired.remove(endpointId);
        if (_paired.isEmpty) {
          _stateTimer?.cancel();
          _stateTimer = null;
        }
      case NearbyBytes(:final endpointId, :final bytes):
        final message = LinkedPlayerMessage.decode(bytes);
        if (message != null) unawaited(_onMessage(endpointId, message));
      case NearbyFound() || NearbyLost():
    }
  }

  Future<void> _onMessage(
    String endpointId,
    LinkedPlayerMessage message,
  ) async {
    if (!_paired.contains(endpointId)) {
      if (message is! LinkedHello) return;
      _pending.remove(endpointId)?.cancel();
      final expected = normalizePairingCode(pairingCode());
      final ok =
          expected.isNotEmpty &&
          normalizePairingCode(message.code) == expected &&
          message.version == linkedPlayerProtocolVersion;
      await link.send(endpointId, LinkedWelcome(accepted: ok));
      if (!ok) {
        await link.disconnect(endpointId);
        return;
      }
      _paired.add(endpointId);
      _stateTimer ??= Timer.periodic(stateInterval, (_) => _pushState());
      await _sendState(endpointId);
      return;
    }

    try {
      switch (message) {
        case LinkedPlay():
          if (message.itemIds.isEmpty) return;
          await handleCommand(
            PlayMessage(
              itemIds: message.itemIds,
              startIndex: message.startIndex,
              startPositionTicks: message.startPositionTicks,
              audioStreamIndex: message.audioStreamIndex,
              subtitleStreamIndex: message.subtitleStreamIndex,
              mediaSourceId: message.mediaSourceId,
            ),
          );
        case LinkedCommand(:final command, :final seekPositionTicks):
          if (command.isEmpty) return;
          await handleCommand(
            PlaystateMessage(
              command: command,
              seekPositionTicks: seekPositionTicks,
            ),
          );
        case LinkedCatalogRequest():
          await link.send(
            endpointId,
            LinkedCatalog(items: await loadCatalog()),
          );
          return;
        case LinkedHello():
          // Already paired; a repeat hello just asks for the state.
          break;
        case LinkedWelcome() || LinkedState() || LinkedCatalog():
          return;
      }
    } catch (e) {
      debugPrint('[LinkedPlayer] command failed: $e');
    }
    await _sendState(endpointId);
  }

  void _pushState() {
    for (final id in _paired) {
      unawaited(_sendState(id));
    }
  }

  Future<void> _sendState(String endpointId) async {
    try {
      await link.send(endpointId, readState());
    } catch (e) {
      debugPrint('[LinkedPlayer] state send failed: $e');
    }
  }
}

import 'dart:async';
import 'dart:typed_data';

import 'package:nearby_connections/nearby_connections.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../util/platform_detection.dart';
import 'linked_player_protocol.dart';

/// A nearby endpoint seen while discovering.
typedef NearbyEndpoint = ({String endpointId, String name});

/// Something that happened on the link.
sealed class NearbyLinkEvent {
  const NearbyLinkEvent(this.endpointId);
  final String endpointId;
}

class NearbyFound extends NearbyLinkEvent {
  const NearbyFound(super.endpointId, this.name);
  final String name;
}

class NearbyLost extends NearbyLinkEvent {
  const NearbyLost(super.endpointId);
}

class NearbyConnected extends NearbyLinkEvent {
  const NearbyConnected(super.endpointId);
}

class NearbyDisconnected extends NearbyLinkEvent {
  const NearbyDisconnected(super.endpointId);
}

class NearbyBytes extends NearbyLinkEvent {
  const NearbyBytes(super.endpointId, this.bytes);
  final Uint8List bytes;
}

/// The slice of Nearby Connections the linked player uses, so the player
/// and the controller can be tested against a fake link.
///
/// Nearby picks the transport itself (Bluetooth, BLE, or a direct Wi-Fi
/// link it upgrades to) and needs no internet.
abstract class NearbyLink {
  Stream<NearbyLinkEvent> get events;

  /// Asks for the radio permissions; false when any was refused.
  Future<bool> ensurePermissions();

  Future<bool> startAdvertising(String name);
  Future<void> stopAdvertising();
  Future<bool> startDiscovery(String name);
  Future<void> stopDiscovery();

  /// Connects to [endpointId]; [NearbyConnected] follows once both ends
  /// accepted.
  Future<bool> connect(String name, String endpointId);
  Future<void> disconnect(String endpointId);
  Future<void> send(String endpointId, LinkedPlayerMessage message);
}

/// [NearbyLink] on Google Play services. Android only: elsewhere every call
/// answers false or does nothing.
class PlayServicesNearbyLink implements NearbyLink {
  PlayServicesNearbyLink({Nearby? nearby}) : _nearby = nearby ?? Nearby();

  final Nearby _nearby;
  final _events = StreamController<NearbyLinkEvent>.broadcast();

  static bool get isSupported =>
      PlatformDetection.isAndroid && !PlatformDetection.isTV;

  @override
  Stream<NearbyLinkEvent> get events => _events.stream;

  @override
  Future<bool> ensurePermissions() async {
    if (!isSupported) return false;
    final statuses = await [
      Permission.location,
      Permission.bluetoothAdvertise,
      Permission.bluetoothConnect,
      Permission.bluetoothScan,
      Permission.nearbyWifiDevices,
    ].request();
    // Each is only asked where its Android version defines it; the others
    // come back granted or restricted, never denied.
    return statuses.values.every(
      (s) => s.isGranted || s.isLimited || s.isRestricted,
    );
  }

  void _onInitiated(String endpointId, ConnectionInfo info) {
    // Both ends accept at the radio level; the player then checks the
    // pairing code in the first message before acting on anything.
    unawaited(
      _nearby.acceptConnection(
        endpointId,
        onPayLoadRecieved: (id, payload) {
          final bytes = payload.bytes;
          if (payload.type == PayloadType.BYTES && bytes != null) {
            _events.add(NearbyBytes(id, bytes));
          }
        },
      ),
    );
  }

  void _onResult(String endpointId, Status status) {
    if (status == Status.CONNECTED) {
      _events.add(NearbyConnected(endpointId));
    } else {
      _events.add(NearbyDisconnected(endpointId));
    }
  }

  void _onDisconnected(String endpointId) =>
      _events.add(NearbyDisconnected(endpointId));

  @override
  Future<bool> startAdvertising(String name) async {
    if (!isSupported) return false;
    try {
      return await _nearby.startAdvertising(
        name,
        Strategy.P2P_STAR,
        serviceId: linkedPlayerServiceId,
        onConnectionInitiated: _onInitiated,
        onConnectionResult: _onResult,
        onDisconnected: _onDisconnected,
      );
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> stopAdvertising() async {
    if (!isSupported) return;
    await _nearby.stopAdvertising();
  }

  @override
  Future<bool> startDiscovery(String name) async {
    if (!isSupported) return false;
    try {
      return await _nearby.startDiscovery(
        name,
        Strategy.P2P_STAR,
        serviceId: linkedPlayerServiceId,
        onEndpointFound: (id, endpointName, _) =>
            _events.add(NearbyFound(id, endpointName)),
        onEndpointLost: (id) {
          if (id != null) _events.add(NearbyLost(id));
        },
      );
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> stopDiscovery() async {
    if (!isSupported) return;
    await _nearby.stopDiscovery();
  }

  @override
  Future<bool> connect(String name, String endpointId) async {
    if (!isSupported) return false;
    try {
      return await _nearby.requestConnection(
        name,
        endpointId,
        onConnectionInitiated: _onInitiated,
        onConnectionResult: _onResult,
        onDisconnected: _onDisconnected,
      );
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> disconnect(String endpointId) async {
    if (!isSupported) return;
    await _nearby.disconnectFromEndpoint(endpointId);
  }

  @override
  Future<void> send(String endpointId, LinkedPlayerMessage message) async {
    if (!isSupported) return;
    await _nearby.sendBytesPayload(endpointId, message.encode());
  }
}

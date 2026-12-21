import 'dart:async';

import 'package:moonfin/data/services/linked_player/linked_player_protocol.dart';
import 'package:moonfin/data/services/linked_player/nearby_link.dart';

/// Two or more in-memory radios that can find and connect to each other.
class FakeAir {
  final radios = <FakeNearbyLink>[];
  int _next = 0;
  String newId() => 'ep${_next++}';
}

class FakeNearbyLink implements NearbyLink {
  FakeNearbyLink(this.air) {
    air.radios.add(this);
    id = air.newId();
  }

  final FakeAir air;
  late final String id;
  final _events = StreamController<NearbyLinkEvent>.broadcast(sync: true);
  String? advertisedName;
  bool discovering = false;
  bool permissions = true;
  bool inRange = true;
  final connections = <String>{};
  final sent = <LinkedPlayerMessage>[];

  @override
  Stream<NearbyLinkEvent> get events => _events.stream;

  @override
  Future<bool> ensurePermissions() async => permissions;

  FakeNearbyLink? _byId(String endpointId) {
    for (final r in air.radios) {
      if (r.id == endpointId) return r;
    }
    return null;
  }

  @override
  Future<bool> startAdvertising(String name) async {
    advertisedName = name;
    for (final r in air.radios) {
      if (r.discovering && r != this && inRange) {
        r._events.add(NearbyFound(id, name));
      }
    }
    return true;
  }

  @override
  Future<void> stopAdvertising() async => advertisedName = null;

  @override
  Future<bool> startDiscovery(String name) async {
    discovering = true;
    for (final r in air.radios) {
      if (r != this && r.advertisedName != null && r.inRange) {
        _events.add(NearbyFound(r.id, r.advertisedName!));
      }
    }
    return true;
  }

  @override
  Future<void> stopDiscovery() async => discovering = false;

  @override
  Future<bool> connect(String name, String endpointId) async {
    final other = _byId(endpointId);
    if (other == null || !other.inRange) return false;
    connections.add(endpointId);
    other.connections.add(id);
    other._events.add(NearbyConnected(id));
    _events.add(NearbyConnected(endpointId));
    return true;
  }

  @override
  Future<void> disconnect(String endpointId) async {
    final other = _byId(endpointId);
    if (!connections.remove(endpointId)) return;
    other?.connections.remove(id);
    _events.add(NearbyDisconnected(endpointId));
    other?._events.add(NearbyDisconnected(id));
  }

  /// Simulates driving out of range: every link drops.
  Future<void> goOutOfRange() async {
    inRange = false;
    for (final endpointId in [...connections]) {
      await disconnect(endpointId);
    }
  }

  @override
  Future<void> send(String endpointId, LinkedPlayerMessage message) async {
    final other = _byId(endpointId);
    if (other == null || !connections.contains(endpointId)) {
      throw StateError('not connected');
    }
    sent.add(message);
    // Delivered on a later turn, like a real radio.
    final bytes = message.encode();
    scheduleMicrotask(() => other._events.add(NearbyBytes(id, bytes)));
  }
}

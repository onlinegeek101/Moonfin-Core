import 'dart:async';

import 'linked_player_protocol.dart';
import 'nearby_link.dart';

/// Why a nearby command could not be delivered.
class LinkedPlayerUnreachable implements Exception {
  const LinkedPlayerUnreachable(this.reason);
  final String reason;

  @override
  String toString() => 'Linked player unreachable: $reason';
}

/// The controller end of a linked-player link: finds a paired player
/// nearby, connects, says the pairing code, and then sends commands and
/// keeps its latest state. Connects on demand and reconnects after a drop.
class LinkedPlayerController {
  LinkedPlayerController({
    required this.link,
    required this.controllerName,
    this.findTimeout = const Duration(seconds: 15),
    this.connectTimeout = const Duration(seconds: 15),
  });

  final NearbyLink link;
  final String controllerName;
  final Duration findTimeout;
  final Duration connectTimeout;

  /// Endpoints seen while discovering, by the player's device id.
  final _seen = <String, String>{};
  final _names = <String, String>{};

  /// The live, paired endpoint per player device id.
  final _connected = <String, String>{};
  final _states = <String, LinkedState>{};
  final _stateController = StreamController<String>.broadcast();
  final _waiters = <Completer<void>>[];
  final _catalogs = <String, Completer<List<Map<String, dynamic>>>>{};
  StreamSubscription<NearbyLinkEvent>? _sub;
  bool _discovering = false;
  Future<String>? _connecting;
  String? _connectingDeviceId;

  /// Device ids whose state changed.
  Stream<String> get stateChanges => _stateController.stream;

  LinkedState? stateOf(String deviceId) => _states[deviceId];

  /// Players found nearby right now, device id to name.
  Map<String, String> get nearbyPlayers => Map.unmodifiable(_names);
  bool isConnected(String deviceId) => _connected.containsKey(deviceId);
  bool isNearby(String deviceId) =>
      _seen.containsKey(deviceId) || _connected.containsKey(deviceId);

  void _ensureListening() {
    _sub ??= link.events.listen(_onEvent);
  }

  String? _deviceIdOfEndpoint(String endpointId) {
    for (final e in _connected.entries) {
      if (e.value == endpointId) return e.key;
    }
    return null;
  }

  void _onEvent(NearbyLinkEvent event) {
    switch (event) {
      case NearbyFound(:final endpointId, :final name):
        final decoded = decodeLinkedPlayerName(name);
        if (decoded == null) return;
        _seen[decoded.deviceId] = endpointId;
        _names[decoded.deviceId] = decoded.name;
        _stateController.add(decoded.deviceId);
        _wake();
      case NearbyLost(:final endpointId):
        final lost = [
          for (final e in _seen.entries)
            if (e.value == endpointId) e.key,
        ];
        for (final deviceId in lost) {
          _seen.remove(deviceId);
          _names.remove(deviceId);
          _stateController.add(deviceId);
        }
      case NearbyDisconnected(:final endpointId):
        final deviceId = _deviceIdOfEndpoint(endpointId);
        if (deviceId != null) {
          _connected.remove(deviceId);
          _states.remove(deviceId);
          _stateController.add(deviceId);
        }
        _wake();
      case NearbyConnected():
        _wake();
      case NearbyBytes(:final endpointId, :final bytes):
        final message = LinkedPlayerMessage.decode(bytes);
        if (message == null) return;
        _lastMessage[endpointId] = message;
        final deviceId = _deviceIdOfEndpoint(endpointId);
        if (message is LinkedState && deviceId != null) {
          _states[deviceId] = message;
          _stateController.add(deviceId);
        } else if (message is LinkedCatalog && deviceId != null) {
          _catalogs.remove(deviceId)?.complete(message.items);
        }
        _wake();
    }
  }

  final _lastMessage = <String, LinkedPlayerMessage>{};

  void _wake() {
    for (final waiter in [..._waiters]) {
      if (!waiter.isCompleted) waiter.complete();
    }
    _waiters.clear();
  }

  /// Waits until [test] holds, re-checking after every link event.
  Future<T> _until<T>(T? Function() test, Duration timeout, String what) async {
    final deadline = DateTime.now().add(timeout);
    while (true) {
      final value = test();
      if (value != null) return value;
      final left = deadline.difference(DateTime.now());
      if (left <= Duration.zero) throw LinkedPlayerUnreachable(what);
      final waiter = Completer<void>();
      _waiters.add(waiter);
      await waiter.future.timeout(left, onTimeout: () {});
    }
  }

  /// Starts looking for players, so a later [ensureConnected] is quick.
  Future<void> startDiscovery() async {
    _ensureListening();
    if (_discovering) return;
    if (!await link.ensurePermissions()) return;
    _discovering = await link.startDiscovery(controllerName);
  }

  Future<void> stopDiscovery() async {
    if (!_discovering) return;
    _discovering = false;
    await link.stopDiscovery();
  }

  /// The paired endpoint for [deviceId], connecting and pairing with
  /// [code] first when needed. Throws [LinkedPlayerUnreachable].
  Future<String> ensureConnected(String deviceId, String code) {
    final existing = _connected[deviceId];
    if (existing != null) return Future.value(existing);
    if (_connecting != null && _connectingDeviceId == deviceId) {
      return _connecting!;
    }
    _connectingDeviceId = deviceId;
    return _connecting = _connect(deviceId, code).whenComplete(() {
      _connecting = null;
      _connectingDeviceId = null;
    });
  }

  Future<String> _connect(String deviceId, String code) async {
    _ensureListening();
    if (!await link.ensurePermissions()) {
      throw const LinkedPlayerUnreachable('no radio permission');
    }
    await startDiscovery();
    final endpointId = await _until(
      () => _seen[deviceId],
      findTimeout,
      'not found nearby',
    );
    // Discovery slows a connection down, so it pauses while connecting.
    await stopDiscovery();
    _lastMessage.remove(endpointId);
    var connected = false;
    final sub = link.events.listen((e) {
      if (e is NearbyConnected && e.endpointId == endpointId) connected = true;
    });
    try {
      if (!await link.connect(controllerName, endpointId)) {
        throw const LinkedPlayerUnreachable('connection refused');
      }
      await _until(
        () => connected ? true : null,
        connectTimeout,
        'connection timed out',
      );
      await link.send(
        endpointId,
        LinkedHello(
          code: code,
          version: linkedPlayerProtocolVersion,
          controllerName: controllerName,
        ),
      );
      final welcome = await _until(
        () => switch (_lastMessage[endpointId]) {
          final LinkedWelcome w => w,
          _ => null,
        },
        connectTimeout,
        'no answer to pairing',
      );
      if (!welcome.accepted) {
        await link.disconnect(endpointId);
        throw const LinkedPlayerUnreachable('pairing code rejected');
      }
      _connected[deviceId] = endpointId;
      return endpointId;
    } on LinkedPlayerUnreachable {
      rethrow;
    } catch (e) {
      throw LinkedPlayerUnreachable(e.toString());
    } finally {
      await sub.cancel();
    }
  }

  /// Sends [message] to the player, connecting first when needed.
  Future<void> send(
    String deviceId,
    String code,
    LinkedPlayerMessage message,
  ) async {
    final endpointId = await ensureConnected(deviceId, code);
    try {
      await link.send(endpointId, message);
    } catch (e) {
      _connected.remove(deviceId);
      throw LinkedPlayerUnreachable(e.toString());
    }
  }

  /// The player's downloaded videos.
  Future<List<Map<String, dynamic>>> fetchCatalog(
    String deviceId,
    String code, {
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final completer = _catalogs.putIfAbsent(
      deviceId,
      Completer<List<Map<String, dynamic>>>.new,
    );
    await send(deviceId, code, const LinkedCatalogRequest());
    return completer.future.timeout(
      timeout,
      onTimeout: () {
        _catalogs.remove(deviceId);
        throw const LinkedPlayerUnreachable('no catalog');
      },
    );
  }

  Future<void> disconnect(String deviceId) async {
    final endpointId = _connected.remove(deviceId);
    if (endpointId != null) await link.disconnect(endpointId);
  }

  Future<void> dispose() async {
    await stopDiscovery();
    for (final endpointId in _connected.values) {
      await link.disconnect(endpointId);
    }
    _connected.clear();
    await _sub?.cancel();
    await _stateController.close();
  }
}

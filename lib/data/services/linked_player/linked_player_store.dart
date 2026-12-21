import 'dart:convert';
import 'dart:math';

import '../../../preference/user_preferences.dart';
import 'linked_player_protocol.dart';

/// A player this device has paired with.
class PairedLinkedPlayer {
  const PairedLinkedPlayer({
    required this.deviceId,
    required this.name,
    required this.code,
  });

  final String deviceId;
  final String name;
  final String code;

  Map<String, String> toJson() => {
    'deviceId': deviceId,
    'name': name,
    'code': code,
  };
}

/// Reads and writes the paired players and this device's own player
/// settings in [UserPreferences].
class LinkedPlayerStore {
  LinkedPlayerStore(this._prefs);

  final UserPreferences _prefs;

  List<PairedLinkedPlayer> get paired {
    final raw = _prefs.get(UserPreferences.linkedPlayersPaired);
    if (raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw);
      if (list is! List) return const [];
      return [
        for (final entry in list)
          if (entry is Map &&
              entry['deviceId'] is String &&
              entry['code'] is String)
            PairedLinkedPlayer(
              deviceId: entry['deviceId'] as String,
              name: entry['name'] as String? ?? '',
              code: entry['code'] as String,
            ),
      ];
    } catch (_) {
      return const [];
    }
  }

  PairedLinkedPlayer? find(String deviceId) {
    for (final player in paired) {
      if (player.deviceId == deviceId) return player;
    }
    return null;
  }

  /// Adds or replaces the player with [player]'s device id.
  Future<void> save(PairedLinkedPlayer player) => _write([
    for (final p in paired)
      if (p.deviceId != player.deviceId) p,
    player,
  ]);

  Future<void> forget(String deviceId) => _write([
    for (final p in paired)
      if (p.deviceId != deviceId) p,
  ]);

  Future<void> _write(List<PairedLinkedPlayer> players) => _prefs.set(
    UserPreferences.linkedPlayersPaired,
    players.isEmpty ? '' : jsonEncode([for (final p in players) p.toJson()]),
  );

  /// This device's pairing code as a player, made on first use: six
  /// characters without look-alikes (no 0/O, 1/I).
  Future<String> ensurePairingCode({Random? random}) async {
    final existing = normalizePairingCode(
      _prefs.get(UserPreferences.linkedPlayerPairingCode),
    );
    if (existing.isNotEmpty) return existing;
    const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final rng = random ?? Random.secure();
    final code = String.fromCharCodes([
      for (var i = 0; i < 6; i++)
        alphabet.codeUnitAt(rng.nextInt(alphabet.length)),
    ]);
    await _prefs.set(UserPreferences.linkedPlayerPairingCode, code);
    return code;
  }

  /// A new pairing code; controllers paired with the old one must pair
  /// again.
  Future<String> resetPairingCode() async {
    await _prefs.set(UserPreferences.linkedPlayerPairingCode, '');
    return ensurePairingCode();
  }
}

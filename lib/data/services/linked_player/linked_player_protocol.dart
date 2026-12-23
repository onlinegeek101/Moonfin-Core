import 'dart:convert';
import 'dart:typed_data';

/// The service id both ends of a linked-player link advertise and discover
/// on. Only Roxy builds speak it.
const linkedPlayerServiceId = 'org.moonfin.linkedplayer';

/// Protocol version; a receiver drops a controller on another major version.
const linkedPlayerProtocolVersion = 1;

/// How a linked player names itself to nearby controllers:
/// `<name>|<deviceId>`. The device id is the player's server device id, so
/// a controller can match it to the player's server session when either
/// phone has internet.
String encodeLinkedPlayerName(String name, String deviceId) =>
    '${name.replaceAll('|', ' ')}|$deviceId';

/// The name and device id in an advertised endpoint name, or null when it
/// isn't one of ours.
({String name, String deviceId})? decodeLinkedPlayerName(String raw) {
  final bar = raw.lastIndexOf('|');
  if (bar <= 0 || bar == raw.length - 1) return null;
  return (name: raw.substring(0, bar), deviceId: raw.substring(bar + 1));
}

/// Normalizes a pairing code the way both ends compare it: digits and
/// letters only, upper case, so "ab-12 cd" and "AB12CD" match.
String normalizePairingCode(String code) =>
    code.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');

/// One message on a linked-player link.
sealed class LinkedPlayerMessage {
  const LinkedPlayerMessage();

  Map<String, Object?> toJson();

  Uint8List encode() => Uint8List.fromList(utf8.encode(jsonEncode(toJson())));

  /// Null for anything malformed or unknown, which both ends ignore.
  static LinkedPlayerMessage? decode(Uint8List bytes) {
    try {
      final json = jsonDecode(utf8.decode(bytes));
      if (json is! Map<String, dynamic>) return null;
      return fromJson(json);
    } catch (_) {
      return null;
    }
  }

  static LinkedPlayerMessage? fromJson(Map<String, dynamic> json) {
    int? ticks(String key) => (json[key] as num?)?.toInt();
    return switch (json['t']) {
      'hello' => LinkedHello(
        code: json['code'] as String? ?? '',
        version: ticks('v') ?? 0,
        controllerName: json['name'] as String? ?? '',
      ),
      'welcome' => LinkedWelcome(accepted: json['ok'] == true),
      'play' => LinkedPlay(
        itemIds: [
          for (final id in (json['ids'] as List?) ?? const []) id.toString(),
        ],
        startIndex: ticks('index') ?? 0,
        startPositionTicks: ticks('ticks'),
        audioStreamIndex: ticks('audio'),
        subtitleStreamIndex: ticks('sub'),
        mediaSourceId: json['source'] as String?,
      ),
      'cmd' => LinkedCommand(
        command: json['c'] as String? ?? '',
        seekPositionTicks: ticks('ticks'),
      ),
      'state' => LinkedState(
        state: json['state'] as String?,
        itemId: json['item'] as String?,
        itemName: json['name'] as String?,
        positionTicks: ticks('ticks') ?? 0,
        durationTicks: ticks('dur'),
      ),
      'catalogRequest' => const LinkedCatalogRequest(),
      'catalog' => LinkedCatalog(
        items: [
          for (final raw in (json['items'] as List?) ?? const [])
            if (raw is Map<String, dynamic>) raw,
        ],
      ),
      _ => null,
    };
  }
}

/// Controller to player, first thing after connecting.
class LinkedHello extends LinkedPlayerMessage {
  const LinkedHello({
    required this.code,
    required this.version,
    required this.controllerName,
  });

  final String code;
  final int version;
  final String controllerName;

  @override
  Map<String, Object?> toJson() => {
    't': 'hello',
    'code': code,
    'v': version,
    'name': controllerName,
  };
}

/// Player to controller: whether the pairing code matched.
class LinkedWelcome extends LinkedPlayerMessage {
  const LinkedWelcome({required this.accepted});

  final bool accepted;

  @override
  Map<String, Object?> toJson() => {'t': 'welcome', 'ok': accepted};
}

/// Controller to player: play these items, the same as a server PlayNow.
class LinkedPlay extends LinkedPlayerMessage {
  const LinkedPlay({
    required this.itemIds,
    this.startIndex = 0,
    this.startPositionTicks,
    this.audioStreamIndex,
    this.subtitleStreamIndex,
    this.mediaSourceId,
  });

  final List<String> itemIds;
  final int startIndex;
  final int? startPositionTicks;
  final int? audioStreamIndex;
  final int? subtitleStreamIndex;
  final String? mediaSourceId;

  @override
  Map<String, Object?> toJson() => {
    't': 'play',
    'ids': itemIds,
    'index': startIndex,
    'ticks': ?startPositionTicks,
    'audio': ?audioStreamIndex,
    'sub': ?subtitleStreamIndex,
    'source': ?mediaSourceId,
  };
}

/// Controller to player: a transport command with the server's names
/// (Pause, Unpause, Stop, Seek, NextTrack, PreviousTrack, PlayPause).
class LinkedCommand extends LinkedPlayerMessage {
  const LinkedCommand({required this.command, this.seekPositionTicks});

  final String command;
  final int? seekPositionTicks;

  @override
  Map<String, Object?> toJson() => {
    't': 'cmd',
    'c': command,
    'ticks': ?seekPositionTicks,
  };
}

/// Player to controller: what it is doing now. [state] is 'playing',
/// 'paused', or null when nothing is loaded.
class LinkedState extends LinkedPlayerMessage {
  const LinkedState({
    this.state,
    this.itemId,
    this.itemName,
    this.positionTicks = 0,
    this.durationTicks,
  });

  final String? state;
  final String? itemId;
  final String? itemName;
  final int positionTicks;
  final int? durationTicks;

  @override
  Map<String, Object?> toJson() => {
    't': 'state',
    'state': state,
    'item': ?itemId,
    'name': ?itemName,
    'ticks': positionTicks,
    'dur': ?durationTicks,
  };
}

/// Controller to player: send what you have downloaded.
class LinkedCatalogRequest extends LinkedPlayerMessage {
  const LinkedCatalogRequest();

  @override
  Map<String, Object?> toJson() => {'t': 'catalogRequest'};
}

/// Player to controller: its downloaded videos, as trimmed server item
/// records (Id, Name, Type, SeriesId, SeriesName, ParentIndexNumber,
/// IndexNumber, RunTimeTicks, UserData).
class LinkedCatalog extends LinkedPlayerMessage {
  const LinkedCatalog({required this.items});

  final List<Map<String, dynamic>> items;

  @override
  Map<String, Object?> toJson() => {'t': 'catalog', 'items': items};
}

/// Server item fields a catalog entry keeps.
const linkedCatalogFields = [
  'Id',
  'Name',
  'Type',
  'MediaType',
  'SeriesId',
  'SeriesName',
  'SeasonId',
  'ParentIndexNumber',
  'IndexNumber',
  'RunTimeTicks',
  'ProductionYear',
  'UserData',
  'ImageTags',
  'SeriesPrimaryImageTag',
  'BackdropImageTags',
  'ParentBackdropImageTags',
  'ParentBackdropItemId',
  'ParentLogoItemId',
  'ParentLogoImageTag',
];

/// [raw] cut down to [linkedCatalogFields], so a catalog of a few hundred
/// items stays small enough for a Bluetooth-only link.
Map<String, dynamic> trimForLinkedCatalog(Map<String, dynamic> raw) => {
  for (final key in linkedCatalogFields)
    if (raw[key] != null) key: raw[key],
};

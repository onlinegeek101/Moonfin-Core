import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/playback/car_remote_bridge.dart';

void main() {
  group('CarRemoteBridge.metaLine', () {
    test('reads like Apple TV', () {
      expect(
        CarRemoteBridge.metaLine({
          'CommunityRating': 7.43,
          'ProductionYear': 2004,
          'Genres': ['Comedy', 'Drama', 'Family'],
          'OfficialRating': 'PG',
          'RunTimeTicks': 112 * 60 * 10000000,
        }),
        '★ 7.4 · 2004 · Comedy, Drama · PG · 1h 52m',
      );
    });

    test('leaves out what is missing', () {
      expect(
        CarRemoteBridge.metaLine({'RunTimeTicks': 24 * 60 * 10000000}),
        '24m',
      );
      expect(CarRemoteBridge.metaLine({}), '');
    });
  });
}

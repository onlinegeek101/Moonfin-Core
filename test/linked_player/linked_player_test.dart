import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/services/cast/cast_target.dart';
import 'package:moonfin/data/services/cast/linked_player_cast_provider.dart';
import 'package:moonfin/data/services/linked_player/linked_player_controller.dart';
import 'package:moonfin/data/services/linked_player/linked_player_protocol.dart';
import 'package:moonfin/data/services/linked_player/linked_player_receiver.dart';
import 'package:moonfin/data/services/linked_player/linked_player_store.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_nearby.dart';

class _MockClient extends Mock implements MediaServerClient {}

class _MockSessionApi extends Mock implements SessionApi {}

Future<void> settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('protocol', () {
    test('every message survives a round trip', () {
      const messages = <LinkedPlayerMessage>[
        LinkedHello(code: 'AB12CD', version: 1, controllerName: 'TJ'),
        LinkedWelcome(accepted: true),
        LinkedPlay(itemIds: ['a', 'b'], startIndex: 1, startPositionTicks: 50),
        LinkedCommand(command: 'Seek', seekPositionTicks: 900),
        LinkedState(
          state: 'paused',
          itemId: 'a',
          itemName: 'A',
          positionTicks: 7,
        ),
        LinkedCatalogRequest(),
        LinkedCatalog(
          items: [
            {'Id': 'a', 'Name': 'A'},
          ],
        ),
      ];
      for (final m in messages) {
        final back = LinkedPlayerMessage.decode(m.encode());
        expect(back?.toJson(), m.toJson());
      }
    });

    test('garbage decodes to null', () {
      expect(LinkedPlayerMessage.decode(Uint8List.fromList([1, 2, 3])), isNull);
    });

    test('names carry the device id and codes normalize', () {
      final name = encodeLinkedPlayerName('Sienna|van', 'dev-1');
      expect(decodeLinkedPlayerName(name), (
        name: 'Sienna van',
        deviceId: 'dev-1',
      ));
      expect(decodeLinkedPlayerName('other app'), isNull);
      expect(normalizePairingCode('ab-12 cd'), 'AB12CD');
    });

    test('catalog entries are trimmed', () {
      expect(
        trimForLinkedCatalog({'Id': 'a', 'Name': 'A', 'Overview': 'long'}),
        {'Id': 'a', 'Name': 'A'},
      );
    });
  });

  group('player and remote over Nearby', () {
    late FakeAir air;
    late FakeNearbyLink carRadio;
    late FakeNearbyLink phoneRadio;
    late List<ServerWebSocketMessage> handled;
    late LinkedPlayerReceiver receiver;
    late LinkedPlayerController controller;
    var code = 'SIENNA';

    setUp(() async {
      air = FakeAir();
      carRadio = FakeNearbyLink(air);
      phoneRadio = FakeNearbyLink(air);
      handled = [];
      code = 'SIENNA';
      receiver = LinkedPlayerReceiver(
        link: carRadio,
        pairingCode: () => code,
        handleCommand: (m) async => handled.add(m),
        readState: () => const LinkedState(
          state: 'playing',
          itemId: 'ep1',
          itemName: 'Episode 1',
          positionTicks: 1000,
        ),
        loadCatalog: () async => [
          {'Id': 'ep1', 'Name': 'Episode 1', 'Type': 'Episode'},
        ],
        helloTimeout: const Duration(milliseconds: 200),
        stateInterval: const Duration(hours: 1),
      );
      expect(await receiver.start(name: 'Sienna', deviceId: 'car'), isTrue);
      controller = LinkedPlayerController(
        link: phoneRadio,
        controllerName: 'phone',
        findTimeout: const Duration(seconds: 1),
        connectTimeout: const Duration(seconds: 1),
      );
    });

    tearDown(() async {
      await receiver.stop();
      await controller.dispose();
    });

    test(
      'pairs with the right code and runs commands as server messages',
      () async {
        await controller.send(
          'car',
          'sienna',
          const LinkedPlay(itemIds: ['ep1'], startPositionTicks: 42),
        );
        await controller.send(
          'car',
          'sienna',
          const LinkedCommand(command: 'Seek', seekPositionTicks: 99),
        );
        await settle();

        expect(handled, hasLength(2));
        final play = handled[0] as PlayMessage;
        expect(play.itemIds, ['ep1']);
        expect(play.startPositionTicks, 42);
        final seek = handled[1] as PlaystateMessage;
        expect(seek.command, 'Seek');
        expect(seek.seekPositionTicks, 99);
        expect(controller.stateOf('car')?.itemId, 'ep1');
        expect(controller.nearbyPlayers, {'car': 'Sienna'});
      },
    );

    test('a wrong code is refused and nothing runs', () async {
      await expectLater(
        controller.send('car', 'WRONG', const LinkedCommand(command: 'Pause')),
        throwsA(isA<LinkedPlayerUnreachable>()),
      );
      await settle();
      expect(handled, isEmpty);
      expect(receiver.pairedEndpoints, isEmpty);
    });

    test('an unpaired link is dropped after the hello timeout', () async {
      await phoneRadio.startDiscovery('x');
      await phoneRadio.connect('x', carRadio.id);
      // Says nothing.
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(carRadio.connections, isEmpty);
    });

    test('commands from an unpaired link are ignored', () async {
      await phoneRadio.connect('x', carRadio.id);
      await phoneRadio.send(carRadio.id, const LinkedCommand(command: 'Stop'));
      await settle();
      expect(handled, isEmpty);
    });

    test('the catalog comes back over the link', () async {
      final items = await controller.fetchCatalog('car', 'SIENNA');
      expect(items.single['Id'], 'ep1');
    });

    test('a player out of range is reported unreachable', () async {
      await carRadio.goOutOfRange();
      await carRadio.stopAdvertising();
      await expectLater(
        controller.send('car', 'SIENNA', const LinkedCommand(command: 'Pause')),
        throwsA(isA<LinkedPlayerUnreachable>()),
      );
    });

    test('reconnects after the link drops', () async {
      await controller.send(
        'car',
        'SIENNA',
        const LinkedCommand(command: 'Pause'),
      );
      await phoneRadio.disconnect(carRadio.id);
      await settle();
      expect(controller.isConnected('car'), isFalse);
      await controller.send(
        'car',
        'SIENNA',
        const LinkedCommand(command: 'Unpause'),
      );
      await settle();
      expect(handled.whereType<PlaystateMessage>().map((m) => m.command), [
        'Pause',
        'Unpause',
      ]);
    });
  });

  group('LinkedPlayerCastProvider', () {
    late FakeAir air;
    late FakeNearbyLink carRadio;
    late List<ServerWebSocketMessage> nearbyHandled;
    late LinkedPlayerReceiver receiver;
    late LinkedPlayerController controller;
    late LinkedPlayerStore store;
    late _MockClient client;
    late _MockSessionApi sessions;
    late LinkedPlayerCastProvider provider;
    var online = true;

    const target = CastTarget(
      id: 'car',
      kind: CastTargetKind.linkedPlayer,
      title: 'Sienna',
    );
    final item = AggregatedItem(id: 'ep1', serverId: 'srv', rawData: const {});

    setUp(() async {
      SharedPreferences.setMockInitialValues(const {});
      final prefsStore = PreferenceStore();
      await prefsStore.init();
      store = LinkedPlayerStore(UserPreferences(prefsStore));
      await store.save(
        const PairedLinkedPlayer(
          deviceId: 'car',
          name: 'Sienna',
          code: 'SIENNA',
        ),
      );

      air = FakeAir();
      carRadio = FakeNearbyLink(air);
      nearbyHandled = [];
      receiver = LinkedPlayerReceiver(
        link: carRadio,
        pairingCode: () => 'SIENNA',
        handleCommand: (m) async => nearbyHandled.add(m),
        readState: () => const LinkedState(),
        loadCatalog: () async => const [],
        stateInterval: const Duration(hours: 1),
      );
      await receiver.start(name: 'Sienna', deviceId: 'car');
      controller = LinkedPlayerController(
        link: FakeNearbyLink(air),
        controllerName: 'phone',
        findTimeout: const Duration(seconds: 1),
        connectTimeout: const Duration(seconds: 1),
      );

      online = true;
      client = _MockClient();
      sessions = _MockSessionApi();
      when(() => client.sessionApi).thenReturn(sessions);
      when(
        () => sessions.getSessions(
          controllableByUserId: any(named: 'controllableByUserId'),
          activeWithinSeconds: any(named: 'activeWithinSeconds'),
        ),
      ).thenAnswer((_) async {
        if (!online) throw StateError('offline');
        return [
          {'Id': 'sess-car', 'DeviceId': 'car', 'SupportsMediaControl': true},
          {'Id': 'sess-tv', 'DeviceId': 'tv'},
        ];
      });
      when(
        () => sessions.sendPlayCommand(
          any(),
          playCommand: any(named: 'playCommand'),
          itemIds: any(named: 'itemIds'),
          startPositionTicks: any(named: 'startPositionTicks'),
          mediaSourceId: any(named: 'mediaSourceId'),
          audioStreamIndex: any(named: 'audioStreamIndex'),
          subtitleStreamIndex: any(named: 'subtitleStreamIndex'),
          startIndex: any(named: 'startIndex'),
        ),
      ).thenAnswer((_) async {
        if (!online) throw StateError('offline');
      });
      when(
        () => sessions.sendPlayStateCommand(
          any(),
          any(),
          seekPositionTicks: any(named: 'seekPositionTicks'),
        ),
      ).thenAnswer((_) async {
        if (!online) throw StateError('offline');
      });

      provider = LinkedPlayerCastProvider(
        store: store,
        controller: controller,
        clientFor: (_) => client,
        serverTimeout: const Duration(milliseconds: 200),
      );
    });

    tearDown(() async {
      await receiver.stop();
      await controller.dispose();
    });

    test('lists paired players as targets', () async {
      final targets = await provider.discoverTargets(item);
      expect(targets.single.title, 'Sienna');
      expect(targets.single.kind, CastTargetKind.linkedPlayer);
    });

    test('lists nothing while turned off, as on a TV by default', () async {
      final off = LinkedPlayerCastProvider(
        store: store,
        controller: controller,
        clientFor: (_) => client,
        isEnabled: () => false,
      );
      expect(await off.discoverTargets(item), isEmpty);
    });

    test('with internet it goes through the server', () async {
      await provider.playToTarget(target, item: item);
      expect(provider.activeRoute, LinkedPlayerRoute.server);
      verify(
        () => sessions.sendPlayCommand(
          'sess-car',
          playCommand: 'PlayNow',
          itemIds: ['ep1'],
          startPositionTicks: any(named: 'startPositionTicks'),
          mediaSourceId: any(named: 'mediaSourceId'),
          audioStreamIndex: any(named: 'audioStreamIndex'),
          subtitleStreamIndex: any(named: 'subtitleStreamIndex'),
          startIndex: 0,
        ),
      ).called(1);
      expect(nearbyHandled, isEmpty);
    });

    test('without internet it goes over Nearby', () async {
      online = false;
      await provider.playToTarget(target, item: item);
      await settle();
      expect(provider.activeRoute, LinkedPlayerRoute.nearby);
      expect((nearbyHandled.single as PlayMessage).itemIds, ['ep1']);
    });

    test(
      'a command switches to Nearby when the server drops mid-trip',
      () async {
        await provider.playToTarget(target, item: item);
        online = false;
        await provider.pause(CastTargetKind.linkedPlayer);
        await settle();
        expect(provider.activeRoute, LinkedPlayerRoute.nearby);
        expect((nearbyHandled.single as PlaystateMessage).command, 'Pause');
      },
    );

    test('fails only when neither route works', () async {
      online = false;
      await carRadio.goOutOfRange();
      await carRadio.stopAdvertising();
      await expectLater(
        provider.playToTarget(target, item: item),
        throwsA(isA<LinkedPlayerUnreachable>()),
      );
    });
  });

  group('LinkedPlayerStore', () {
    test(
      'saves, replaces and forgets players; makes a readable code',
      () async {
        SharedPreferences.setMockInitialValues(const {});
        final prefsStore = PreferenceStore();
        await prefsStore.init();
        final store = LinkedPlayerStore(UserPreferences(prefsStore));
        await store.save(
          const PairedLinkedPlayer(deviceId: 'a', name: 'Van', code: 'X'),
        );
        await store.save(
          const PairedLinkedPlayer(deviceId: 'a', name: 'Sienna', code: 'Y'),
        );
        expect(store.paired.single.name, 'Sienna');
        await store.forget('a');
        expect(store.paired, isEmpty);

        final code = await store.ensurePairingCode();
        expect(code, matches(RegExp(r'^[A-HJ-NP-Z2-9]{6}$')));
        expect(await store.ensurePairingCode(), code);
        expect(await store.resetPairingCode(), isNot(code));
      },
    );
  });
}

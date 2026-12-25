// Bağlanırken telefonun Bluetooth kütüphanesinden ne istendiği. Radyo YOK.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/ble/ble.dart';
import 'package:opento66/src/ble/reactive_ble_transport.dart';
import 'package:opento66/src/core/app_config.dart';

class _FakeBle implements FlutterReactiveBle {
  Map<Uuid, List<Uuid>>? requested;
  int fullDiscoveries = 0;

  /// Doluysa bağlantı bu akışı verir.
  Stream<ConnectionStateUpdate>? updates;

  @override
  Stream<ConnectionStateUpdate> connectToDevice({
    required String id,
    Map<Uuid, List<Uuid>>? servicesWithCharacteristicsToDiscover,
    Duration? connectionTimeout,
  }) {
    requested = servicesWithCharacteristicsToDiscover;
    if (updates case final u?) return u;
    return Stream.value(
      ConnectionStateUpdate(
        deviceId: id,
        connectionState: DeviceConnectionState.connected,
        failure: null,
      ),
    );
  }

  @override
  Future<void> requestConnectionPriority({
    required String deviceId,
    required ConnectionPriority priority,
  }) async {}

  @override
  Future<void> discoverAllServices(String deviceId) async => fullDiscoveries++;

  @override
  Future<List<Service>> getDiscoveredServices(String deviceId) async => [];

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// iOS'un verdiği biçimde kopma. Metin telefonun dilindedir.
ConnectionStateUpdate _dropped(int code) => ConnectionStateUpdate(
  deviceId: 'AA',
  connectionState: DeviceConnectionState.disconnected,
  failure: GenericFailure(
    code: ConnectionError.failedToConnect,
    message: 'Error Domain=CBErrorDomain Code=$code "Yerel dilde bir metin."',
  ),
);

const _up = ConnectionStateUpdate(
  deviceId: 'AA',
  connectionState: DeviceConnectionState.connected,
  failure: null,
);

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  group('kopma nedeni', () {
    test('aracın sildiği eşleşme ayrı bir hatadır, yeniden denenmez', () async {
      final ble = _FakeBle()..updates = Stream.value(_dropped(14));
      await expectLater(
        ReactiveBleTransport(injected: ble).connect('AA'),
        throwsA(
          isA<BlePairingLostException>().having(
            (e) => e.retryable,
            'retryable',
            isFalse,
          ),
        ),
      );
    });

    test('diğer kopmalar geçici sayılır', () async {
      for (final code in [6, 7, 140]) {
        final ble = _FakeBle()..updates = Stream.value(_dropped(code));
        await expectLater(
          ReactiveBleTransport(injected: ble).connect('AA'),
          throwsA(
            isA<BleTransportException>()
                .having(
                  (e) => e is BlePairingLostException,
                  'silinmiş',
                  isFalse,
                )
                .having((e) => e.retryable, 'retryable', isTrue),
          ),
          reason: '$code',
        );
      }
    });

    test(
      'bağlandıktan sonra kopunca neden, kopma bilgisinden önce gelir',
      () async {
        final updates = StreamController<ConnectionStateUpdate>();
        addTearDown(updates.close);
        final transport = ReactiveBleTransport(
          injected: _FakeBle()..updates = updates.stream,
        );
        updates.add(_up);
        await transport.connect('AA');
        final seen = <Object>[];
        transport.linkState.listen(seen.add, onError: seen.add);
        updates.add(_dropped(14));
        await pumpEventQueue();
        expect(seen, [
          isA<BlePairingLostException>(),
          BleLinkState.disconnected,
        ]);
      },
    );
  });

  for (final (platform, full) in [
    (TargetPlatform.iOS, 0),
    (TargetPlatform.android, 1),
  ]) {
    test('${platform.name}: bütün servisler $full kez taranır', () async {
      debugDefaultTargetPlatformOverride = platform;
      final ble = _FakeBle();
      final transport = ReactiveBleTransport(injected: ble);
      await transport.connect('AA');
      if (platform == TargetPlatform.iOS) {
        expect(ble.requested?.keys, [Uuid.parse(BleGatt.serviceUuid)]);
        expect(
          ble.requested?.values.single,
          hasLength(SmartAccessChar.values.length),
        );
      } else {
        expect(ble.requested, isNull);
      }
      // Servis yoksa bağlantı yine baştan reddedilir.
      await expectLater(
        transport.discoverServices(),
        throwsA(isA<BleTransportException>()),
      );
      expect(ble.fullDiscoveries, full);
    });
  }
}

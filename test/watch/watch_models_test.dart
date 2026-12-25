import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/auth/auth_models.dart';
import 'package:opento66/src/cloud/models.dart';
import 'package:opento66/src/core/api_profile.dart';
import 'package:opento66/src/watch/watch_models.dart';
import 'package:opento66/src/watch/watch_snapshot.dart';

void main() {
  test('anahtar geçerliliği mesajda taşınır, yazıya dökülmez', () {
    const m = WatchMessage(
      type: WatchMessageType.refreshDeviceInfo,
      keyInfo: {'issuedAtMs': 1, 'expiresAtMs': 2},
    );
    expect(WatchMessage.tryParse(m.toMap())?.keyInfo, m.keyInfo);
    expect('$m', 'WatchMessage(refreshDeviceInfo)');
    expect(const WatchMessage(type: WatchMessageType.jwt).toMap().keys, [
      'type',
    ]);
  });

  test('mesaj türlerinin sayısal değerleri değişmez', () {
    expect(WatchMessageType.values.map((e) => e.code), [
      0,
      1,
      2,
      3,
      4,
      5,
      6,
      7,
      8,
      9,
      10,
      11,
    ]);
    expect(WatchMessageType.tryParse(3), WatchMessageType.watchPublishPubKey);
    expect(
      WatchMessageType.tryParse('WatchCommunicationType.watchCertShared'),
      WatchMessageType.watchCertShared,
    );
    expect(
      WatchMessageType.tryParse('refreshDeviceInfo'),
      WatchMessageType.refreshDeviceInfo,
    );
    expect(WatchMessageType.tryParse(99), isNull);
    expect(WatchMessageType.tryParse('unknown'), isNull);
  });

  test('mesaj map roundtrip; toString sırları yazmaz', () {
    const m = WatchMessage(
      type: WatchMessageType.initialContext,
      accountId: 'HESAP-SECRET',
      jwtData: {
        'accessToken': 'ACCESS-SECRET',
        'refreshToken': 'REFRESH-SECRET',
      },
      vehicleData: {'batteryPercent': 58},
    );
    final raw = m.toMap();
    expect(raw['type'], 0);
    final parsed = WatchMessage.tryParse(raw)!;
    expect(parsed.type, WatchMessageType.initialContext);
    expect(parsed.jwtData, m.jwtData);
    expect(parsed.vehicleData, m.vehicleData);
    expect(parsed.accountId, 'HESAP-SECRET');
    expect(m.toString(), 'WatchMessage(initialContext)');
    expect(m.toString(), isNot(contains('SECRET')));
  });

  test('null alanlar her derinlikte çıkarılır, diğer değerler korunur', () {
    // iOS: NSNull property-list türü değildir; WCSession bağlamın tamamını reddeder.
    final raw = WatchMessage(
      type: WatchMessageType.initialContext,
      jwtData: const TokenSet(accessToken: 'a').toJson(),
      vehicleData: const {
        'isCharging': false,
        'batteryPercent': 0,
        'driveMode': '',
        'range': {'value': 1.5, 'unit': null},
        'liste': [
          1,
          null,
          {'x': null, 'y': 2},
        ],
      },
    ).toMap();
    expect(raw, {
      'type': 0,
      'jwtData': {'accessToken': 'a', 'tokenType': 'Bearer'},
      'vehicleData': {
        'isCharging': false,
        'batteryPercent': 0,
        'driveMode': '',
        'range': {'value': 1.5},
        'liste': [
          1,
          {'y': 2},
        ],
      },
    });
  });

  test('isimli type ve bilinmeyen alanlar tolere edilir', () {
    final m = WatchMessage.tryParse({
      'type': 'watchPublishPubKey',
      'pubKey': '04${'AB' * 64}',
      'extraSecret': 'YOKSAYILIR',
    })!;
    expect(m.type, WatchMessageType.watchPublishPubKey);
    expect(m.toMap().containsKey('extraSecret'), isFalse);
    expect(WatchMessage.tryParse({'type': 'yok'}), isNull);
    expect(WatchMessage.tryParse('map değil'), isNull);
  });

  test('watch public key doğrulaması', () {
    expect(isValidWatchPublicKeyHex('04${'ab' * 64}'), isTrue);
    expect(isValidWatchPublicKeyHex('04${'AB' * 64}'), isTrue);
    expect(isValidWatchPublicKeyHex('02${'ab' * 64}'), isFalse);
    expect(isValidWatchPublicKeyHex('04${'ab' * 63}'), isFalse);
    expect(isValidWatchPublicKeyHex(null), isFalse);
  });

  test('araç özeti saat verisinde kimlik/plaka/konum taşımaz', () {
    final data = buildWatchVehicleData(
      VehicleSummary(
        vehicleKey: 'KEY-SECRET',
        name: 'Gizli Araç',
        plate: '34 GİZLİ 01',
        batteryPercent: 58,
        isCharging: true,
        range: const UnitValue(value: 310, unit: 'km', raw: 310),
        insideTemp: const UnitValue(value: 22, unit: '°C', raw: 22),
        lastSyncAt: '2026-12-23T10:00:00Z',
      ),
    );
    expect(data['batteryPercent'], 58);
    expect(data['range'], {'value': 310.0, 'unit': 'km'});
    expect(data.toString(), isNot(contains('KEY-SECRET')));
    expect(data.toString(), isNot(contains('Gizli Araç')));
    expect(data.toString(), isNot(contains('34 GİZLİ 01')));
    expect(buildWatchVehicleData(null), isEmpty);
  });

  test('Bluetooth tanıtıcıları API dosyasındaki adlarla gider', () {
    final message = WatchMessage(
      type: WatchMessageType.initialContext,
      bluetooth: buildWatchBluetooth(ApiProfile.active!.bluetooth),
    );
    final expected = {
      'namePrefix': 'Example Car',
      'service': '00000000-0000-4000-8000-000000000001',
      'command': '00000000-0000-4000-8000-000000000002',
      'status': '00000000-0000-4000-8000-000000000003',
    };
    expect(message.toMap(), {'type': 0, 'bluetooth': expected});
    expect(WatchMessage.tryParse(message.toMap())!.bluetooth, expected);
    // Eski API dosyasında bu bölüm yoktur; alan hiç gönderilmez.
    expect(
      WatchMessage(
        type: WatchMessageType.initialContext,
        bluetooth: buildWatchBluetooth(null),
      ).toMap(),
      {'type': 0},
    );
  });

  test('görünüm ve klima yalnızca araç özetiyle birlikte gider', () {
    final climate = buildWatchClimate(on: null, pending: false, target: 21.4);
    expect(climate, {'target': 21});
    // Özet yokken gönderilseydi saat elindeki batarya verisini silerdi.
    expect(
      buildWatchVehicleData(null, look: 'suv_gri', climate: climate),
      isEmpty,
    );
    final data = buildWatchVehicleData(
      const VehicleSummary(vehicleKey: 'k', name: 'Test', batteryPercent: 58),
      look: 'suv_gri',
      climate: climate,
    );
    expect(data['look'], 'suv_gri');
    expect(data['climate'], {'target': 21});

    final message = WatchMessage(
      type: WatchMessageType.climate,
      climate: buildWatchClimate(on: true, pending: true, target: 22),
    );
    final parsed = WatchMessage.tryParse(message.toMap())!;
    expect(parsed.type, WatchMessageType.climate);
    expect(parsed.climate, {'on': true, 'pending': true, 'target': 22});
  });
}

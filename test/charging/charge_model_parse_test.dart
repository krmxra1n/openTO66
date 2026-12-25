// VehicleSummary.fromApi: chargeModeRaw ve lastTripInfo.lastChargeTrip ayrıştırma
// (mesafe METRE → km). Tüm veri sentetiktir.

import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/cloud/models.dart';

Map<String, dynamic> _info({
  String? mode = 'CHRGMODE_CHARGE',
  Object? lastChargeTrip,
  bool tripUnderTelemetry = false,
}) {
  final trip =
      lastChargeTrip ??
      {
        'distance': 163864,
        'duration': {'hours': 10, 'minutes': 21},
        'avgSpeed': 15,
        'avgConsumptions': 33,
        'updatedOn': '2026-12-20T08:00:00Z',
      };
  return {
    'telemetry': {
      'updatedOn': '2026-12-21T11:00:00Z',
      'battery': {
        'content': {
          'batteryStateOfCharge': {'batteryStateOfChargeValue': 48},
          'batteryTotalEnergy': {'batteryTotalEnergyValue': 37.44},
        },
      },
      'vehicleRange': {
        'content': {
          'estRange': {'range': 115.6},
        },
      },
      if (mode != null)
        'obcState': {
          'content': {
            'chargeMode': {'chargeModeEnumValue': mode},
          },
        },
      if (tripUnderTelemetry) 'lastTripInfo': {'lastChargeTrip': trip},
    },
    if (!tripUnderTelemetry) 'lastTripInfo': {'lastChargeTrip': trip},
  };
}

VehicleSummary _parse(Map<String, dynamic>? info) =>
    VehicleSummary.fromApi(vin: 'TESTVIN0000000001', info: info);

void main() {
  group('chargeModeRaw', () {
    test('ham enum aynen taşınır; isCharging/chargeMode korunur', () {
      final s = _parse(_info(mode: 'CHRGMODE_CHARGE'));
      expect(s.chargeModeRaw, 'CHRGMODE_CHARGE');
      expect(s.isCharging, isTrue);
      expect(s.chargeMode, 'Şarj oluyor');
    });

    test('READY2CHARGE / SNA / yok', () {
      expect(
        _parse(_info(mode: 'CHRGMODE_READY2CHARGE')).chargeModeRaw,
        'CHRGMODE_READY2CHARGE',
      );
      expect(_parse(_info(mode: 'CHRGMODE_READY2CHARGE')).isCharging, isFalse);
      // SNA: friendly null ama ham değer korunur.
      final sna = _parse(_info(mode: 'CHRGMODE_SNA'));
      expect(sna.chargeMode, isNull);
      expect(sna.chargeModeRaw, 'CHRGMODE_SNA');
      expect(_parse(_info(mode: null)).chargeModeRaw, isNull);
      expect(_parse(null).chargeModeRaw, isNull);
    });
  });

  group('batteryEnergyKwhRaw', () {
    test('ham enerji yuvarlanmadan taşınır; gösterim alanı 1 ondalık', () {
      final s = _parse(_info());
      expect(s.batteryEnergyKwhRaw, 37.44);
      expect(s.batteryEnergyKwh, 37.4);
      expect(_parse(null).batteryEnergyKwhRaw, isNull);
    });
  });

  group('lastChargeTrip', () {
    test('mesafe metre → km, süre, hız, tüketim, güncelleme', () {
      final t = _parse(_info()).lastChargeTrip!;
      expect(t.distanceKm, closeTo(163.864, 1e-9));
      expect(t.duration, const Duration(hours: 10, minutes: 21));
      expect(t.avgSpeedKmh, 15);
      expect(t.avgConsumptionRaw, 33);
      expect(t.updatedOn, '2026-12-20T08:00:00Z');
    });

    test('myTrip örneği: 70320 m → 70,32 km, 1 sa 09 dk', () {
      final t = _parse(
        _info(
          lastChargeTrip: {
            'distance': 70320,
            'duration': {'hours': 1, 'minutes': 9},
            'avgSpeed': 60,
          },
        ),
      ).lastChargeTrip!;
      expect(t.distanceKm, closeTo(70.32, 1e-9));
      expect(t.duration, const Duration(hours: 1, minutes: 9));
      expect(t.avgConsumptionRaw, isNull);
      expect(t.updatedOn, isNull);
    });

    test('telemetry altında da bulunur', () {
      final t = _parse(_info(tripUnderTelemetry: true)).lastChargeTrip;
      expect(t?.distanceKm, closeTo(163.864, 1e-9));
    });

    test('sayılar metin olarak gelirse de okunur', () {
      final t = _parse(
        _info(
          lastChargeTrip: {
            'distance': '2500',
            'duration': {'hours': '0', 'minutes': '5'},
            'avgSpeed': '30',
          },
        ),
      ).lastChargeTrip!;
      expect(t.distanceKm, 2.5);
      expect(t.duration, const Duration(minutes: 5));
      expect(t.avgSpeedKmh, 30);
    });

    test('yok / boş / geçersiz → null; mevcut alanlar bozulmaz', () {
      expect(_parse(null).lastChargeTrip, isNull);
      expect(_parse({'telemetry': {}}).lastChargeTrip, isNull);
      expect(
        _parse(_info(lastChargeTrip: <String, dynamic>{})).lastChargeTrip,
        isNull,
      );
      expect(_parse(_info(lastChargeTrip: 'x')).lastChargeTrip, isNull);
      final s = _parse(_info());
      expect(s.batteryPercent, 48);
      expect(s.batteryEnergyKwh, 37.4);
      expect(s.range!.value, 116);
      expect(s.lastSyncAt, '2026-12-21T11:00:00Z');
    });

    test('mevcut kurucu yeni alanlar olmadan çalışır', () {
      const s = VehicleSummary(vehicleKey: 'k', name: 'n', isCharging: true);
      expect(s.chargeModeRaw, isNull);
      expect(s.lastChargeTrip, isNull);
      expect(s.toString().contains('k'), isTrue);
    });
  });
}

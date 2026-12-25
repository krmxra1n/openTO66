import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/cloud/models.dart';
import 'package:opento66/src/cloud/unit_convert.dart';
import 'package:opento66/src/cloud/vin_service.dart';

void main() {
  test('vehicleKey = sha256(vin) ilk 12 hex', () {
    // sha256("abc") = ba7816bf8f01cfea414140de5dae2223...
    expect(vehicleKeyFor('abc'), 'ba7816bf8f01');
    expect(vehicleKeyFor('abc').length, 12);
  });

  test('VehicleSummary telemetri çıkarımı ve VIN içermemesi', () {
    const vin = 'TESTVIN0000000001';
    final s = VehicleSummary.fromApi(
      vin: vin,
      ownedVin: {
        'plateNumber': '34ABC123',
        'manufacture': 'Test',
        'model': 'MODELX',
      },
      info: {
        'telemetry': {
          'battery': {
            'content': {
              'batteryStateOfCharge': {'batteryStateOfChargeValue': 78.4},
              'temperature': 24.26,
            },
          },
          'vehicleRange': {
            'content': {
              'estRange': {'range': 312.6},
            },
          },
          'tirePressure': {
            'content': {
              'frontLeft': {'frontLeftValue': 240},
            },
          },
          'tireTemperature': {
            'tireTemperatureContent': {
              'frontLeftTireTemp': {'frontLeftTireTempValue': 30},
            },
          },
          'driveMode': {
            'content': {
              'driveModeState': {'driveMode': 'DRIVEMODE_ECO'},
            },
          },
          'obcState': {
            'content': {
              'chargeMode': {'chargeModeEnumValue': 'CHRGMODE_CHARGING'},
            },
          },
          'location': {
            'content': {
              'latitude': {'latitudeValue': 41.0},
              'longitude': {'longitudeValue': 29.0},
            },
          },
          'breakWarning': true,
        },
      },
      vehicleConfig: {
        'unit': {'tirePressureUnit': 'psi', 'temperatureUnit': 'Celsius'},
      },
    );
    expect(s.vehicleKey, vehicleKeyFor(vin));
    expect(s.name, 'Test MODELX');
    expect(s.batteryPercent, 78);
    expect(s.range!.value, 313);
    expect(s.range!.unit, 'km');
    expect(s.batteryTemperature!.value, 24.3);
    final fl = s.tires[TirePosition.frontLeft]!;
    expect(fl.pressure!.unit, 'psi');
    expect(fl.pressure!.value, 34.8);
    expect(fl.temperature!.value, 30.0);
    expect(s.tires[TirePosition.rearRight]!.pressure, isNull);
    expect(s.driveMode, 'Eko');
    expect(s.chargeMode, 'Şarj oluyor');
    expect(s.isCharging, isTrue);
    expect(s.brakeWarning, isTrue);
    expect(s.engineWarning, isFalse);
    expect(s.locationAvailable, isTrue);
    expect(s.toString().contains(vin), isFalse);
  });

  test('gerçek şarj modu enumları (resmi uygulamadaki değer kümesi)', () {
    expect(friendlyChargeMode('CHRGMODE_CHARGE'), 'Şarj oluyor');
    expect(isChargingMode('CHRGMODE_CHARGE'), isTrue);
    expect(friendlyChargeMode('CHRGMODE_PRECHARGE'), 'Şarj başlıyor');
    expect(isChargingMode('CHRGMODE_PRECHARGE'), isTrue);
    expect(friendlyChargeMode('CHRGMODE_READY2CHARGE'), 'Şarja hazır');
    expect(isChargingMode('CHRGMODE_READY2CHARGE'), isFalse);
    expect(friendlyChargeMode('CHRGMODE_INIT'), 'Şarj hazırlanıyor');
    expect(friendlyChargeMode('CHRGMODE_STANDBY'), 'Beklemede');
    expect(isChargingMode('CHRGMODE_STANDBY'), isFalse);
    expect(friendlyChargeMode('CHRGMODE_ERROR'), 'Şarj hatası');
    // SNA = sinyal yok → gösterilmez.
    expect(friendlyChargeMode('CHRGMODE_SNA'), isNull);
    expect(isChargingMode('CHRGMODE_SNA'), isFalse);
    // Büyük/küçük harf duyarsız.
    expect(friendlyChargeMode('chrgmode_charge'), 'Şarj oluyor');
    expect(isChargingMode(null), isFalse);
  });

  test('gerçek araç durumu enumları (karışık harfli)', () {
    expect(friendlyVehicleStatus('VehStat_On'), 'Açık');
    expect(friendlyVehicleStatus('VehStat_Driving'), 'Sürüşte');
    expect(friendlyVehicleStatus('VehStat_PreDriving'), 'Sürüşe hazırlanıyor');
    expect(friendlyVehicleStatus('VehStat_Sleep'), 'Uykuda');
    expect(friendlyVehicleStatus('VehStat_DeepSleep'), 'Derin uykuda');
    expect(friendlyVehicleStatus('VehStat_Awake'), 'Uyanık');
    expect(friendlyVehicleStatus('VehStat_SNA'), 'Bilinmiyor');
    expect(friendlyVehicleStatus('VehStat_Yeni'), 'Yeni');
  });

  test('birim çevirileri', () {
    expect(convertPressureFromKpa(250, 'bar')!.value, 2.5);
    expect(convertTemperatureFromCelsius(20, 'Fahrenheit')!.value, 68.0);
    expect(convertDistanceFromKm(100, 'Miles')!.value, 62);
    expect(convertDistanceFromKm('x', 'km'), isNull);
  });

  test('VinLists: friendVins boş → boş liste; VIN maskelenir', () {
    final l = VinLists.fromJson({
      'ownedVins': [
        {'vinNumber': 'TESTVIN0000000001', 'plateNumber': '34ABC123'},
        {'plateNumber': 'VINsiz'},
      ],
      'friendVins': [],
    });
    expect(l.ownedVins, hasLength(1));
    expect(l.friendVins, isEmpty);
    expect(l.hasFriendVins, isFalse);
    final e = l.ownedVins.single;
    expect(e.toString().contains('TESTVIN0000000001'), isFalse);
    expect(l.byKey(e.vehicleKey), same(e));
    expect(VinLists.fromJson(null).ownedVins, isEmpty);
  });
}

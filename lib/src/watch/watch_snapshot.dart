/// Saate gönderilecek, kimlik/konum içermeyen araç özeti.
library;

import '../cloud/models.dart';
import '../core/api_profile.dart';

Map<String, dynamic> _unit(UnitValue? v) => v == null
    ? <String, dynamic>{}
    : <String, dynamic>{'value': v.value, 'unit': v.unit};

/// [VehicleSummary] alanlarını saat companion'ının okuyabileceği sade map'e
/// çevirir. VIN, plaka, araç adı, konum ve ham ölçüm kimlikleri YOKTUR.
///
/// [look] araç görselinin kimliğidir (`suv_lacivert`), [climate] ise
/// [buildWatchClimate] çıktısı. Özet yoksa bunlar da gönderilmez: saat gelen
/// paketi eski araç verisinin yerine koyar.
Map<String, dynamic> buildWatchVehicleData(
  VehicleSummary? s, {
  String? look,
  Map<String, dynamic>? climate,
}) {
  if (s == null) return <String, dynamic>{};
  final data = <String, dynamic>{};
  void put(String k, Object? v) {
    if (v != null) data[k] = v;
  }

  put('batteryPercent', s.batteryPercent);
  if (s.range != null) data['range'] = _unit(s.range);
  put('batteryEnergyKwh', s.batteryEnergyKwh);
  put('isCharging', s.isCharging);
  put('chargeMode', s.chargeMode);
  put('driveMode', s.driveMode);
  put('lowVoltagePercent', s.lowVoltagePercent);
  if (s.outsideTemp != null) data['outsideTemp'] = _unit(s.outsideTemp);
  if (s.insideTemp != null) data['insideTemp'] = _unit(s.insideTemp);
  if (s.odometer != null) data['odometer'] = _unit(s.odometer);
  put('lastSyncAt', s.lastSyncAt);
  put('fetchedAt', s.fetchedAt?.toUtc().toIso8601String());
  if (s.tires.isNotEmpty) {
    data['tires'] = <String, dynamic>{
      for (final e in s.tires.entries)
        e.key.name: <String, dynamic>{
          if (e.value.pressure != null) 'pressure': _unit(e.value.pressure),
          if (e.value.temperature != null)
            'temperature': _unit(e.value.temperature),
        },
    };
  }
  put('look', look);
  put('climate', climate);
  return data;
}

/// Saatin gösterdiği klima durumu. [on] araç durumu bildirmediyse `null`.
Map<String, dynamic> buildWatchClimate({
  required bool? on,
  required bool pending,
  required double target,
  bool failed = false,
}) => <String, dynamic>{
  'on': ?on,
  if (pending) 'pending': true,
  'target': target.round(),
  if (failed) 'failed': true,
};

/// Saatten gelen klima isteği. Eksik veya bozuk istek komuta çevrilmez.
class WatchClimateRequest {
  const WatchClimateRequest({required this.on, required this.target});

  final bool on;
  final double target;

  static WatchClimateRequest? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final on = raw['on'];
    final target = raw['target'];
    if (on is! bool || target is! num || !target.isFinite) return null;
    return WatchClimateRequest(on: on, target: target.toDouble());
  }
}

/// Aracın Bluetooth tanıtıcıları; API dosyasında yoksa `null`. Saatin kodunda
/// bulunmazlar, bu yüzden oturumla birlikte gönderilirler.
Map<String, dynamic>? buildWatchBluetooth(ApiBluetooth? b) => b == null
    ? null
    : <String, dynamic>{
        'namePrefix': b.namePrefix,
        'service': b.service,
        'command': b.command,
        'status': b.status,
      };

/// Saat oturum bağlamı: oturum + araç özeti + aracın Bluetooth tanıtıcıları.
class WatchSessionPayload {
  const WatchSessionPayload({
    this.accountId,
    this.jwtData,
    this.vehicleData,
    this.bluetooth,
  });

  final String? accountId;
  final Object? jwtData;
  final Map<String, dynamic>? vehicleData;
  final Map<String, dynamic>? bluetooth;
}

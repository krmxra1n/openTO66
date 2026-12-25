/// Araç telemetri özeti servisi — salt okunur (`vehicleInfo`, `configuration`, `navVehicles`).
library;

import '../core/app_config.dart';
import 'api_client.dart';
import 'models.dart';
import 'vin_service.dart';

class VehicleService {
  VehicleService(this._api);

  final ApiClient _api;

  /// Yetki hatası dışındaki hataları yutan opsiyonel çağrı.
  Future<Object?> _optional(Future<Object?> Function() call) async {
    try {
      return await call();
    } on ApiAuthException {
      rethrow;
    } on ApiException {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _info(String vin) async {
    final r = await _api.getJson(
      ApiHosts.vehicle,
      ApiPaths.vehicleInfo,
      query: {'vin': vin},
    );
    return r is Map<String, dynamic> ? r : null;
  }

  /// Tek araç için [VehicleSummary]. Telemetri zorunlu; ayar/navigasyon opsiyoneldir.
  Future<VehicleSummary> fetchSummary(VinEntry entry) async {
    final results = await Future.wait<Object?>([
      _info(entry.vin),
      _optional(
        () => _api.getJson(
          ApiHosts.vehicle,
          ApiPaths.configuration,
          query: {'vin': entry.vin},
        ),
      ),
      _optional(() => _api.getJson(ApiHosts.navigation, ApiPaths.navVehicles)),
    ]);
    final info = results[0] as Map<String, dynamic>?;
    final config = results[1];
    final navList = results[2];

    Map<String, dynamic>? nav;
    final plate = normalizePlate(entry.plate);
    if (plate.isNotEmpty && navList is List) {
      for (final v in navList) {
        if (v is Map && normalizePlate(v['plateNumber']) == plate) {
          nav = Map<String, dynamic>.from(v);
          break;
        }
      }
    }

    return VehicleSummary.fromApi(
      vin: entry.vin,
      ownedVin: {
        'name': entry.name,
        'plateNumber': entry.plate,
        'manufacture': entry.brand,
        'model': entry.model,
        'year': entry.year,
      },
      info: info,
      nav: nav,
      vehicleConfig: config is Map<String, dynamic> ? config : null,
    );
  }

  /// Aracın son bilinen konumunu rota başlangıç noktası olarak döndürür
  /// (konum yoksa null). Koordinat loglanmaz.
  Future<RoutePoint?> fetchLocationPoint(VinEntry entry) async {
    final info = await _info(entry.vin);
    for (final root in [
      jsonAt(info, ['telemetry']),
      info,
    ]) {
      final lat = numberOrNull(
        jsonAt(root, ['location', 'content', 'latitude', 'latitudeValue']),
      );
      final lon = numberOrNull(
        jsonAt(root, ['location', 'content', 'longitude', 'longitudeValue']),
      );
      if (lat != null && lon != null && RoutePoint.validCoordinates(lat, lon)) {
        return RoutePoint(
          placeName: 'Araç konumu',
          latitude: lat,
          longitude: lon,
        );
      }
    }
    return null;
  }
}

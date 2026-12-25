/// Rota paylaşımı POST gövdesi (saf Dart).
///
/// Gövde: `{ source: RouteShareConfig.source, startingPoint, arrivalPoint, waypoints }`.
/// Nokta: `{ placeName, geolocation{latitude,longitude}, address{...} }`.
library;

import '../core/app_config.dart';
import 'map_url_parser.dart';
import 'models.dart';

/// Ham girdiden rota noktası üretir ve normalize eder:
///  - koordinat sayıya çevrilir (metin kabul), enlem ±90 / boylam ±180 dışı → null
///  - ad boşluk-sadeleştirilir, 240 karaktere kesilir, boşsa "Harita hedefi"
///  - adres eksik alanları boş string ile tamamlanır
RoutePoint? normalizeRoutePoint({
  Object? name,
  Object? latitude,
  Object? longitude,
  RouteAddress? address,
}) {
  final lat = numberOrNull(latitude);
  final lng = numberOrNull(longitude);
  if (lat == null || lng == null || !RoutePoint.validCoordinates(lat, lng)) {
    return null;
  }
  final rawName = (name ?? '').toString();
  return RoutePoint(
    placeName: cleanText(rawName.isEmpty ? 'Harita hedefi' : rawName),
    latitude: lat,
    longitude: lng,
    address: address ?? RouteAddress.empty,
  );
}

/// POST rota ucu gövdesi.
class CompanionPayload {
  const CompanionPayload({
    required this.startingPoint,
    required this.arrivalPoint,
    this.waypoints = const [],
  });

  final RoutePoint startingPoint;
  final RoutePoint arrivalPoint;
  final List<RoutePoint> waypoints;

  Map<String, dynamic> toJson() => {
    // Sunucunun beklediği sabit değer.
    'source': RouteShareConfig.source,
    'startingPoint': startingPoint.toJson(),
    'arrivalPoint': arrivalPoint.toJson(),
    'waypoints': waypoints.map((w) => w.toJson()).toList(),
  };

  /// Önizleme/özet için rota modeli.
  CompanionRoute toRoute() => CompanionRoute(
    startingPoint: startingPoint,
    arrivalPoint: arrivalPoint,
    waypoints: waypoints,
  );
}

/// [startingPoint] ve [destination] normalize edilir; eksik/geçersizse
/// `START_REQUIRED` / `DESTINATION_REQUIRED` fırlatır. Geçersiz ara noktalar atılır.
CompanionPayload buildCompanionPayload({
  required RoutePoint? startingPoint,
  required MapDestination destination,
  List<RoutePoint> waypoints = const [],
}) {
  final start = startingPoint == null
      ? null
      : normalizeRoutePoint(
          name: startingPoint.placeName,
          latitude: startingPoint.latitude,
          longitude: startingPoint.longitude,
          address: startingPoint.address,
        );
  final arrival = normalizeRoutePoint(
    name: destination.name,
    latitude: destination.latitude,
    longitude: destination.longitude,
    address: destination.address,
  );
  if (start == null) {
    throw const RouteShareException(
      'START_REQUIRED',
      'Rota paylaşımı için başlangıç noktası bulunamadı.',
    );
  }
  if (arrival == null) {
    throw const RouteShareException(
      'DESTINATION_REQUIRED',
      'Harita bağlantısında hedef koordinatı bulunamadı.',
    );
  }
  return CompanionPayload(
    startingPoint: start,
    arrivalPoint: arrival,
    waypoints: waypoints
        .map(
          (w) => normalizeRoutePoint(
            name: w.placeName,
            latitude: w.latitude,
            longitude: w.longitude,
            address: w.address,
          ),
        )
        .whereType<RoutePoint>()
        .toList(),
  );
}

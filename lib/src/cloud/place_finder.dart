/// Yer adından konum: telefonun kendi adres bulucusu (Android `Geocoder`,
/// iOS `CLGeocoder`). API anahtarı veya ek sunucu gerekmez.
library;

import 'package:flutter/services.dart';

import 'models.dart';
import 'place_hint.dart';

/// Adres bulucunun bir sonucu.
class FoundPlace {
  const FoundPlace({required this.point, this.address = RouteAddress.empty});

  final GeoPoint point;
  final RouteAddress address;

  static FoundPlace? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final lat = numberOrNull(raw['lat']), lng = numberOrNull(raw['lng']);
    if (lat == null || lng == null || !RoutePoint.validCoordinates(lat, lng)) {
      return null;
    }
    String s(String k) => cleanText(raw[k], 120);
    return FoundPlace(
      point: (lat: lat, lng: lng),
      address: RouteAddress(
        countryName: s('countryName'),
        city: s('city'),
        district: s('district'),
        street: s('street'),
        postalCode: s('postalCode'),
        houseNumber: s('houseNumber'),
      ),
    );
  }
}

/// [query] için sonuçlar; [near] verilirse o çevre öne alınır. Bulunamazsa boş.
typedef PlaceFinder = Future<List<FoundPlace>> Function(
  String query, {
  GeoPoint? near,
});

const MethodChannel kPlacesChannel = MethodChannel('dev.opento66/places');

/// Hata ve eksik servis "bulunamadı" sayılır; aranan metin loglanmaz.
Future<List<FoundPlace>> findPlacesOnDevice(
  String query, {
  GeoPoint? near,
}) async {
  try {
    final list = await kPlacesChannel
        .invokeListMethod<Object?>('find', {
          'query': query,
          'lat': near?.lat,
          'lng': near?.lng,
        })
        .timeout(const Duration(seconds: 10));
    return [for (final e in list ?? const <Object?>[]) ?FoundPlace.fromMap(e)];
  } on Object {
    return const [];
  }
}

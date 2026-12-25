/// Rota paylaşımı servisi.
///
///  - [fetchCurrent]: GET rota ucu (salt okunur)
///  - [preview]: harita bağlantısından hedef çıkarır (saf Dart parser)
///  - [share]: POST rota ucu — YAZMA; `routeSharePost` bayrağı + UI onayı şart
library;

import 'package:http/http.dart' as http;

import '../core/app_config.dart';
import '../core/feature_flags.dart';
import 'api_client.dart';
import 'map_url_parser.dart';
import 'models.dart';
import 'place_finder.dart';
import 'place_hint.dart';
import 'route_payload.dart';
import 'vehicle_service.dart';
import 'vin_service.dart';

class RouteService {
  RouteService({
    required this._api,
    required this._readFlags,
    this._vehicles,
    this._findPlaces = findPlacesOnDevice,
    http.Client? mapHttpClient,
  }) : _mapHttp = mapHttpClient ?? http.Client();

  final ApiClient _api;
  final FeatureFlags Function() _readFlags;
  final VehicleService? _vehicles;
  final PlaceFinder _findPlaces;

  /// Bulunan yer, bağlantıdaki yer kimliğinden en çok bu kadar uzak olabilir.
  static const double maxHintDistanceKm = 15;

  /// Gönderimden sonra okunan hedef en çok bu kadar farklı olabilir.
  static const double savedToleranceKm = .3;

  /// Harita kısa bağlantı çözümü için AYRI istemci: Bearer token harita
  /// sitelerine ASLA gönderilmez.
  final http.Client _mapHttp;

  /// GET rota ucu → mevcut rota; yoksa (204/404/boş) null.
  Future<CompanionRoute?> fetchCurrent() async {
    final payload = await _api.getJson(
      ApiHosts.navigation,
      ApiPaths.route,
      emptyStatuses: const {404},
    );
    if (payload is! Map) return null;
    return CompanionRoute.fromJson(payload);
  }

  /// Paylaşılan metin veya bağlantı → hedef.
  ///
  /// Bağlantıda koordinat yoksa (telefondan paylaşılan Google bağlantıları)
  /// yer adı telefonun adres bulucusuyla aranır. Yine bulunamazsa
  /// [MapDestination.hasCoordinates] false döner.
  Future<MapDestination> preview(String text) async {
    final link = MapUrlParser.extractLink(text);
    final allowed = MapUrlParser.assertAllowed(link?.url ?? text);
    final MapDestination parsed;
    if (MapUrlParser.isShortHost(allowed.url.host)) {
      final resolved = await resolveShortMapUrl(allowed.url, client: _mapHttp);
      parsed = MapUrlParser.parseUri(
        resolved,
        sourceUrl: allowed.url.toString(),
        resolvedUrl: resolved.toString(),
      );
    } else {
      parsed = MapUrlParser.parseUri(
        allowed.url,
        sourceUrl: allowed.url.toString(),
      );
    }
    final named = _withTitle(parsed, link?.title);
    return named.hasCoordinates ? named : _locate(named, link?.title);
  }

  /// Bağlantı yer adı taşımıyorsa paylaşılan metnin başlığı kullanılır.
  MapDestination _withTitle(MapDestination d, String? title) {
    final generic = d.name == null || d.name == 'Harita hedefi';
    if (title == null || !generic) return d;
    return MapDestination(
      provider: d.provider,
      sourceUrl: d.sourceUrl,
      resolvedUrl: d.resolvedUrl,
      name: title,
      latitude: d.latitude,
      longitude: d.longitude,
      hint: d.hint,
    );
  }

  /// Adı bilinen yerin konumunu bulur. Yer kimliği varsa ona en yakın sonuç
  /// alınır ve çok uzaksa reddedilir; yoksa sonuç "kesin değil" sayılır.
  Future<MapDestination> _locate(MapDestination d, String? title) async {
    final name = d.name;
    if (name == null) return d;
    final comma = name.indexOf(',');
    final queries = {
      name,
      // "Yer adı, açık adres": bulucu işletmeyi tanımazsa adres yeterlidir.
      if (comma > 0) name.substring(comma + 1).trim(),
      ?title,
    }.where((q) => q.isNotEmpty);
    final hint = d.hint;
    for (final q in queries) {
      final places = await _findPlaces(q, near: hint);
      if (places.isEmpty) continue;
      if (hint == null) {
        return d.located(
          places.first.point,
          address: places.first.address,
          certain: false,
        );
      }
      final best = places.reduce(
        (a, b) =>
            distanceKm(a.point, hint) <= distanceKm(b.point, hint) ? a : b,
      );
      if (distanceKm(best.point, hint) <= maxHintDistanceKm) {
        return d.located(best.point, address: best.address, certain: true);
      }
    }
    return d;
  }

  /// Rota başlangıcı: aracın son konumu; okunamazsa kayıtlı rotanın başlangıcı.
  Future<RoutePoint?> resolveStartingPoint(VinEntry vehicle) async {
    try {
      final car = await _vehicles?.fetchLocationPoint(vehicle);
      if (car != null) return car;
    } on ApiAuthException {
      rethrow;
    } on ApiException {
      // Araç konumu okunamadı → kayıtlı rotaya düş.
    }
    return (await fetchCurrent())?.startingPoint;
  }

  /// Önizleme + başlangıçtan POST gövdesini kurar (ağ yok).
  CompanionPayload buildPayload({
    required RoutePoint? startingPoint,
    required MapDestination destination,
    List<RoutePoint> waypoints = const [],
  }) => buildCompanionPayload(
    startingPoint: startingPoint,
    destination: destination,
    waypoints: waypoints,
  );

  /// POST rota ucu. `routeSharePost` kapalıysa [StateError].
  /// Otomatik retry yok; çağıran UI kullanıcıdan açık onay almış olmalıdır.
  Future<CompanionRoute> share(CompanionPayload payload) async {
    if (!_readFlags().routeSharePost) {
      throw StateError(
        'Rota paylaşımı kapalı: "routeSharePost" özellik bayrağı açık olmalı '
        've gönderim kullanıcı tarafından onaylanmalıdır.',
      );
    }
    final saved = await _api.postJson(
      ApiHosts.navigation,
      ApiPaths.route,
      body: payload.toJson(),
    );
    if (saved is Map) {
      final route = CompanionRoute.fromJson(saved);
      if (route.hasRoute) return route;
    }
    return payload.toRoute();
  }

  /// Gönderir ve kayıtlı rotayı okuyarak hedefin değiştiğini doğrular.
  /// Okuma başarısızsa gönderim yine başarılı sayılır (sunucu kabul etti).
  Future<void> shareVerified(CompanionPayload payload) async {
    await share(payload);
    final CompanionRoute? saved;
    try {
      saved = await fetchCurrent();
    } on ApiException {
      return;
    }
    final a = saved?.arrivalPoint, b = payload.arrivalPoint;
    if (a == null ||
        distanceKm(
              (lat: a.latitude, lng: a.longitude),
              (lat: b.latitude, lng: b.longitude),
            ) >
            savedToleranceKm) {
      throw const RouteShareException(
        'NOT_SAVED',
        'Servis isteği aldı ama araçtaki rota değişmedi.',
      );
    }
  }

  void close() => _mapHttp.close();
}

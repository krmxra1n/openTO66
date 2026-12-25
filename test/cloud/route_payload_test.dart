import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opento66/src/core/app_config.dart';
import 'package:opento66/src/cloud/api_client.dart';
import 'package:opento66/src/cloud/map_url_parser.dart';
import 'package:opento66/src/cloud/models.dart';
import 'package:opento66/src/cloud/route_payload.dart';
import 'package:opento66/src/cloud/route_service.dart';
import 'package:opento66/src/core/feature_flags.dart';

const _dest = MapDestination(
  provider: MapProvider.google,
  sourceUrl: 'https://maps.google.com/?q=41.0,29.0',
  name: 'Galata  Kulesi',
  latitude: 41.0256,
  longitude: 28.9744,
);

const _start = RoutePoint(
  placeName: 'Araç konumu',
  latitude: 40.99,
  longitude: 29.02,
);

void main() {
  group('normalizeRoutePoint', () {
    test('metin koordinatlar sayıya çevrilir, ad sadeleştirilir', () {
      final p = normalizeRoutePoint(
        name: '  Ev \n  Adresi ',
        latitude: ' 41.5 ',
        longitude: '29',
      )!;
      expect(p.placeName, 'Ev Adresi');
      expect(p.latitude, 41.5);
      expect(p.longitude, 29.0);
    });

    test('boş ad → "Harita hedefi"; ad 240 karaktere kesilir', () {
      expect(
        normalizeRoutePoint(name: '', latitude: 1, longitude: 2)!.placeName,
        'Harita hedefi',
      );
      expect(
        normalizeRoutePoint(name: null, latitude: 1, longitude: 2)!.placeName,
        'Harita hedefi',
      );
      expect(
        normalizeRoutePoint(
          name: 'a' * 500,
          latitude: 1,
          longitude: 2,
        )!.placeName.length,
        240,
      );
    });

    test('geçersiz / eksik / aralık dışı koordinat → null', () {
      expect(normalizeRoutePoint(latitude: null, longitude: 1), isNull);
      expect(normalizeRoutePoint(latitude: '', longitude: 1), isNull);
      expect(normalizeRoutePoint(latitude: 'abc', longitude: 1), isNull);
      expect(normalizeRoutePoint(latitude: 91, longitude: 0), isNull);
      expect(normalizeRoutePoint(latitude: 0, longitude: 181), isNull);
      expect(normalizeRoutePoint(latitude: double.nan, longitude: 0), isNull);
      expect(normalizeRoutePoint(latitude: -90, longitude: 180), isNotNull);
    });

    test('bilinmeyen adres yazılmaz', () {
      final j = normalizeRoutePoint(latitude: 1, longitude: 2)!.toJson();
      expect(j.keys.toSet(), {'placeName', 'geolocation'});
    });
  });

  group('buildCompanionPayload', () {
    test('sabit source ve gövde şekli', () {
      final json = buildCompanionPayload(
        startingPoint: _start,
        destination: _dest,
      ).toJson();
      expect(json['source'], RouteShareConfig.source);
      expect(json.keys.toSet(), {
        'source',
        'startingPoint',
        'arrivalPoint',
        'waypoints',
      });
      expect(json['waypoints'], isEmpty);
      final arrival = json['arrivalPoint'] as Map<String, dynamic>;
      expect(arrival['placeName'], 'Galata Kulesi');
      expect(arrival['geolocation'], {
        'latitude': 41.0256,
        'longitude': 28.9744,
      });
      expect(arrival.containsKey('address'), isFalse);
      // JSON'a serileşebilir
      expect(() => jsonEncode(json), returnsNormally);
    });

    test('başlangıç yoksa START_REQUIRED', () {
      expect(
        () => buildCompanionPayload(startingPoint: null, destination: _dest),
        throwsA(
          isA<RouteShareException>().having(
            (e) => e.code,
            'code',
            'START_REQUIRED',
          ),
        ),
      );
    });

    test('hedef koordinatı yoksa DESTINATION_REQUIRED', () {
      const noCoords = MapDestination(
        provider: MapProvider.google,
        sourceUrl: 'x',
        name: 'Yalnız ad',
      );
      expect(
        () =>
            buildCompanionPayload(startingPoint: _start, destination: noCoords),
        throwsA(
          isA<RouteShareException>().having(
            (e) => e.code,
            'code',
            'DESTINATION_REQUIRED',
          ),
        ),
      );
    });

    test('ara noktalar normalize edilir', () {
      final p = buildCompanionPayload(
        startingPoint: _start,
        destination: _dest,
        waypoints: const [
          RoutePoint(placeName: '  Mola  ', latitude: 40.5, longitude: 29.5),
          RoutePoint(placeName: 'Bozuk', latitude: 120, longitude: 0),
        ],
      );
      expect(p.waypoints, hasLength(1));
      expect(p.waypoints.single.placeName, 'Mola');
    });
  });

  group('RouteService.share', () {
    final payload = buildCompanionPayload(
      startingPoint: _start,
      destination: _dest,
    );

    test('routeSharePost kapalıyken StateError (ağ çağrısı yok)', () async {
      var calls = 0;
      final api = ApiClient(
        tokenProvider: () async => 'tok',
        httpClient: MockClient((req) async {
          calls++;
          return http.Response('{}', 200);
        }),
      );
      final svc = RouteService(
        api: api,
        readFlags: () => const FeatureFlags(routeSharePost: false),
      );
      await expectLater(svc.share(payload), throwsStateError);
      expect(calls, 0);
    });

    test(
      'bayrak açıkken POST /v1/navigation/route, source alanı ve başlıklar',
      () async {
        late http.Request seen;
        final api = ApiClient(
          tokenProvider: () async => 'tok',
          httpClient: MockClient((req) async {
            seen = req;
            return http.Response('', 204);
          }),
        );
        final svc = RouteService(
          api: api,
          readFlags: () => const FeatureFlags(routeSharePost: true),
        );
        final route = await svc.share(payload);
        expect(seen.method, 'POST');
        expect(seen.url.host, Uri.parse(ApiHosts.navigation).host);
        expect(seen.url.path, '/v1/navigation/route');
        expect(seen.headers['Authorization'], 'Bearer tok');
        expect(seen.headers['Accept-Language'], 'tr');
        expect(seen.headers['x-app-build-number'], '1');
        final body = jsonDecode(seen.body) as Map<String, dynamic>;
        expect(body['source'], RouteShareConfig.source);
        expect(body['startingPoint'], isNotNull);
        expect(body['arrivalPoint'], isNotNull);
        expect(body['waypoints'], isA<List>());
        // Sunucu gövde döndürmezse yerel gönderilenden özet
        expect(route.destinationName, 'Galata Kulesi');
      },
    );

    test('fetchCurrent: 404 → null; gövde → CompanionRoute', () async {
      var status = 404;
      final api = ApiClient(
        tokenProvider: () async => 'tok',
        httpClient: MockClient(
          (req) async => status == 404
              ? http.Response('', 404)
              : http.Response(
                  jsonEncode({
                    'ownerId': 'r1',
                    'arrivalPoint': {
                      'placeName': 'Hedef',
                      'geolocation': {'latitude': 41.0, 'longitude': 29.0},
                      'address': {'city': 'İstanbul', 'street': 'X Sk.'},
                    },
                    'waypoints': [],
                    'distance': 1200,
                  }),
                  200,
                  // Türkçe karakterler için UTF-8 (varsayılan Latin-1 hata verir).
                  headers: {'content-type': 'application/json; charset=utf-8'},
                ),
        ),
      );
      final svc = RouteService(
        api: api,
        readFlags: () => const FeatureFlags(routeSharePost: false),
      );
      expect(await svc.fetchCurrent(), isNull);
      status = 200;
      final r = (await svc.fetchCurrent())!;
      expect(r.hasRoute, isTrue);
      expect(r.destinationName, 'Hedef');
      expect(r.destinationAddress, 'X Sk., İstanbul');
      expect(r.distance, 1200);
    });
  });
}

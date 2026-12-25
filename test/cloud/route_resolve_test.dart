// Paylaşılan metinden hedef: bağlantı ayıklama, yer kimliği, adres bulucu ve
// gönderimin doğrulanması. Gerçek ağ/telefon servisi yok.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opento66/src/cloud/api_client.dart';
import 'package:opento66/src/cloud/map_url_parser.dart';
import 'package:opento66/src/cloud/models.dart';
import 'package:opento66/src/cloud/place_finder.dart';
import 'package:opento66/src/cloud/place_hint.dart';
import 'package:opento66/src/cloud/route_payload.dart';
import 'package:opento66/src/cloud/route_service.dart';
import 'package:opento66/src/cloud/vehicle_service.dart';
import 'package:opento66/src/cloud/vin_service.dart';
import 'package:opento66/src/core/feature_flags.dart';

const _id = '0x132f61b6532013ad:0x28f1c82e908503c4'; // Kolezyum
const GeoPoint _colosseum = (lat: 41.8902, lng: 12.4922);

FoundPlace _place(double lat, double lng, {String city = ''}) => FoundPlace(
  point: (lat: lat, lng: lng),
  address: RouteAddress(city: city),
);

class _Finder {
  _Finder(this.answers);
  final Map<String, List<FoundPlace>> answers;
  final queries = <String>[];
  GeoPoint? near;

  Future<List<FoundPlace>> call(String q, {GeoPoint? near}) async {
    queries.add(q);
    this.near = near;
    return answers[q] ?? const [];
  }
}

RouteService _service({
  PlaceFinder? finder,
  Map<String, String> redirects = const {},
  http.Client? api,
}) {
  final client = ApiClient(
    tokenProvider: () async => 'tok',
    httpClient: api ?? MockClient((_) async => http.Response('', 204)),
  );
  return RouteService(
    api: client,
    readFlags: () => const FeatureFlags(),
    vehicles: VehicleService(client),
    findPlaces: finder ?? (_, {near}) async => const [],
    mapHttpClient: MockClient((r) async {
      final to = redirects['${r.url}'];
      return to == null
          ? http.Response('', 200)
          : http.Response('', 302, headers: {'location': to});
    }),
  );
}

void main() {
  group('metinden bağlantı', () {
    test('başlık + adres + bağlantı', () {
      final l = MapUrlParser.extractLink(
        'Örnek Kafe\nÖrnek Sk. 5\nhttps://maps.app.goo.gl/AbC?g_st=ac',
      )!;
      expect(l.url, 'https://maps.app.goo.gl/AbC?g_st=ac');
      expect(l.title, 'Örnek Kafe');
    });

    test('sondaki noktalama atılır; harita olmayan bağlantı geçilir', () {
      final l = MapUrlParser.extractLink(
        'bkz https://example.com/a (https://maps.google.com/?q=41,29).',
      )!;
      expect(l.url, 'https://maps.google.com/?q=41,29');
      expect(MapUrlParser.extractLink('https://example.com'), isNull);
      expect(MapUrlParser.extractLink('merhaba'), isNull);
    });
  });

  group('yer kimliği', () {
    test('bilinen yer birkaç yüz metre yakınında çıkar', () {
      for (final url in [
        'https://maps.google.com/?q=X&ftid=$_id',
        'https://www.google.com/maps/place/X/data=!4m2!3m1!1s$_id!18m1',
        'https://maps.google.com/?q=X&ftid=${_id.replaceFirst(':', '%3A')}',
      ]) {
        final h = placeHintFromUrl(url)!;
        expect(distanceKm(h, _colosseum), lessThan(.2), reason: url);
      }
      // Güney yarımküre ve üst bit dolu kimlik.
      final sydney = placeHintFromUrl('?ftid=0x6b12ae665e892fdd:0x1')!;
      expect(distanceKm(sydney, (lat: -33.8568, lng: 151.2153)), lessThan(.5));
      final ny = placeHintFromUrl('?ftid=0x89c25090129c363d:0x1')!;
      expect(distanceKm(ny, (lat: 40.6892, lng: -74.0445)), lessThan(1.5));
    });

    test('bozuk kimlik çökmez', () {
      for (final u in [
        '',
        'ftid=0x0:0x1',
        'ftid=0xffffffffffffffff:0x1',
        'x',
      ]) {
        expect(placeHintFromUrl(u), isNull, reason: u);
      }
    });
  });

  group('hedef bulma', () {
    const shared = 'Kolezyum\nhttps://maps.app.goo.gl/k1';
    const long =
        'https://maps.google.com/maps?q=Kolezyum,+Meydan+1,+Roma&ftid=$_id';
    const redirects = {'https://maps.app.goo.gl/k1': long};

    test('koordinatsız bağlantı: kimliğe en yakın sonuç seçilir', () async {
      final f = _Finder({
        'Kolezyum, Meydan 1, Roma': [
          _place(40, 29),
          _place(41.8903, 12.4923, city: 'Roma'),
        ],
      });
      final d = await _service(
        finder: f.call,
        redirects: redirects,
      ).preview(shared);
      expect((d.latitude, d.longitude), (41.8903, 12.4923));
      expect(d.certain, isTrue);
      expect(d.address.city, 'Roma');
      expect(f.near, isNotNull);
    });

    test('ad bulunamazsa açık adres denenir', () async {
      final f = _Finder({
        'Meydan 1, Roma': [_place(41.89, 12.49)],
      });
      final d = await _service(
        finder: f.call,
        redirects: redirects,
      ).preview(shared);
      expect(d.hasCoordinates, isTrue);
      expect(f.queries, ['Kolezyum, Meydan 1, Roma', 'Meydan 1, Roma']);
      expect(d.name, startsWith('Kolezyum'));
    });

    test('kimlikten uzak sonuç kabul edilmez', () async {
      final d = await _service(
        finder: (_, {near}) async => [_place(41.01, 28.97)],
        redirects: redirects,
      ).preview(shared);
      expect(d.hasCoordinates, isFalse);
    });

    test('kimlik yoksa sonuç kesin sayılmaz', () async {
      final d = await _service(
        finder: (_, {near}) async => [_place(41.01, 28.97)],
      ).preview('https://maps.google.com/?q=Market');
      expect(d.hasCoordinates, isTrue);
      expect(d.certain, isFalse);
    });

    test('koordinatlı bağlantıda adres bulucuya gidilmez', () async {
      for (final (url, lat, lng) in [
        ('https://maps.google.com/?q=41.01,29.02', 41.01, 29.02),
        (
          'https://www.google.com/maps/search/41.01,+29.02?entry=tts',
          41.01,
          29.02,
        ),
        (
          'https://www.google.com/maps/place/X/data=!3d41.01!4d29.02',
          41.01,
          29.02,
        ),
        ('https://yandex.com.tr/maps/?ll=29.02%2C41.01', 41.01, 29.02),
      ]) {
        final f = _Finder({});
        final d = await _service(finder: f.call).preview('İğne\n$url');
        expect((d.latitude, d.longitude), (lat, lng), reason: url);
        expect(d.certain, isTrue);
        expect(f.queries, isEmpty);
      }
    });

    test('bağlantıda ad yoksa paylaşılan başlık kullanılır', () async {
      final d = await _service().preview(
        'Örnek Kafe\nhttps://maps.google.com/?q=41.01,29.02',
      );
      expect(d.name, 'Örnek Kafe');
    });

    test('harita bağlantısı olmayan metin reddedilir', () {
      expect(
        () => _service().preview('merhaba https://example.com'),
        throwsA(isA<RouteShareException>()),
      );
    });
  });

  group('gönderim', () {
    CompanionPayload payload() => const CompanionPayload(
      startingPoint: RoutePoint(placeName: 'A', latitude: 41, longitude: 29),
      arrivalPoint: RoutePoint(placeName: 'B', latitude: 41.5, longitude: 29.5),
    );

    http.Client server(double lat, double lng, {int readStatus = 200}) =>
        MockClient(
          (r) async => r.method == 'POST'
              ? http.Response('', 204)
              : http.Response(
                  jsonEncode({
                    'arrivalPoint': {
                      'placeName': 'B',
                      'geolocation': {'latitude': lat, 'longitude': lng},
                    },
                  }),
                  readStatus,
                ),
        );

    test('kayıt değiştiyse başarılı, değişmediyse hata', () async {
      await _service(api: server(41.5, 29.5)).shareVerified(payload());
      await expectLater(
        _service(api: server(40, 29.5)).shareVerified(payload()),
        throwsA(
          isA<RouteShareException>().having((e) => e.code, 'code', 'NOT_SAVED'),
        ),
      );
      // Okunamazsa sunucunun kabulü yeterlidir.
      await _service(api: server(0, 0, readStatus: 500))
          .shareVerified(payload());
    });

    test('başlangıç aracın konumudur, eski rotanın başlangıcı değil', () async {
      final api = MockClient(
        (r) async => http.Response(
          jsonEncode(
            r.url.path.endsWith('/vehicle')
                ? {
                    'telemetry': {
                      'location': {
                        'content': {
                          'latitude': {'latitudeValue': 40.5},
                          'longitude': {'longitudeValue': 30.5},
                        },
                      },
                    },
                  }
                : {
                    'startingPoint': {
                      'placeName': 'Eski',
                      'geolocation': {'latitude': 1, 'longitude': 2},
                    },
                  },
          ),
          200,
        ),
      );
      final p = await _service(api: api)
          .resolveStartingPoint(VinEntry(vin: 'TESTVIN0000000001'));
      expect((p!.latitude, p.longitude), (40.5, 30.5));
    });

    test('bilinmeyen adres alanları gövdeye yazılmaz', () {
      const bare = RoutePoint(placeName: 'A', latitude: 1, longitude: 2);
      expect(bare.toJson().containsKey('address'), isFalse);
      const known = RoutePoint(
        placeName: 'A',
        latitude: 1,
        longitude: 2,
        address: RouteAddress(city: 'İzmir'),
      );
      expect(known.toJson()['address'], {'city': 'İzmir'});
    });
  });
}

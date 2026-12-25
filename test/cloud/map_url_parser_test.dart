import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opento66/src/cloud/map_url_parser.dart';

void main() {
  group('Google', () {
    test('/place/<ad>/@lat,lng', () {
      final d = MapUrlParser.parse(
        'https://www.google.com/maps/place/Galata+Kulesi/@41.0256,28.9744,17z',
      );
      expect(d.provider, MapProvider.google);
      expect(d.name, 'Galata Kulesi');
      expect(d.latitude, 41.0256);
      expect(d.longitude, 28.9744);
      expect(d.hasCoordinates, isTrue);
    });

    test('yüzde kodlu yer adı (UTF-8)', () {
      final d = MapUrlParser.parse(
        'https://www.google.com/maps/place/Ayasofya%20Camii/@41.0086,28.9802,17z',
      );
      expect(d.name, 'Ayasofya Camii');
      final d2 = MapUrlParser.parse(
        'https://www.google.com/maps/place/%C5%9Ei%C5%9Fli/@41.06,28.98,15z',
      );
      expect(d2.name, 'Şişli');
    });

    test('!3d/!4d, @ koordinatından önceliklidir', () {
      final d = MapUrlParser.parse(
        'https://www.google.com/maps/place/Foo/@41.0,29.0,17z/data=!3m1!4b1!4m6!3m5!1s0x0:0x0!8m2!3d41.0123!4d28.9876',
      );
      expect(d.latitude, 41.0123);
      expect(d.longitude, 28.9876);
      expect(d.name, 'Foo');
    });

    test('data sorgu parametresindeki !3d!4d', () {
      final d = MapUrlParser.parse(
        'https://www.google.com/maps?data=!3d40.5!4d-73.25&q=Bar',
      );
      expect(d.latitude, 40.5);
      expect(d.longitude, -73.25);
      expect(d.name, 'Bar');
    });

    test('q=lat,lng → koordinat, ad "Harita hedefi"', () {
      final d = MapUrlParser.parse('https://www.google.com/maps?q=41.01,28.97');
      expect(d.latitude, 41.01);
      expect(d.longitude, 28.97);
      expect(d.name, 'Harita hedefi');
    });

    test('api=1&query=<ad> → yalnızca ad (koordinat yok)', () {
      final d = MapUrlParser.parse(
        'https://www.google.com/maps/search/?api=1&query=Taksim+Meydan%C4%B1',
      );
      expect(d.name, 'Taksim Meydanı');
      expect(d.hasCoordinates, isFalse);
    });

    test('google.co.uk ve negatif boylam', () {
      final d = MapUrlParser.parse(
        'https://www.google.co.uk/maps?q=51.5,-0.12',
      );
      expect(d.provider, MapProvider.google);
      expect(d.latitude, 51.5);
      expect(d.longitude, -0.12);
    });

    test('loc: öneki ve aralık dışı koordinat', () {
      final ok = MapUrlParser.parse('https://maps.google.com/?q=loc:41.0,29.0');
      expect(ok.latitude, 41.0);
      final bad = MapUrlParser.parse('https://maps.google.com/?q=95.0,29.0');
      expect(bad.hasCoordinates, isFalse);
    });
  });

  group('Apple / Yandex / HERE', () {
    test('Apple ll + q', () {
      final d = MapUrlParser.parse(
        'https://maps.apple.com/?ll=41.0082,28.9784&q=Sultanahmet',
      );
      expect(d.provider, MapProvider.apple);
      expect(d.latitude, 41.0082);
      expect(d.longitude, 28.9784);
      expect(d.name, 'Sultanahmet');
    });

    test('Yandex ll = boylam,enlem (ters)', () {
      final d = MapUrlParser.parse(
        'https://yandex.com/maps/?ll=28.9784%2C41.0082&z=12&text=Ayasofya',
      );
      expect(d.provider, MapProvider.yandex);
      expect(d.latitude, 41.0082);
      expect(d.longitude, 28.9784);
      expect(d.name, 'Ayasofya');
    });

    test('Yandex .ru alt alan adı', () {
      final d = MapUrlParser.parse('https://maps.yandex.ru/?ll=29.0,41.0');
      expect(d.provider, MapProvider.yandex);
      expect(d.latitude, 41.0);
      expect(d.longitude, 29.0);
      expect(d.name, 'Harita hedefi');
    });

    test('HERE l + name', () {
      final d = MapUrlParser.parse(
        'https://share.here.com/?l=41.0,29.0&name=Ev',
      );
      expect(d.provider, MapProvider.here);
      expect(d.latitude, 41.0);
      expect(d.longitude, 29.0);
      expect(d.name, 'Ev');
    });
  });

  group('doğrulama', () {
    String code(String url) {
      try {
        MapUrlParser.parse(url);
      } on RouteShareException catch (e) {
        return e.code;
      }
      return 'OK';
    }

    test('desteklenmeyen / geçersiz girdiler', () {
      expect(code('https://example.com/maps?q=41,29'), 'UNSUPPORTED_URL');
      expect(
        code('https://maps.google.com.evil.com/?q=41,29'),
        'UNSUPPORTED_URL',
      );
      expect(code('https://evilgoogle.com/?q=41,29'), 'UNSUPPORTED_URL');
      expect(code('ftp://maps.google.com/'), 'UNSUPPORTED_URL');
      expect(code('not a url'), 'INVALID_URL');
      expect(code('maps.google.com/?q=41,29'), 'INVALID_URL');
      expect(code('https://maps.google.com/?q=${'a' * 2100}'), 'URL_TOO_LONG');
    });

    test('kısa bağlantı önce çözülmeli', () {
      expect(MapUrlParser.isShortUrl('https://maps.app.goo.gl/abc123'), isTrue);
      expect(MapUrlParser.isShortUrl('https://www.google.com/maps'), isFalse);
      expect(code('https://maps.app.goo.gl/abc123'), 'SHORT_URL_UNRESOLVED');
    });
  });

  group('kısa bağlantı çözümü', () {
    test('yönlendirmeyi izler ve hedefi çıkarır', () async {
      final client = MockClient((req) async {
        return http.Response(
          '',
          302,
          headers: {
            'location': 'https://www.google.com/maps/place/Foo/@41.0,29.0,17z',
          },
        );
      });
      final resolved = await resolveShortMapUrl(
        Uri.parse('https://maps.app.goo.gl/abc123'),
        client: client,
      );
      expect(resolved.host, 'www.google.com');
      final d = MapUrlParser.parseUri(resolved, sourceUrl: 'x');
      expect(d.name, 'Foo');
      expect(d.latitude, 41.0);
    });

    test('desteklenmeyen alana yönlenme reddedilir', () async {
      final client = MockClient((req) async {
        return http.Response(
          '',
          302,
          headers: {'location': 'https://evil.example.com/x'},
        );
      });
      expect(
        () => resolveShortMapUrl(
          Uri.parse('https://maps.app.goo.gl/abc123'),
          client: client,
        ),
        throwsA(
          isA<RouteShareException>().having(
            (e) => e.code,
            'code',
            'UNSAFE_REDIRECT',
          ),
        ),
      );
    });

    test('yönlendirme yoksa MAP_RESOLVE_FAILED', () async {
      final client = MockClient((req) async => http.Response('', 200));
      expect(
        () => resolveShortMapUrl(
          Uri.parse('https://maps.app.goo.gl/abc123'),
          client: client,
        ),
        throwsA(
          isA<RouteShareException>().having(
            (e) => e.code,
            'code',
            'MAP_RESOLVE_FAILED',
          ),
        ),
      );
    });
  });
}

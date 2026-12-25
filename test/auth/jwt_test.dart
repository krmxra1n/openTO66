import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/auth/jwt.dart';

String _b64(Object o) =>
    base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');

String _jwt(Map<String, dynamic> payload) =>
    '${_b64({'alg': 'none'})}.${_b64(payload)}.sig';

void main() {
  group('decodeJwtPayload', () {
    test('payload çözer (dolgusuz base64url)', () {
      final payload = decodeJwtPayload(_jwt({'sub': 'abc', 'exp': 1700000000}));
      expect(payload, isNotNull);
      expect(payload!['sub'], 'abc');
      expect(payload['exp'], 1700000000);
    });

    test('UTF-8 (Türkçe karakter) doğru çözülür', () {
      final payload = decodeJwtPayload(_jwt({'name': 'Çağrı Şükrü'}));
      expect(payload!['name'], 'Çağrı Şükrü');
    });

    test('geçersiz girdilerde null', () {
      expect(decodeJwtPayload(null), isNull);
      expect(decodeJwtPayload(''), isNull);
      expect(decodeJwtPayload('tek-parca'), isNull);
      expect(decodeJwtPayload('a.!!!.c'), isNull);
      // JSON ama nesne değil
      expect(decodeJwtPayload('a.${_b64([1, 2])}.c'), isNull);
    });
  });

  group('jwtExpiresAt', () {
    test('exp saniyesini UTC DateTime yapar', () {
      final at = jwtExpiresAt(_jwt({'exp': 1700000000}));
      expect(at, DateTime.utc(2023, 11, 14, 22, 13, 20));
      expect(at!.isUtc, isTrue);
    });

    test('ondalıklı exp kabul edilir', () {
      expect(
        jwtExpiresAt(_jwt({'exp': 1700000000.0})),
        DateTime.utc(2023, 11, 14, 22, 13, 20),
      );
    });

    test('exp yok / sayı değil / bozuk token -> null', () {
      expect(jwtExpiresAt(_jwt({'sub': 'x'})), isNull);
      expect(jwtExpiresAt(_jwt({'exp': '1700000000'})), isNull);
      expect(jwtExpiresAt('bozuk'), isNull);
      expect(jwtExpiresAt(null), isNull);
    });
  });
}

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/auth/pkce.dart';
import 'package:opento66/src/core/app_config.dart';

void main() {
  group('PKCE S256', () {
    test('RFC 7636 Ek B test vektörü', () {
      expect(
        codeChallengeS256('dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk'),
        'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM',
      );
    });

    test('base64url dolgusuz ve URL-güvenli', () {
      // 0xfb 0xff -> standart base64 "+/8=" ; base64url "-_8"
      expect(base64UrlNoPad([0xfb, 0xff]), '-_8');
      expect(base64UrlNoPad([1]), isNot(contains('=')));
    });

    test('verifier uzunluğu 43–128 ve karakter kümesi uygun', () {
      final p = PkceParams.generate();
      expect(p.verifier.length, inInclusiveRange(43, 128));
      final unreserved = RegExp(r'^[A-Za-z0-9\-._~]+$');
      expect(unreserved.hasMatch(p.verifier), isTrue);
      expect(unreserved.hasMatch(p.state), isTrue);
      expect(unreserved.hasMatch(p.nonce), isTrue);
    });

    test('challenge verifier ile tutarlı', () {
      final p = PkceParams.generate();
      expect(p.challenge, codeChallengeS256(p.verifier));
    });

    test('her çağrıda farklı değerler üretir', () {
      final a = PkceParams.generate();
      final b = PkceParams.generate();
      expect(a.verifier, isNot(b.verifier));
      expect(a.state, isNot(b.state));
      expect(a.nonce, isNot(b.nonce));
      expect({a.verifier, a.state, a.nonce}.length, 3);
    });

    test('tohumlu Random ile deterministik', () {
      final a = PkceParams.generate(random: Random(42));
      final b = PkceParams.generate(random: Random(42));
      expect(a.verifier, b.verifier);
    });

    test('toString sır sızdırmaz', () {
      final p = PkceParams.generate();
      final s = p.toString();
      expect(s, isNot(contains(p.verifier)));
      expect(s, isNot(contains(p.state)));
    });
  });

  group('buildAuthorizeUri', () {
    test('beklenen parametreleri içerir, client_secret yok', () {
      final p = PkceParams.generate();
      final uri = buildAuthorizeUri(p);
      expect(
        '${uri.scheme}://${uri.host}${uri.path}',
        OAuthConfig.authorizeEndpoint,
      );
      final q = uri.queryParameters;
      expect(q['client_id'], OAuthConfig.clientId);
      expect(q['redirect_uri'], OAuthConfig.redirectUri);
      expect(q['response_type'], 'code');
      expect(q['scope'], OAuthConfig.scope);
      expect(q['state'], p.state);
      expect(q['nonce'], p.nonce);
      expect(q['code_challenge'], p.challenge);
      expect(q['code_challenge_method'], 'S256');
      expect(q.containsKey('client_secret'), isFalse);
      expect(q.containsKey('code_verifier'), isFalse);
    });
  });
}

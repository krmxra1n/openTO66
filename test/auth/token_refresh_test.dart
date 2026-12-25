import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opento66/src/auth/auth_controller.dart';
import 'package:opento66/src/auth/auth_models.dart';
import 'package:opento66/src/auth/oauth_browser.dart';
import 'package:opento66/src/auth/pkce.dart';
import 'package:opento66/src/auth/token_endpoint.dart';
import 'package:opento66/src/auth/token_store.dart';
import 'package:opento66/src/core/app_config.dart';

// ------------------------------------------------------------- yardımcılar

final DateTime _now = DateTime.utc(2026, 1, 1, 12);

String _b64(Object o) =>
    base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');

/// Sentetik JWT; [exp] şimdiden itibaren saniye farkı. İmza sahte.
String _jwt(int expInSeconds, {String? nonce, String tag = 'x'}) {
  final exp =
      _now.add(Duration(seconds: expInSeconds)).millisecondsSinceEpoch ~/ 1000;
  return '${_b64({'alg': 'none'})}.'
      '${_b64({'exp': exp, 'tag': tag, 'nonce': ?nonce})}.sig';
}

TokenSet _tokens(
  int expInSeconds, {
  String refresh = 'refresh-1',
  String tag = 'old',
}) => TokenSet(
  accessToken: _jwt(expInSeconds, tag: tag),
  refreshToken: refresh,
  expiresAt: _now.add(Duration(seconds: expInSeconds)),
);

/// Sahte token endpoint: çağrı sayar, isteğe bağlı kapıyla (Completer) bekletir.
class FakeTokenEndpoint implements TokenEndpoint {
  int refreshCalls = 0;
  int exchangeCalls = 0;
  Completer<TokenSet>? gate;
  Object? refreshError;
  TokenSet Function()? refreshResult;

  String? lastCode;
  String? lastVerifier;
  String? lastNonce;
  TokenSet? exchangeResult;

  @override
  Future<TokenSet> refresh(TokenSet current) async {
    refreshCalls++;
    if (gate != null) return gate!.future;
    if (refreshError != null) throw refreshError!;
    return (refreshResult ?? () => _tokens(3600, tag: 'new'))();
  }

  @override
  Future<TokenSet> exchangeCode({
    required String code,
    required String codeVerifier,
    String? expectedNonce,
  }) async {
    exchangeCalls++;
    lastCode = code;
    lastVerifier = codeVerifier;
    lastNonce = expectedNonce;
    return exchangeResult ?? _tokens(3600, tag: 'login');
  }
}

/// Sahte tarayıcı: authorize URL'sini yakalar, [respond] ile geri çağrı üretir.
class FakeBrowser implements AuthBrowser {
  Uri? lastUrl;
  Uri Function(Uri authorizeUrl)? respond;
  Object? error;

  @override
  Future<Uri> authorize(Uri authorizeUrl, {String? callbackScheme}) async {
    lastUrl = authorizeUrl;
    if (error != null) throw error!;
    return respond!(authorizeUrl);
  }
}

AuthController _controller(
  InMemoryTokenStore store,
  FakeTokenEndpoint endpoint, {
  FakeBrowser? browser,
}) => AuthController(
  store: store,
  endpoint: endpoint,
  browser: browser ?? FakeBrowser(),
  clock: () => _now,
);

// ------------------------------------------------------------------ testler

void main() {
  group('AuthController refresh', () {
    test(
      'süresi dolmuş oturum restore sırasında refresh ile yenilenir',
      () async {
        final store = InMemoryTokenStore(_tokens(-120));
        final endpoint = FakeTokenEndpoint();
        final c = _controller(store, endpoint);

        await c.restore();

        expect(endpoint.refreshCalls, 1);
        expect(c.state.status, AuthStatus.authenticated);
        final saved = await store.read();
        expect(saved!.refreshToken, 'refresh-1');
        expect(saved.accessToken, isNot(_tokens(-120).accessToken));
        expect(c.state.accessToken, saved.accessToken);
        expect(store.writeCount, 1);
      },
    );

    test(
      'oturum süresi dolunca validAccessToken refresh ile yeniler',
      () async {
        final endpoint = FakeTokenEndpoint();
        final store = InMemoryTokenStore(_tokens(3600));
        var now = _now;
        final c = AuthController(
          store: store,
          endpoint: endpoint,
          browser: FakeBrowser(),
          clock: () => now,
        );
        await c.restore();
        expect(endpoint.refreshCalls, 0);

        now = _now.add(const Duration(minutes: 90)); // token süresi doldu
        final renewed = TokenSet(
          accessToken: _jwt(3600 * 3, tag: 'yeni'),
          refreshToken: 'refresh-2',
          expiresAt: _now.add(const Duration(hours: 3)),
        );
        endpoint.refreshResult = () => renewed;
        final token = await c.validAccessToken();

        expect(endpoint.refreshCalls, 1);
        expect(token, renewed.accessToken);
        expect((await store.read())!.refreshToken, 'refresh-2');
        expect(c.state.status, AuthStatus.authenticated);
      },
    );

    test('geçerli token için refresh çağrılmaz', () async {
      final endpoint = FakeTokenEndpoint();
      final c = _controller(InMemoryTokenStore(_tokens(3600)), endpoint);
      await c.restore();
      final t1 = await c.validAccessToken();
      final t2 = await c.validAccessToken();
      expect(t1, t2);
      expect(endpoint.refreshCalls, 0);
    });

    test('refresh-ahead: 60 sn içinde dolacak token yenilenir', () async {
      final endpoint = FakeTokenEndpoint();
      final store = InMemoryTokenStore(_tokens(3600));
      var now = _now;
      final c = AuthController(
        store: store,
        endpoint: endpoint,
        browser: FakeBrowser(),
        clock: () => now,
      );
      await c.restore();
      now = _now.add(const Duration(seconds: 3600 - 30)); // 30 sn kaldı
      await c.validAccessToken();
      expect(endpoint.refreshCalls, 1);
    });

    test('eşzamanlı validAccessToken çağrıları TEK refresh yapar', () async {
      final endpoint = FakeTokenEndpoint()..gate = Completer<TokenSet>();
      final store = InMemoryTokenStore(_tokens(-10));
      final c = _controller(store, endpoint);
      // restore kapıda takılır; durumu elle kurmak yerine token'ı yükle.
      final restoring = c.restore();
      await Future<void>.delayed(Duration.zero);

      final calls = List.generate(8, (_) => c.validAccessToken());
      await Future<void>.delayed(Duration.zero);
      expect(endpoint.refreshCalls, 1, reason: 'tek uçuşta paylaşılmalı');

      final fresh = _tokens(3600, tag: 'fresh');
      endpoint.gate!.complete(fresh);
      final results = await Future.wait(calls);
      await restoring;

      expect(endpoint.refreshCalls, 1);
      expect(results.toSet(), {fresh.accessToken});
      expect(store.writeCount, 1);
    });

    test(
      'refresh bittikten sonra yeni refresh yeniden başlatılabilir',
      () async {
        final endpoint = FakeTokenEndpoint();
        var now = _now;
        final c = AuthController(
          store: InMemoryTokenStore(_tokens(-10)),
          endpoint: endpoint,
          browser: FakeBrowser(),
          clock: () => now,
        );
        await c.restore();
        expect(endpoint.refreshCalls, 1);
        now = now.add(const Duration(hours: 5));
        await c.validAccessToken();
        expect(endpoint.refreshCalls, 2);
      },
    );

    test(
      'invalid_grant -> logout, depo temizlenir, validAccessToken null',
      () async {
        final endpoint = FakeTokenEndpoint()
          ..refreshError = const TokenEndpointException(
            TokenEndpointFailure.invalidGrant,
            'geçersiz',
            detail: 'invalid_grant',
          );
        final store = InMemoryTokenStore(_tokens(-10));
        final c = _controller(store, endpoint);

        await c.restore();

        expect(c.state.status, AuthStatus.unauthenticated);
        expect(c.state.error, isNotNull);
        expect(await store.read(), isNull);
        expect(await c.validAccessToken(), isNull);
      },
    );

    test('invalid_grant eşzamanlı çağrıların hepsinde null döner', () async {
      final endpoint = FakeTokenEndpoint()..gate = Completer<TokenSet>();
      final store = InMemoryTokenStore(_tokens(-10));
      final c = _controller(store, endpoint);
      final restoring = c.restore();
      await Future<void>.delayed(Duration.zero);
      final calls = List.generate(3, (_) => c.validAccessToken());
      await Future<void>.delayed(Duration.zero);

      endpoint.gate!.completeError(
        const TokenEndpointException(
          TokenEndpointFailure.invalidGrant,
          'geçersiz',
        ),
      );
      expect(await Future.wait(calls), [null, null, null]);
      await restoring;
      expect(endpoint.refreshCalls, 1);
      expect(c.state.status, AuthStatus.unauthenticated);
    });

    test('refresh token yoksa ve token dolmuşsa logout', () async {
      final endpoint = FakeTokenEndpoint();
      final store = InMemoryTokenStore(
        TokenSet(
          accessToken: _jwt(-10),
          expiresAt: _now.subtract(const Duration(seconds: 10)),
        ),
      );
      final c = _controller(store, endpoint);
      await c.restore();
      expect(endpoint.refreshCalls, 0);
      expect(c.state.status, AuthStatus.unauthenticated);
      expect(await store.read(), isNull);
    });

    test('ağ hatası: token dolmuşsa fırlatır ama oturum silinmez', () async {
      final endpoint = FakeTokenEndpoint()
        ..refreshError = const TokenEndpointException(
          TokenEndpointFailure.unreachable,
          'ulaşılamadı',
        );
      final store = InMemoryTokenStore(_tokens(3600));
      var now = _now;
      final c = AuthController(
        store: store,
        endpoint: endpoint,
        browser: FakeBrowser(),
        clock: () => now,
      );
      await c.restore();
      now = _now.add(const Duration(hours: 2));

      await expectLater(
        c.validAccessToken(),
        throwsA(isA<TokenEndpointException>()),
      );
      expect(await store.read(), isNotNull);
    });

    for (final (name, error) in [
      ('internet yok', TokenEndpointFailure.unreachable),
      ('araya giren ağ sayfası', TokenEndpointFailure.invalidResponse),
    ]) {
      test('açılışta $name: süresi dolmuş oturum açık kalır', () async {
        final endpoint = FakeTokenEndpoint()
          ..refreshError = TokenEndpointException(error, 'yok');
        final store = InMemoryTokenStore(_tokens(-7200));
        final c = _controller(store, endpoint);
        await c.restore();
        expect(c.state.status, AuthStatus.authenticated);
        expect(await store.read(), isNotNull);
        // Sunucu isteği eski token'la gitmez.
        await expectLater(
          c.validAccessToken(),
          throwsA(isA<TokenEndpointException>()),
        );
        // İnternet gelince kendiliğinden yenilenir.
        endpoint.refreshError = null;
        expect(await c.validAccessToken(), isNotNull);
      });
    }

    test('açılışta sunucunun açık reddi oturumu açık tutmaz', () async {
      final endpoint = FakeTokenEndpoint()
        ..refreshError = const TokenEndpointException(
          TokenEndpointFailure.rejected,
          'red',
          detail: 'invalid_client',
        );
      final c = _controller(InMemoryTokenStore(_tokens(-10)), endpoint);
      await c.restore();
      expect(c.state.status, AuthStatus.error);
    });

    test(
      'zayıf internette açılış beklemez; geç gelen ret oturumu kapatır',
      () async {
        final endpoint = FakeTokenEndpoint()..gate = Completer<TokenSet>();
        final store = InMemoryTokenStore(_tokens(-10));
        final c = AuthController(
          store: store,
          endpoint: endpoint,
          browser: FakeBrowser(),
          clock: () => _now,
          restoreGrace: const Duration(milliseconds: 10),
        );
        await c.restore();
        expect(c.state.status, AuthStatus.authenticated);
        endpoint.gate!.completeError(
          const TokenEndpointException(
            TokenEndpointFailure.invalidGrant,
            'red',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 5));
        expect(c.state.status, AuthStatus.unauthenticated);
        expect(await store.read(), isNull);
      },
    );

    test('ağ hatası: token hâlâ geçerliyse mevcut token döner', () async {
      final endpoint = FakeTokenEndpoint()
        ..refreshError = const TokenEndpointException(
          TokenEndpointFailure.unreachable,
          'ulaşılamadı',
        );
      final t = _tokens(3600);
      final store = InMemoryTokenStore(t);
      var now = _now;
      final c = AuthController(
        store: store,
        endpoint: endpoint,
        browser: FakeBrowser(),
        clock: () => now,
      );
      await c.restore();
      now = _now.add(
        const Duration(seconds: 3600 - 30),
      ); // ahead içinde, dolmadı
      expect(await c.validAccessToken(), t.accessToken);
      expect(endpoint.refreshCalls, 1);
    });

    test('refresh sürerken logout: eski refresh sonucu atılır', () async {
      final endpoint = FakeTokenEndpoint()..gate = Completer<TokenSet>();
      final store = InMemoryTokenStore(_tokens(-10));
      final c = _controller(store, endpoint);
      final restoring = c.restore();
      await Future<void>.delayed(Duration.zero);

      await c.logout();
      endpoint.gate!.complete(_tokens(3600, tag: 'late'));
      await restoring;

      expect(c.state.status, AuthStatus.unauthenticated);
      expect(await store.read(), isNull);
      expect(await c.validAccessToken(), isNull);
    });

    test('kayıt yoksa restore -> unauthenticated', () async {
      final c = _controller(InMemoryTokenStore(), FakeTokenEndpoint());
      expect(c.state.status, AuthStatus.unknown);
      await c.restore();
      expect(c.state.status, AuthStatus.unauthenticated);
      expect(await c.validAccessToken(), isNull);
    });
  });

  group('AuthController login', () {
    test('başarılı akış: PKCE doğrulayıcı koda bağlanır, token saklanır', () async {
      final endpoint = FakeTokenEndpoint();
      final store = InMemoryTokenStore();
      final browser = FakeBrowser()
        ..respond = (url) => Uri.parse(
          '${OAuthConfig.redirectUri}?code=abc&state=${url.queryParameters['state']}',
        );
      final c = _controller(store, endpoint, browser: browser);

      await c.login();

      expect(c.state.status, AuthStatus.authenticated);
      expect(endpoint.lastCode, 'abc');
      // Gönderilen verifier, authorize isteğindeki challenge ile eşleşmeli.
      final q = browser.lastUrl!.queryParameters;
      expect(codeChallengeS256(endpoint.lastVerifier!), q['code_challenge']);
      expect(endpoint.lastNonce, q['nonce']);
      expect(await store.read(), isNotNull);
    });

    test('state uyuşmazlığı reddedilir, kod değişimi yapılmaz', () async {
      final endpoint = FakeTokenEndpoint();
      final browser = FakeBrowser()
        ..respond = (_) =>
            Uri.parse('${OAuthConfig.redirectUri}?code=abc&state=sahte');
      final c = _controller(InMemoryTokenStore(), endpoint, browser: browser);
      await c.login();
      expect(c.state.status, AuthStatus.error);
      expect(endpoint.exchangeCalls, 0);
    });

    test('kullanıcı iptali -> unauthenticated', () async {
      final browser = FakeBrowser()..error = const AuthCancelledException();
      final c = _controller(
        InMemoryTokenStore(),
        FakeTokenEndpoint(),
        browser: browser,
      );
      await c.login();
      expect(c.state.status, AuthStatus.unauthenticated);
    });

    test('sunucu error parametresi -> error durumu', () async {
      final browser = FakeBrowser()
        ..respond = (_) =>
            Uri.parse('${OAuthConfig.redirectUri}?error=access_denied');
      final endpoint = FakeTokenEndpoint();
      final c = _controller(InMemoryTokenStore(), endpoint, browser: browser);
      await c.login();
      expect(c.state.status, AuthStatus.error);
      expect(endpoint.exchangeCalls, 0);
    });

    test('logout oturumu ve depoyu temizler', () async {
      final store = InMemoryTokenStore(_tokens(3600));
      final c = _controller(store, FakeTokenEndpoint());
      await c.restore();
      await c.logout();
      expect(c.state.status, AuthStatus.unauthenticated);
      expect(await store.read(), isNull);
      expect(await c.validAccessToken(), isNull);
    });
  });

  group('HttpTokenEndpoint (MockClient)', () {
    HttpTokenEndpoint make(MockClientHandler h) =>
        HttpTokenEndpoint(client: MockClient(h), clock: () => _now);

    test(
      'refresh: form gövdesi doğru, client_secret yok, refresh token korunur',
      () async {
        late http.BaseRequest seen;
        late String body;
        final endpoint = make((req) async {
          seen = req;
          body = req.body;
          return http.Response(
            jsonEncode({
              'access_token': _jwt(3600, tag: 'n'),
              'token_type': 'Bearer',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        });
        final prev = _tokens(-5, refresh: 'eski-refresh');
        final fresh = await endpoint.refresh(prev);

        expect(seen.url.toString(), OAuthConfig.tokenEndpoint);
        final form = Uri.splitQueryString(body);
        expect(form['grant_type'], 'refresh_token');
        expect(form['client_id'], OAuthConfig.clientId);
        expect(form['refresh_token'], 'eski-refresh');
        expect(form.containsKey('client_secret'), isFalse);
        expect(fresh.refreshToken, 'eski-refresh'); // yanıtta yoksa korunur
        expect(fresh.expiresAt, _now.add(const Duration(hours: 1)));
      },
    );

    test('exchangeCode: verifier ve redirect_uri gönderilir', () async {
      late String body;
      final endpoint = make((req) async {
        body = req.body;
        return http.Response(
          jsonEncode({
            'access_token': 'opak-token', // JWT değil -> expires_in kullanılır
            'refresh_token': 'r2',
            'expires_in': 300,
          }),
          200,
        );
      });
      final t = await endpoint.exchangeCode(code: 'kod', codeVerifier: 'ver');
      final form = Uri.splitQueryString(body);
      expect(form['grant_type'], 'authorization_code');
      expect(form['code'], 'kod');
      expect(form['code_verifier'], 'ver');
      expect(form['redirect_uri'], OAuthConfig.redirectUri);
      expect(t.refreshToken, 'r2');
      expect(t.expiresAt, _now.add(const Duration(seconds: 300)));
    });

    test('nonce uyuşmazlığı reddedilir', () async {
      final endpoint = make(
        (req) async => http.Response(
          jsonEncode({
            'access_token': _jwt(3600),
            'id_token': _jwt(3600, nonce: 'baska'),
          }),
          200,
        ),
      );
      await expectLater(
        endpoint.exchangeCode(
          code: 'k',
          codeVerifier: 'v',
          expectedNonce: 'beklenen',
        ),
        throwsA(
          isA<TokenEndpointException>().having(
            (e) => e.failure,
            'failure',
            TokenEndpointFailure.invalidResponse,
          ),
        ),
      );
    });

    test('400 invalid_grant ayrıştırılır', () async {
      final endpoint = make(
        (req) async => http.Response(
          jsonEncode({
            'error': 'invalid_grant',
            'error_description': 'Token is not active',
          }),
          400,
        ),
      );
      await expectLater(
        endpoint.refresh(_tokens(-5)),
        throwsA(
          isA<TokenEndpointException>().having(
            (e) => e.isInvalidGrant,
            'isInvalidGrant',
            isTrue,
          ),
        ),
      );
    });

    test('diğer 4xx -> rejected (invalid_grant değil)', () async {
      final endpoint = make(
        (req) async =>
            http.Response(jsonEncode({'error': 'invalid_client'}), 401),
      );
      await expectLater(
        endpoint.refresh(_tokens(-5)),
        throwsA(
          isA<TokenEndpointException>().having(
            (e) => e.failure,
            'failure',
            TokenEndpointFailure.rejected,
          ),
        ),
      );
    });

    test('ağ hatası -> unreachable', () async {
      final endpoint = make((req) async => throw http.ClientException('yok'));
      await expectLater(
        endpoint.refresh(_tokens(-5)),
        throwsA(
          isA<TokenEndpointException>().having(
            (e) => e.failure,
            'failure',
            TokenEndpointFailure.unreachable,
          ),
        ),
      );
    });

    test('access_token yoksa -> invalidResponse', () async {
      final endpoint = make((req) async => http.Response('{}', 200));
      await expectLater(
        endpoint.refresh(_tokens(-5)),
        throwsA(
          isA<TokenEndpointException>().having(
            (e) => e.failure,
            'failure',
            TokenEndpointFailure.invalidResponse,
          ),
        ),
      );
    });

    test('hata mesajları token içermez', () async {
      final prev = _tokens(-5, refresh: 'GIZLI-REFRESH');
      final endpoint = make(
        (req) async =>
            http.Response(jsonEncode({'error': 'invalid_grant'}), 400),
      );
      try {
        await endpoint.refresh(prev);
        fail('fırlatmalıydı');
      } on TokenEndpointException catch (e) {
        expect(e.toString(), isNot(contains('GIZLI-REFRESH')));
        expect(e.message, isNot(contains('GIZLI-REFRESH')));
      }
    });
  });
}

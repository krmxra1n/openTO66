// İzolatlar arası yenileme kilidi (spec §4) ve arka plan oturumu testleri.
// Gerçek dosya sistemi kullanılır (geçici dizin); ağ/native çağrı YOKTUR.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/auth/auth_controller.dart';
import 'package:opento66/src/auth/auth_lock.dart';
import 'package:opento66/src/auth/auth_models.dart';
import 'package:opento66/src/auth/oauth_browser.dart';
import 'package:opento66/src/auth/token_endpoint.dart';
import 'package:opento66/src/auth/token_store.dart';
import 'package:opento66/src/background/background_auth.dart';

final DateTime _now = DateTime.utc(2026, 1, 1, 12);

TokenSet _tokens(
  int expInSeconds, {
  String refresh = 'r1',
  String tag = 'old',
}) => TokenSet(
  accessToken: 'access-$tag',
  refreshToken: refresh,
  expiresAt: _now.add(Duration(seconds: expInSeconds)),
);

/// Refresh token rotasyonu yapan sahte sunucu: eski refresh ikinci kez
/// kullanılırsa `invalid_grant` (gerçek Keycloak davranışı).
class _RotatingEndpoint implements TokenEndpoint {
  int calls = 0;
  String valid = 'r1';

  @override
  Future<TokenSet> refresh(TokenSet current) async {
    calls++;
    await Future<void>.delayed(const Duration(milliseconds: 40));
    if (current.refreshToken != valid) {
      throw const TokenEndpointException(
        TokenEndpointFailure.invalidGrant,
        'geçersiz',
        detail: 'invalid_grant',
      );
    }
    valid = 'r${calls + 1}';
    return _tokens(3600, refresh: valid, tag: 'new$calls');
  }

  @override
  Future<TokenSet> exchangeCode({
    required String code,
    required String codeVerifier,
    String? expectedNonce,
  }) => throw UnimplementedError();
}

class _NoBrowser implements AuthBrowser {
  @override
  Future<Uri> authorize(Uri url, {String? callbackScheme}) =>
      throw UnimplementedError();
}

/// Ortak depo (iki izolatın aynı Keychain/Keystore'u görmesini taklit eder).
class _SharedStore extends InMemoryTokenStore {
  _SharedStore(super.t);
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('authlock'));
  tearDown(() => dir.deleteSync(recursive: true));

  FileAuthLock lockOf({Duration timeout = const Duration(seconds: 5)}) =>
      FileAuthLock(File('${dir.path}/auth.lock'), timeout: timeout);

  group('FileAuthLock', () {
    test('kritik bölümler iç içe geçmez (karşılıklı dışlama)', () async {
      // İki ayrı örnek = iki izolat gibi; aynı dosya.
      final a = lockOf();
      final b = lockOf();
      final log = <String>[];
      Future<void> job(AuthLock l, String n) => l.synchronized(() async {
        log.add('$n+');
        await Future<void>.delayed(const Duration(milliseconds: 60));
        log.add('$n-');
      });
      await Future.wait([job(a, 'A'), job(b, 'B'), job(a, 'C')]);
      // Her '+' hemen kendi '-' ile kapanmalı.
      for (var i = 0; i < log.length; i += 2) {
        expect(log[i].substring(0, 1), log[i + 1].substring(0, 1));
        expect(log[i].endsWith('+'), isTrue);
      }
      expect(log, hasLength(6));
      expect(File('${dir.path}/auth.lock').existsSync(), isFalse);
    });

    test('hata olsa da kilit bırakılır', () async {
      final l = lockOf();
      await expectLater(
        l.synchronized<void>(() async => throw StateError('x')),
        throwsStateError,
      );
      expect(File('${dir.path}/auth.lock').existsSync(), isFalse);
      await l.synchronized(() async {}); // yeniden alınabilir
    });

    test('tutulan kilit zaman aşımında AuthLockTimeout fırlatır', () async {
      File('${dir.path}/auth.lock').writeAsStringSync('1');
      final l = FileAuthLock(
        File('${dir.path}/auth.lock'),
        timeout: const Duration(milliseconds: 200),
        pollInterval: const Duration(milliseconds: 20),
      );
      await expectLater(
        l.synchronized(() async {}),
        throwsA(isA<AuthLockTimeout>()),
      );
    });

    test('çöken süreçten kalan bayat kilit kırılır', () async {
      final f = File('${dir.path}/auth.lock')..writeAsStringSync('1');
      f.setLastModifiedSync(
        DateTime.now().subtract(const Duration(minutes: 5)),
      );
      var ran = false;
      await lockOf(timeout: const Duration(seconds: 2)).synchronized(() async {
        ran = true;
      });
      expect(ran, isTrue);
    });
  });

  group('eşzamanlı yenileme', () {
    AuthController controller(
      TokenStore store,
      TokenEndpoint ep,
      AuthLock lock,
    ) => AuthController(
      store: store,
      endpoint: ep,
      browser: _NoBrowser(),
      clock: () => _now,
      lock: lock,
    );

    test(
      'iki AuthController (ön plan + ikinci izolat) → TEK refresh çağrısı',
      () async {
        final store = _SharedStore(_tokens(30)); // 60 sn eşiğinin altında
        final ep = _RotatingEndpoint();
        final a = controller(store, ep, lockOf());
        final b = controller(store, ep, lockOf());
        await Future.wait([a.restore(), b.restore()]);
        // restore zaten yenilemeyi tetikledi; çağrı sayısı 1 olmalı.
        expect(ep.calls, 1);
        expect(store.clearCount, 0);
        expect(await a.validAccessToken(), isNotNull);
        expect(await b.validAccessToken(), isNotNull);
        expect(ep.calls, 1);
      },
    );

    test(
      'kilitsiz kurulumda aynı senaryo oturumu düşürür (kilidin gerekçesi)',
      () async {
        final store = _SharedStore(_tokens(30));
        final ep = _RotatingEndpoint();
        final a = controller(store, ep, const NoAuthLock());
        final b = controller(store, ep, const NoAuthLock());
        await Future.wait([a.restore(), b.restore()]);
        expect(ep.calls, 2); // ikisi de yeniledi → ikincisi invalid_grant
        expect(store.clearCount, greaterThan(0));
      },
    );

    test(
      'ön plan + arka plan (BackgroundAuth) → TEK refresh, oturum silinmez',
      () async {
        final store = _SharedStore(_tokens(30));
        final ep = _RotatingEndpoint();
        final fg = controller(store, ep, lockOf());
        final bg = BackgroundAuth(
          store: store,
          endpoint: ep,
          lock: lockOf(),
          clock: () => _now,
        );
        await store.read(); // yüklü
        final results = await Future.wait([
          fg.restore().then((_) => null),
          bg.acquire(),
        ]);
        final bgRes = results[1] as BackgroundAuthResult;
        expect(bgRes.status, BackgroundAuthStatus.ok);
        expect(ep.calls, 1);
        expect(store.clearCount, 0);
      },
    );
  });

  group('BackgroundAuth', () {
    BackgroundAuth bg(TokenStore s, TokenEndpoint e) => BackgroundAuth(
      store: s,
      endpoint: e,
      lock: lockOf(),
      clock: () => _now,
    );

    test('oturum yok → signedOut', () async {
      final r = await bg(InMemoryTokenStore(), _RotatingEndpoint()).acquire();
      expect(r.status, BackgroundAuthStatus.signedOut);
    });

    test('süresine ≥ 2 dk varsa yenilemez', () async {
      final ep = _RotatingEndpoint();
      final r = await bg(InMemoryTokenStore(_tokens(300)), ep).acquire();
      expect(r.status, BackgroundAuthStatus.ok);
      expect(ep.calls, 0);
    });

    test('invalid_grant → needsLogin ve oturum SİLİNMEZ', () async {
      final store = InMemoryTokenStore(_tokens(30, refresh: 'bozuk'));
      final r = await bg(store, _RotatingEndpoint()).acquire();
      expect(r.status, BackgroundAuthStatus.needsLogin);
      expect(store.clearCount, 0);
      expect(await store.read(), isNotNull);
    });

    test('ağ hatası → token hâlâ geçerliyse onu kullanır', () async {
      final ep = _FailingEndpoint();
      final r = await bg(InMemoryTokenStore(_tokens(60)), ep).acquire();
      expect(r.status, BackgroundAuthStatus.ok);
    });

    test('ağ hatası + süresi dolmuş → unavailable', () async {
      final r = await bg(
        InMemoryTokenStore(_tokens(-10)),
        _FailingEndpoint(),
      ).acquire();
      expect(r.status, BackgroundAuthStatus.unavailable);
    });
  });
}

class _FailingEndpoint implements TokenEndpoint {
  @override
  Future<TokenSet> refresh(TokenSet current) async =>
      throw const TokenEndpointException(
        TokenEndpointFailure.unreachable,
        'ağ',
      );

  @override
  Future<TokenSet> exchangeCode({
    required String code,
    required String codeVerifier,
    String? expectedNonce,
  }) => throw UnimplementedError();
}

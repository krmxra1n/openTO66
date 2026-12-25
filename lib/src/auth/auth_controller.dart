/// Kimlik denetleyicisi: restore / login / logout / validAccessToken.
library;

import 'dart:async';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'auth_lock.dart';
import 'auth_models.dart';
import 'oauth_browser.dart';
import 'pkce.dart';
import 'token_endpoint.dart';
import 'token_store.dart';

/// Access token süresi dolmadan bu kadar önce yenilenir (Node: 60 sn).
const Duration kRefreshAhead = Duration(seconds: 60);

/// Açılışta yenileme en çok bu kadar beklenir; zayıf internette uygulama
/// açılış ekranında takılmaz, yenileme arkada sürer.
const Duration kRestoreGrace = Duration(seconds: 3);

class AuthController extends StateNotifier<AuthState> {
  AuthController({
    required this._store,
    required this._endpoint,
    required this._browser,
    DateTime Function()? clock,
    this._random,
    this._refreshAhead = kRefreshAhead,
    this._restoreGrace = kRestoreGrace,
    this._lock,
  }) : _clock = clock ?? DateTime.now,
       super(const AuthState());

  final TokenStore _store;
  final TokenEndpoint _endpoint;
  final AuthBrowser _browser;
  final DateTime Function() _clock;
  final Random? _random;
  final Duration _refreshAhead;
  final Duration _restoreGrace;

  /// İzolatlar arası yenileme kilidi (spec §4). null → kilitsiz (eski davranış).
  final AuthLock? _lock;

  TokenSet? _tokens;

  /// Tek uçuşta refresh: eşzamanlı çağrıların hepsi aynı Future'ı bekler.
  Future<TokenSet?>? _refreshInFlight;

  /// logout/login sonrası geç dönen eski refresh'in sonucunu çöpe atmak için.
  int _epoch = 0;

  // ---------------------------------------------------------------- restore

  /// Açılışta saklı token'ı yükler; gerekirse yeniler.
  ///
  /// İnternet yoksa süresi dolmuş token'la da oturum AÇIK kalır: dijital
  /// anahtar internetsiz çalışır, sunucu istekleri ise [validAccessToken]
  /// token'ı yenileyemediği için hata verir. Oturumu yalnızca sunucunun açık
  /// reddi (`invalid_grant`) kapatır.
  Future<void> restore() async {
    final stored = await _store.read();
    if (stored == null) {
      _tokens = null;
      _emit(const AuthState(status: AuthStatus.unauthenticated));
      return;
    }
    _tokens = stored;

    if (!stored.needsRefresh(_clock(), _refreshAhead)) {
      _emitAuthenticated(stored);
      return;
    }
    // Refresh token yoksa endpoint'e gidilmez: token geçerliyse korunur,
    // dolmuşsa oturum sonlandırılır.
    if (!stored.hasRefreshToken) {
      if (stored.isExpired(_clock())) {
        await _endSession('Oturum süresi doldu. Lütfen tekrar giriş yapın.');
      } else {
        _emitAuthenticated(stored);
      }
      return;
    }
    final refresh = _refreshShared();
    try {
      // Sonuç (yeni token veya oturumun kapanması) durumu kendisi ayarlar.
      await refresh.timeout(_restoreGrace);
    } on TimeoutException {
      // Geç gelen hata açılışı etkilemez; sonraki istek yeniden dener.
      unawaited(refresh.then<void>((_) {}, onError: (_) {}));
      if (_tokens != null) _emitAuthenticated(_tokens!);
    } on TokenEndpointException catch (e) {
      final current = _tokens;
      if (current != null && (e.isTemporary || !current.isExpired(_clock()))) {
        _emitAuthenticated(current);
      } else {
        _emit(AuthState(status: AuthStatus.error, error: e.message));
      }
    }
  }

  // ------------------------------------------------------------------ login

  Future<void> login() async {
    if (state.status == AuthStatus.authenticating) return;
    final epoch = ++_epoch;
    _emit(const AuthState(status: AuthStatus.authenticating));

    final pkce = PkceParams.generate(random: _random);
    try {
      final callback = await _browser.authorize(buildAuthorizeUri(pkce));
      if (epoch != _epoch) return;

      final params = callback.queryParameters;
      final oauthError = params['error'];
      if (oauthError != null) {
        _fail('Giriş reddedildi ($oauthError). Lütfen tekrar deneyin.');
        return;
      }
      if (params['state'] != pkce.state) {
        _fail(
          'Giriş isteği doğrulanamadı (state uyuşmuyor). '
          'Lütfen girişi yeniden başlatın.',
        );
        return;
      }
      final code = params['code'];
      if (code == null || code.isEmpty) {
        _fail('Giriş yanıtında yetkilendirme kodu bulunamadı.');
        return;
      }

      final tokens = await _endpoint.exchangeCode(
        code: code,
        codeVerifier: pkce.verifier,
        expectedNonce: pkce.nonce,
      );
      if (epoch != _epoch) return;
      await _store.write(tokens);
      _tokens = tokens;
      _emitAuthenticated(tokens);
    } on AuthCancelledException {
      if (epoch != _epoch) return;
      _emit(
        const AuthState(
          status: AuthStatus.unauthenticated,
          error: 'Giriş iptal edildi.',
        ),
      );
    } on TokenEndpointException catch (e) {
      if (epoch != _epoch) return;
      _fail(e.message);
    } catch (_) {
      if (epoch != _epoch) return;
      _fail(
        'Giriş sırasında beklenmeyen bir hata oluştu. Lütfen tekrar deneyin.',
      );
    }
  }

  // ----------------------------------------------------------------- logout

  Future<void> logout() async {
    _epoch++;
    _tokens = null;
    _refreshInFlight = null;
    await _store.clear();
    _emit(const AuthState(status: AuthStatus.unauthenticated));
  }

  // ------------------------------------------------------ validAccessToken

  /// Geçerli access token döndürür; süresi 60 sn içinde dolacaksa yeniler.
  ///
  /// - Oturum yoksa veya refresh `invalid_grant` ile reddedilirse (oturum
  ///   sonlanır, logout yapılır) `null` döner.
  /// - Ağ gibi geçici bir hata olursa ve token gerçekten dolmuşsa
  ///   [TokenEndpointException] fırlatır (oturum silinmez); token hâlâ
  ///   geçerliyse mevcut token döner.
  Future<String?> validAccessToken() async {
    final tokens = _tokens;
    if (tokens == null) return null;
    final now = _clock();
    if (!tokens.needsRefresh(now, _refreshAhead)) return tokens.accessToken;

    if (!tokens.hasRefreshToken) {
      if (!tokens.isExpired(now)) return tokens.accessToken;
      await _endSession('Oturum süresi doldu. Lütfen tekrar giriş yapın.');
      return null;
    }

    try {
      return (await _refreshShared())?.accessToken;
    } on TokenEndpointException {
      final current = _tokens;
      if (current != null && !current.isExpired(_clock())) {
        return current.accessToken;
      }
      rethrow;
    }
  }

  // --------------------------------------------------------------- internal

  Future<TokenSet?> _refreshShared() {
    return _refreshInFlight ??= _doRefresh().whenComplete(() {
      _refreshInFlight = null;
    });
  }

  Future<TokenSet?> _doRefresh() async {
    final lock = _lock;
    if (lock == null) {
      final current = _tokens;
      return current == null ? null : _refreshWith(current);
    }
    try {
      return await lock.synchronized<TokenSet?>(() async {
        var current = _tokens;
        if (current == null) return null;
        // Kilit alındıktan SONRA token yeniden okunur: arka plan izolatı (veya
        // başka bir yenileme) bu arada rotasyon yapmış olabilir.
        final stored = await _store.read();
        if (stored != null && stored.accessToken != current.accessToken) {
          if (!stored.needsRefresh(_clock(), _refreshAhead)) {
            _tokens = stored;
            _emitAuthenticated(stored);
            return stored; // başkası yeniledi: ağ çağrısı yok
          }
          current = stored; // en güncel refresh token ile devam
          _tokens = stored;
        }
        return _refreshWith(current);
      });
    } on AuthLockTimeout {
      throw const TokenEndpointException(
        TokenEndpointFailure.unreachable,
        'Oturum yenileme şu an meşgul. Lütfen tekrar deneyin.',
        detail: 'auth_lock_timeout',
      );
    }
  }

  Future<TokenSet?> _refreshWith(TokenSet current) async {
    final epoch = _epoch;
    try {
      final fresh = await _endpoint.refresh(current);
      if (epoch != _epoch) return null; // bu arada logout/login oldu
      await _store.write(fresh);
      _tokens = fresh;
      _emitAuthenticated(fresh);
      return fresh;
    } on TokenEndpointException catch (e) {
      if (epoch == _epoch && e.isInvalidGrant) {
        await _endSession('Oturum süresi doldu. Lütfen tekrar giriş yapın.');
        return null;
      }
      rethrow;
    }
  }

  /// Oturumu sonlandırır (geçersiz refresh): depoyu temizler, mesajla çıkar.
  Future<void> _endSession(String message) async {
    _epoch++;
    _tokens = null;
    await _store.clear();
    _emit(AuthState(status: AuthStatus.unauthenticated, error: message));
  }

  void _fail(String message) {
    _tokens = null;
    _emit(AuthState(status: AuthStatus.error, error: message));
  }

  void _emitAuthenticated(TokenSet t) => _emit(
    AuthState(
      status: AuthStatus.authenticated,
      accessToken: t.accessToken,
      expiresAt: t.expiresAt,
    ),
  );

  void _emit(AuthState next) {
    if (mounted) state = next;
  }
}

// ------------------------------------------------------------- provider'lar

final tokenStoreProvider = Provider<TokenStore>((ref) => SecureTokenStore());

final tokenEndpointProvider = Provider<TokenEndpoint>((ref) {
  final endpoint = HttpTokenEndpoint();
  ref.onDispose(endpoint.close);
  return endpoint;
});

final authBrowserProvider = Provider<AuthBrowser>(
  (ref) => const PlatformAuthBrowser(),
);

/// İzolatlar arası yenileme kilidi: `<appSupport>/auth.lock`. Testlerde
/// `NoAuthLock` ile geçersiz kılınabilir.
final authLockProvider = Provider<AuthLock>(
  (ref) => FileAuthLock.lazy(getApplicationSupportDirectory),
);

final authControllerProvider = StateNotifierProvider<AuthController, AuthState>(
  (ref) {
    return AuthController(
      store: ref.watch(tokenStoreProvider),
      endpoint: ref.watch(tokenEndpointProvider),
      browser: ref.watch(authBrowserProvider),
      lock: ref.watch(authLockProvider),
    );
  },
);

/// Geçerli (gerekirse yenilenmiş) access token. Kimlik durumu değişince
/// yeniden hesaplanır; oturum yoksa `null`.
final accessTokenProvider = FutureProvider.autoDispose<String?>((ref) {
  ref.watch(authControllerProvider.select((s) => s.status));
  return ref.read(authControllerProvider.notifier).validAccessToken();
});

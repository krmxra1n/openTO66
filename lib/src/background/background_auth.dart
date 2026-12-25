/// Arka plan turu için erişim token'ı (spec §4).
///
/// Kurallar:
///  1. Saklı access token'ın süresine en az [minValidity] (2 dk) varsa yenilenmez.
///  2. Yenileme gerekirse dosya kilidi alınır, token yeniden okunur (başkası
///     yenilemiş olabilir), hâlâ gerekiyorsa yenilenir.
///  3. `invalid_grant` → oturum SİLİNMEZ; sonuç [BackgroundAuthStatus.needsLogin].
///
/// GÜVENLİK: Token yalnızca sonuç nesnesinde bellekte taşınır; loglanmaz.
library;

import '../auth/auth_lock.dart';
import '../auth/auth_models.dart';
import '../auth/token_endpoint.dart';
import '../auth/token_store.dart';

enum BackgroundAuthStatus {
  /// Geçerli token var.
  ok,

  /// Saklı oturum yok (çıkış yapılmış / hiç girilmemiş): sessizce atla.
  signedOut,

  /// Refresh reddedildi (`invalid_grant`) ya da süresi dolmuş ve yenilenemez.
  /// Oturum silinmez; kullanıcıya tek seferlik bildirim gösterilir.
  needsLogin,

  /// Geçici hata (ağ / kilit zaman aşımı): bu tur atlanır.
  unavailable,
}

class BackgroundAuthResult {
  const BackgroundAuthResult(this.status, [this.accessToken]);

  final BackgroundAuthStatus status;
  final String? accessToken;

  bool get ok => status == BackgroundAuthStatus.ok;
}

class BackgroundAuth {
  BackgroundAuth({
    required this._store,
    required this._endpoint,
    this._lock = const NoAuthLock(),
    DateTime Function()? clock,
    this.minValidity = const Duration(minutes: 2),
  }) : _clock = clock ?? DateTime.now;

  final TokenStore _store;
  final TokenEndpoint _endpoint;
  final AuthLock _lock;
  final DateTime Function() _clock;
  final Duration minValidity;

  Future<BackgroundAuthResult> acquire() async {
    final stored = await _store.read();
    if (stored == null) {
      return const BackgroundAuthResult(BackgroundAuthStatus.signedOut);
    }
    if (!stored.needsRefresh(_clock(), minValidity)) {
      return BackgroundAuthResult(BackgroundAuthStatus.ok, stored.accessToken);
    }
    if (!stored.hasRefreshToken) {
      return stored.isExpired(_clock())
          ? const BackgroundAuthResult(BackgroundAuthStatus.needsLogin)
          : BackgroundAuthResult(BackgroundAuthStatus.ok, stored.accessToken);
    }
    try {
      return await _lock.synchronized<BackgroundAuthResult>(() async {
        // Kilit sonrası yeniden oku: ön plan yenilemiş olabilir.
        final again = await _store.read();
        if (again == null) {
          return const BackgroundAuthResult(BackgroundAuthStatus.signedOut);
        }
        if (!again.needsRefresh(_clock(), minValidity)) {
          return BackgroundAuthResult(
            BackgroundAuthStatus.ok,
            again.accessToken,
          );
        }
        if (!again.hasRefreshToken) {
          return const BackgroundAuthResult(BackgroundAuthStatus.needsLogin);
        }
        try {
          final TokenSet fresh = await _endpoint.refresh(again);
          await _store.write(fresh);
          return BackgroundAuthResult(
            BackgroundAuthStatus.ok,
            fresh.accessToken,
          );
        } on TokenEndpointException catch (e) {
          if (e.isInvalidGrant) {
            // Oturum SİLİNMEZ (ön plan karar verir).
            return const BackgroundAuthResult(BackgroundAuthStatus.needsLogin);
          }
          return _stillValid(again);
        }
      });
    } on AuthLockTimeout {
      return _stillValid(stored);
    }
  }

  /// Geçici hata: token henüz dolmadıysa onu kullan, aksi hâlde tur atlanır.
  BackgroundAuthResult _stillValid(TokenSet t) => t.isExpired(_clock())
      ? const BackgroundAuthResult(BackgroundAuthStatus.unavailable)
      : BackgroundAuthResult(BackgroundAuthStatus.ok, t.accessToken);
}

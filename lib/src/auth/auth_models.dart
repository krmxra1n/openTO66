/// Kimlik modülü veri modelleri.
library;

import '../core/mask.dart';

/// Kimlik durumu.
enum AuthStatus {
  /// Henüz `restore()` çalışmadı.
  unknown,
  unauthenticated,
  authenticating,
  authenticated,
  error,
}

/// Dışa açılan kimlik durumu (UI/router bunu izler).
class AuthState {
  const AuthState({
    this.status = AuthStatus.unknown,
    this.accessToken,
    this.expiresAt,
    this.error,
  });

  final AuthStatus status;
  final String? accessToken;
  final DateTime? expiresAt;

  /// Kullanıcıya gösterilebilir (Türkçe) hata metni.
  final String? error;

  bool get isAuthenticated => status == AuthStatus.authenticated;

  @override
  String toString() =>
      'AuthState(status: $status, accessToken: ${maskSecret(accessToken)}, '
      'expiresAt: $expiresAt, error: $error)';
}

/// Saklanan/kullanılan token seti.
class TokenSet {
  const TokenSet({
    required this.accessToken,
    this.refreshToken,
    this.expiresAt,
    this.tokenType = 'Bearer',
  });

  factory TokenSet.fromJson(Map<String, dynamic> json) {
    final access = json['accessToken'];
    if (access is! String || access.isEmpty) {
      throw const FormatException('accessToken eksik');
    }
    final refresh = json['refreshToken'];
    final exp = json['expiresAtMs'];
    final type = json['tokenType'];
    return TokenSet(
      accessToken: access,
      refreshToken: refresh is String && refresh.isNotEmpty ? refresh : null,
      expiresAt: exp is int
          ? DateTime.fromMillisecondsSinceEpoch(exp, isUtc: true)
          : null,
      tokenType: type is String && type.isNotEmpty ? type : 'Bearer',
    );
  }

  final String accessToken;
  final String? refreshToken;

  /// `null` = bilinmiyor (JWT `exp` ve `expires_in` yoksa); süresi dolmamış sayılır.
  final DateTime? expiresAt;
  final String tokenType;

  bool get hasRefreshToken => refreshToken != null && refreshToken!.isNotEmpty;

  /// Süre gerçekten dolmuş mu?
  bool isExpired(DateTime now) => expiresAt != null && !expiresAt!.isAfter(now);

  /// Süre dolmasına [ahead] kadar (veya daha az) kaldı mı? (refresh-ahead)
  bool needsRefresh(DateTime now, Duration ahead) =>
      expiresAt != null && !expiresAt!.isAfter(now.add(ahead));

  Map<String, dynamic> toJson() => <String, dynamic>{
    'accessToken': accessToken,
    'refreshToken': refreshToken,
    'expiresAtMs': expiresAt?.millisecondsSinceEpoch,
    'tokenType': tokenType,
  };

  /// Sırlar log'a düşmesin diye maskelenir.
  @override
  String toString() =>
      'TokenSet(accessToken: ${maskSecret(accessToken)}, '
      'refreshToken: ${maskSecret(refreshToken)}, expiresAt: $expiresAt, '
      'tokenType: $tokenType)';
}

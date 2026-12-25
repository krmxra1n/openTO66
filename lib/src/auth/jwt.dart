/// JWT payload çözümleme (imza DOĞRULANMAZ — yalnızca `exp` gibi talepleri
/// okumak içindir). Saf Dart.
library;

import 'dart:convert';

/// JWT'nin payload bölümünü çözer. Geçersiz biçimde `null` döner.
Map<String, dynamic>? decodeJwtPayload(String? token) {
  try {
    final parts = (token ?? '').split('.');
    if (parts.length < 2 || parts[1].isEmpty) return null;
    // base64url dolgusuz gelir; normalize eksik '=' karakterlerini ekler.
    final json = utf8.decode(base64Url.decode(base64Url.normalize(parts[1])));
    final payload = jsonDecode(json);
    return payload is Map<String, dynamic> ? payload : null;
  } catch (_) {
    return null;
  }
}

/// `exp` talebini (saniye) UTC [DateTime]'a çevirir; yoksa/geçersizse `null`.
DateTime? jwtExpiresAt(String? token) {
  final exp = decodeJwtPayload(token)?['exp'];
  if (exp is! num || !exp.isFinite) return null;
  return DateTime.fromMillisecondsSinceEpoch((exp * 1000).round(), isUtc: true);
}

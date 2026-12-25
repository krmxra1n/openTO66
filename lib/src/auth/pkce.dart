/// PKCE (RFC 7636, S256) + state/nonce üretimi. Saf Dart; Flutter'a bağımlı değil.
library;

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../core/app_config.dart';

/// Dolgusuz (padding'siz) base64url kodlama — RFC 7636 §3 / Ek A.
String base64UrlNoPad(List<int> bytes) =>
    base64Url.encode(bytes).replaceAll('=', '');

/// [byteCount] baytlık kriptografik rastgele veriyi base64url metnine çevirir.
///
/// [random] yalnızca testler içindir; üretimde `Random.secure()` kullanılır.
String randomUrlSafe(int byteCount, {Random? random}) {
  final rng = random ?? Random.secure();
  final bytes = List<int>.generate(byteCount, (_) => rng.nextInt(256));
  return base64UrlNoPad(bytes);
}

/// `code_challenge = BASE64URL(SHA256(ASCII(code_verifier)))`.
String codeChallengeS256(String verifier) =>
    base64UrlNoPad(sha256.convert(ascii.encode(verifier)).bytes);

/// Tek bir giriş denemesine ait PKCE + state + nonce değerleri.
class PkceParams {
  const PkceParams({
    required this.verifier,
    required this.challenge,
    required this.state,
    required this.nonce,
  });

  /// Boyutlar: verifier 48 bayt (64 karakter, 43–128
  /// aralığında), state 24 bayt, nonce 24 bayt.
  factory PkceParams.generate({Random? random}) {
    final verifier = randomUrlSafe(48, random: random);
    return PkceParams(
      verifier: verifier,
      challenge: codeChallengeS256(verifier),
      state: randomUrlSafe(24, random: random),
      nonce: randomUrlSafe(24, random: random),
    );
  }

  final String verifier;
  final String challenge;
  final String state;
  final String nonce;

  /// Doğrulayıcı gizli kalmalıdır; log'a düşmesin diye maskelenmiş gösterim.
  @override
  String toString() => 'PkceParams(verifier: ••••, state: ••••, nonce: ••••)';
}

/// Authorize isteği URL'sini kurar (public client, client_secret yok).
Uri buildAuthorizeUri(PkceParams pkce) {
  return Uri.parse(OAuthConfig.authorizeEndpoint).replace(
    queryParameters: <String, String>{
      'client_id': OAuthConfig.clientId,
      'redirect_uri': OAuthConfig.redirectUri,
      'response_type': 'code',
      'scope': OAuthConfig.scope,
      'state': pkce.state,
      'nonce': pkce.nonce,
      'code_challenge': pkce.challenge,
      'code_challenge_method': 'S256',
    },
  );
}

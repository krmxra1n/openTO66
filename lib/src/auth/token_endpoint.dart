/// Token endpoint HTTP çağrıları (authorization_code + refresh_token).
/// Public client: client_secret YOKTUR.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/app_config.dart';
import 'auth_models.dart';
import 'jwt.dart';

enum TokenEndpointFailure {
  /// `invalid_grant`: kod/refresh token geçersiz ya da süresi dolmuş.
  invalidGrant,

  /// Sunucu isteği başka bir nedenle reddetti.
  rejected,

  /// Ağ hatası / zaman aşımı.
  unreachable,

  /// Yanıt beklenen biçimde değil (access_token yok, nonce uyuşmuyor vb.).
  invalidResponse,
}

/// Token endpoint hatası. Mesajlar kullanıcıya gösterilebilir (Türkçe) ve
/// asla token içermez.
class TokenEndpointException implements Exception {
  const TokenEndpointException(this.failure, this.message, {this.detail});

  final TokenEndpointFailure failure;
  final String message;

  /// Sunucunun `error` kodu (ör. `invalid_grant`); sır içermez.
  final String? detail;

  bool get isInvalidGrant => failure == TokenEndpointFailure.invalidGrant;

  /// Oturumun geçersizliğini GÖSTERMEYEN hata: internet yok, zaman aşımı,
  /// sunucu arızası veya araya giren bir ağ sayfası. Oturum korunur.
  bool get isTemporary =>
      failure == TokenEndpointFailure.unreachable ||
      failure == TokenEndpointFailure.invalidResponse ||
      (failure == TokenEndpointFailure.rejected &&
          detail == 'token_request_failed');

  @override
  String toString() => 'TokenEndpointException($failure, $detail)';
}

abstract class TokenEndpoint {
  /// `authorization_code` grant. [expectedNonce] verilirse ve yanıttaki
  /// id_token `nonce` taşıyorsa eşleşmesi zorunludur.
  Future<TokenSet> exchangeCode({
    required String code,
    required String codeVerifier,
    String? expectedNonce,
  });

  /// `refresh_token` grant. Yanıtta yeni refresh token yoksa eskisi korunur.
  Future<TokenSet> refresh(TokenSet current);
}

class HttpTokenEndpoint implements TokenEndpoint {
  HttpTokenEndpoint({
    http.Client? client,
    Uri? endpoint,
    this.timeout = const Duration(seconds: 20),
    DateTime Function()? clock,
  }) : _client = client ?? http.Client(),
       _override = endpoint,
       _clock = clock ?? DateTime.now;

  final http.Client _client;
  final Uri? _override;

  /// API dosyası sonradan eklenebildiği için her istekte okunur.
  Uri get _endpoint => _override ?? Uri.parse(OAuthConfig.tokenEndpoint);
  final Duration timeout;
  final DateTime Function() _clock;

  @override
  Future<TokenSet> exchangeCode({
    required String code,
    required String codeVerifier,
    String? expectedNonce,
  }) async {
    final data = await _post(<String, String>{
      'grant_type': 'authorization_code',
      'client_id': OAuthConfig.clientId,
      'code': code,
      'redirect_uri': OAuthConfig.redirectUri,
      'code_verifier': codeVerifier,
    });
    if (expectedNonce != null) {
      final idToken = data['id_token'];
      final claims = (idToken is String) ? decodeJwtPayload(idToken) : null;
      final nonce = claims?['nonce'];
      if (nonce != null && nonce != expectedNonce) {
        throw const TokenEndpointException(
          TokenEndpointFailure.invalidResponse,
          'Kimlik doğrulama yanıtı geçersiz (nonce uyuşmuyor). '
          'Lütfen girişi yeniden başlatın.',
          detail: 'nonce_mismatch',
        );
      }
    }
    return _toTokenSet(data);
  }

  @override
  Future<TokenSet> refresh(TokenSet current) async {
    final refreshToken = current.refreshToken;
    if (refreshToken == null || refreshToken.isEmpty) {
      throw const TokenEndpointException(
        TokenEndpointFailure.invalidGrant,
        'Yenileme anahtarı bulunmuyor. Lütfen tekrar giriş yapın.',
        detail: 'no_refresh_token',
      );
    }
    final data = await _post(<String, String>{
      'grant_type': 'refresh_token',
      'client_id': OAuthConfig.clientId,
      'refresh_token': refreshToken,
    });
    return _toTokenSet(data, previous: current);
  }

  Future<Map<String, dynamic>> _post(Map<String, String> form) async {
    http.Response response;
    try {
      response = await _client
          .post(
            _endpoint,
            headers: const <String, String>{'Accept': 'application/json'},
            body: form, // Map gövde: application/x-www-form-urlencoded
          )
          .timeout(timeout);
    } on Exception {
      throw const TokenEndpointException(
        TokenEndpointFailure.unreachable,
        'Kimlik servisine ulaşılamadı. Lütfen internet bağlantınızı '
        'kontrol edip tekrar deneyin.',
      );
    }

    Map<String, dynamic>? data;
    try {
      final text = utf8.decode(response.bodyBytes);
      final decoded = text.isEmpty ? null : jsonDecode(text);
      if (decoded is Map<String, dynamic>) data = decoded;
    } on FormatException {
      data = null;
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final error = data?['error'];
      final code = error is String ? error : 'token_request_failed';
      if (code == 'invalid_grant') {
        throw TokenEndpointException(
          TokenEndpointFailure.invalidGrant,
          'Giriş kodu veya yenileme anahtarı geçersiz ya da süresi dolmuş.',
          detail: code,
        );
      }
      throw TokenEndpointException(
        TokenEndpointFailure.rejected,
        'Kimlik servisi girişi reddetti. Lütfen tekrar deneyin.',
        detail: code,
      );
    }

    final access = data?['access_token'];
    if (data == null || access is! String || access.isEmpty) {
      throw const TokenEndpointException(
        TokenEndpointFailure.invalidResponse,
        'Kimlik servisinden beklenen oturum bilgisi alınamadı.',
      );
    }
    return data;
  }

  TokenSet _toTokenSet(Map<String, dynamic> data, {TokenSet? previous}) {
    final access = data['access_token'] as String;
    // Öncelik JWT exp; yoksa expires_in.
    DateTime? expiresAt = jwtExpiresAt(access);
    if (expiresAt == null) {
      final expiresIn = data['expires_in'];
      if (expiresIn is num && expiresIn.isFinite) {
        expiresAt = _clock().add(Duration(seconds: expiresIn.round()));
      }
    }
    final refresh = data['refresh_token'];
    final type = data['token_type'];
    return TokenSet(
      accessToken: access,
      refreshToken: refresh is String && refresh.isNotEmpty
          ? refresh
          : previous?.refreshToken,
      expiresAt: expiresAt,
      tokenType: type is String && type.isNotEmpty
          ? type
          : (previous?.tokenType ?? 'Bearer'),
    );
  }

  void close() => _client.close();
}

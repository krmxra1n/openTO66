/// Kimlik doğrulamalı REST istemcisi (GET/POST).
///
/// Auth modülüne DOĞRUDAN bağımlılık yoktur: token, constructor'a enjekte edilen
/// [AccessTokenProvider] ile alınır (UI dalgası `AuthController.validAccessToken`
/// bağlar). Token/VIN hata mesajlarına ve loglara yazılmaz.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/api_profile.dart';
import '../core/mask.dart';

/// Geçerli (gerekirse yenilenmiş) erişim token'ını döndürür; oturum yoksa null.
typedef AccessTokenProvider = Future<String?> Function();

/// Tüm bulut istemci hatalarının tabanı. Mesaj Türkçe ve hassas veri içermez.
class ApiException implements Exception {
  const ApiException(this.message, {this.statusCode, this.serverMessage});

  final String message;
  final int? statusCode;

  /// Sunucunun hata gövdesinden çıkarılan, TEMİZLENMİŞ (VIN/token/kimlik/uzun
  /// veri maskeli, ≤160 karakter) kısa mesaj. Yalnızca teşhis içindir;
  /// [toString]'e KONMAZ.
  final String? serverMessage;

  @override
  String toString() => 'ApiException($statusCode): $message';
}

/// 401/403 veya token yok → UI yeniden kimlik doğrulamaya yönlendirmeli.
class ApiAuthException extends ApiException {
  const ApiAuthException([
    super.message = 'Oturum geçersiz veya süresi dolmuş. Yeniden giriş yapın.',
    int? statusCode,
    String? serverMessage,
  ]) : super(statusCode: statusCode, serverMessage: serverMessage);
}

/// Zaman aşımı / bağlantı hatası.
class ApiNetworkException extends ApiException {
  const ApiNetworkException(super.message);
}

/// 2xx/beklenen dışı HTTP durumu.
class ApiHttpException extends ApiException {
  const ApiHttpException(
    super.message, {
    super.statusCode,
    super.serverMessage,
  });
}

/// Yanıt JSON olarak çözümlenemedi.
class ApiFormatException extends ApiException {
  const ApiFormatException([
    super.message = 'Sunucudan beklenmeyen bir yanıt geldi.',
  ]);
}

class ApiClient {
  ApiClient({
    required this._tokenProvider,
    http.Client? httpClient,
    this.timeout = const Duration(seconds: 20),
    this.userAgent = 'opento66/0.1 (own-vehicle)',
  }) : _http = httpClient ?? http.Client();

  final AccessTokenProvider _tokenProvider;
  final http.Client _http;
  final Duration timeout;

  final String userAgent;

  /// GET → çözümlenmiş JSON. 204/boş gövde → null. [emptyStatuses] içindeki
  /// durumlar (örn. 404) hata değil "kayıt yok" sayılır → null.
  Future<Object?> getJson(
    String base,
    String path, {
    Map<String, String>? query,
    Set<int> emptyStatuses = const {},
  }) {
    return _send('GET', base, path, query: query, emptyStatuses: emptyStatuses);
  }

  /// POST (JSON gövde) → çözümlenmiş JSON; 204/boş gövde → null.
  Future<Object?> postJson(
    String base,
    String path, {
    required Object body,
    Map<String, String>? query,
  }) {
    return _send('POST', base, path, query: query, body: body);
  }

  Uri _uri(String base, String path, Map<String, String>? query) {
    final b = Uri.parse(base);
    return b.replace(
      path: path,
      queryParameters: (query == null || query.isEmpty) ? null : query,
    );
  }

  Future<Object?> _send(
    String method,
    String base,
    String path, {
    Map<String, String>? query,
    Object? body,
    Set<int> emptyStatuses = const {},
  }) async {
    final token = await _tokenProvider();
    if (token == null || token.isEmpty) {
      throw const ApiAuthException('Oturum bulunamadı. Giriş yapın.');
    }
    final headers = <String, String>{
      'Authorization': 'Bearer $token',
      'Accept': 'application/json',
      'Accept-Language': 'tr',
      ...?ApiProfile.active?.headers,
      'User-Agent': userAgent,
      if (body != null) 'Content-Type': 'application/json',
    };
    final uri = _uri(base, path, query);

    http.Response response;
    try {
      final future = method == 'POST'
          ? _http.post(uri, headers: headers, body: jsonEncode(body))
          : _http.get(uri, headers: headers);
      response = await future.timeout(timeout);
    } on TimeoutException {
      throw const ApiNetworkException('Servis zaman aşımına uğradı.');
    } on http.ClientException {
      throw const ApiNetworkException('Servise ulaşılamadı.');
    } on Exception {
      // SocketException / TLS vb.; ayrıntı (URL/VIN içerebilir) taşınmaz.
      throw const ApiNetworkException('Servise ulaşılamadı.');
    }

    final status = response.statusCode;
    if (status == 401 || status == 403) {
      throw ApiAuthException(
        'Araç servisi bu oturumu reddetti. Yeniden giriş yapın.',
        status,
        _serverMessage(response, token),
      );
    }
    if (emptyStatuses.contains(status) || status == 204) return null;
    if (status < 200 || status >= 300) {
      throw ApiHttpException(
        'Servis hatası (HTTP $status).',
        statusCode: status,
        serverMessage: _serverMessage(response, token),
      );
    }
    final text = utf8.decode(response.bodyBytes, allowMalformed: true).trim();
    if (text.isEmpty) return null;
    try {
      return jsonDecode(text);
    } on FormatException {
      throw const ApiFormatException();
    }
  }

  static const _messageKeys = <String>[
    'message',
    'Message',
    'detail',
    'error_description',
    'errorMessage',
    'error',
    'title',
    'description',
  ];

  /// Hata gövdesinden kısa, TEMİZLENMİŞ bir mesaj çıkarır (yoksa null).
  /// JSON ise bilinen mesaj alanları (+ varsa `code`/`errorCode`) kullanılır,
  /// değilse ham metin (HTML etiketleri atılarak). Token/VIN/uzun veri maskelenir.
  String? _serverMessage(http.Response response, String token) {
    final text = utf8.decode(response.bodyBytes, allowMalformed: true).trim();
    if (text.isEmpty) return null;
    String picked;
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map) {
        String? msg;
        for (final k in _messageKeys) {
          final v = decoded[k];
          if (v is String && v.trim().isNotEmpty) {
            msg = v;
            break;
          }
        }
        final code = decoded['errorCode'] ?? decoded['code'];
        final body = msg ?? jsonEncode(decoded);
        picked = (code is String || code is num) ? '[$code] $body' : body;
      } else if (decoded is String) {
        picked = decoded;
      } else {
        picked = text;
      }
    } on FormatException {
      picked = text;
    }
    if (picked.startsWith('<')) {
      picked = picked.replaceAll(RegExp(r'<[^>]*>'), ' ');
    }
    final clean = sanitizeServerText(picked, secrets: <String>[token]);
    return clean.isEmpty ? null : clean;
  }

  /// Alttaki HTTP istemcisini kapatır.
  void close() => _http.close();
}

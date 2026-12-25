/// SAF DART harita bağlantısı çözümleyici.
///
/// Desteklenen sağlayıcılar: Google (maps.app.goo.gl dahil), Apple, Yandex, HERE.
/// Koordinat + yer adı çıkarır. Ağ erişimi YALNIZCA kısa bağlantı çözümünde
/// ([resolveShortMapUrl]) ve yalnızca güvenli sağlayıcı alanlarına yönlenir.
library;

import 'dart:async';

import 'package:http/http.dart' as http;

import 'models.dart' show RouteAddress, cleanText;
import 'place_hint.dart';

/// Rota paylaşımı / harita bağlantısı hatası. Kodlar: URL_TOO_LONG, INVALID_URL,
/// UNSUPPORTED_URL, UNSAFE_REDIRECT, MAP_RESOLVE_FAILED, SHORT_URL_UNRESOLVED,
/// START_REQUIRED, DESTINATION_REQUIRED, FLAG_DISABLED.
class RouteShareException implements Exception {
  const RouteShareException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'RouteShareException($code): $message';
}

enum MapProvider { google, apple, yandex, here }

/// Harita bağlantısından çıkarılan hedef.
class MapDestination {
  const MapDestination({
    required this.provider,
    required this.sourceUrl,
    this.resolvedUrl,
    this.name,
    this.latitude,
    this.longitude,
    this.hint,
    this.address = RouteAddress.empty,
    this.certain = true,
  });

  final MapProvider provider;
  final String sourceUrl;

  /// Kısa bağlantı çözüldüyse nihai URL.
  final String? resolvedUrl;
  final String? name;
  final double? latitude;
  final double? longitude;

  /// Bağlantıdaki yer kimliğinin yaklaşık konumu (yalnızca doğrulama için).
  final GeoPoint? hint;
  final RouteAddress address;

  /// Konum bağlantının kendisinden geldi veya yer kimliğiyle doğrulandı.
  /// Değilse kullanıcı görmeden gönderilmez.
  final bool certain;

  bool get hasCoordinates => latitude != null && longitude != null;

  /// Adı bulunan yere konum ekler.
  MapDestination located(
    GeoPoint point, {
    required RouteAddress address,
    required bool certain,
  }) => MapDestination(
    provider: provider,
    sourceUrl: sourceUrl,
    resolvedUrl: resolvedUrl,
    name: name,
    latitude: point.lat,
    longitude: point.lng,
    hint: hint,
    address: address,
    certain: certain,
  );
}

class MapUrlParser {
  MapUrlParser._();

  static const int maxUrlLength = 2048;
  static const Set<String> shortHosts = {'maps.app.goo.gl', 'goo.gl'};

  static final RegExp _url = RegExp(r'https?://\S+', caseSensitive: false);

  /// Paylaşılan metindeki ilk desteklenen harita bağlantısı ve (varsa) üstteki
  /// yer adı. Harita uygulamaları "Yer adı\nadres\nbağlantı" biçiminde paylaşır.
  static ({String url, String? title})? extractLink(String text) {
    for (final m in _url.allMatches(text)) {
      final url = m.group(0)!.replaceFirst(RegExp(r'[)\]>.,;!"]+$'), '');
      final host = Uri.tryParse(url)?.host ?? '';
      if (providerForHost(host) == null) continue;
      final title = text
          .substring(0, m.start)
          .split('\n')
          .map(cleanText)
          .firstWhere((l) => l.isNotEmpty, orElse: () => '');
      return (url: url, title: title.isEmpty ? null : title);
    }
    return null;
  }

  static bool isShortHost(String host) =>
      shortHosts.contains(host.toLowerCase());

  static bool isGoogleHost(String host) =>
      host == 'google.com' ||
      host.endsWith('.google.com') ||
      host == 'google.com.tr' ||
      host.endsWith('.google.com.tr') ||
      RegExp(r'^google\.co\.[a-z]{2,3}$').hasMatch(host) ||
      RegExp(r'\.google\.co\.[a-z]{2,3}$').hasMatch(host);

  static MapProvider? providerForHost(String host) {
    final h = host.toLowerCase();
    if (shortHosts.contains(h)) return MapProvider.google;
    if (isGoogleHost(h)) return MapProvider.google;
    if (h == 'maps.apple.com') return MapProvider.apple;
    if (h == 'share.here.com') return MapProvider.here;
    if (h == 'yandex.com.tr' ||
        h.endsWith('.yandex.com.tr') ||
        h == 'yandex.com' ||
        h.endsWith('.yandex.com') ||
        h == 'yandex.ru' ||
        h.endsWith('.yandex.ru')) {
      return MapProvider.yandex;
    }
    return null;
  }

  /// Girdiyi doğrular; URL + sağlayıcı döndürür.
  static ({Uri url, MapProvider provider}) assertAllowed(String input) {
    if (input.length > maxUrlLength) {
      throw const RouteShareException(
        'URL_TOO_LONG',
        'Harita bağlantısı çok uzun.',
      );
    }
    final uri = Uri.tryParse(input.trim());
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw const RouteShareException(
        'INVALID_URL',
        'Geçerli bir Google Maps bağlantısı girin.',
      );
    }
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'https' && scheme != 'http') {
      throw const RouteShareException(
        'UNSUPPORTED_URL',
        'Yalnızca HTTP(S) harita bağlantıları destekleniyor.',
      );
    }
    final provider = providerForHost(uri.host);
    if (provider == null) {
      throw const RouteShareException(
        'UNSUPPORTED_URL',
        'Bu harita sağlayıcısı desteklenmiyor. Google Maps bağlantısı kullanın.',
      );
    }
    return (url: uri, provider: provider);
  }

  /// Kısa bağlantı mı (önce [resolveShortMapUrl] ile çözülmeli)?
  static bool isShortUrl(String input) {
    final uri = Uri.tryParse(input.trim());
    return uri != null && uri.host.isNotEmpty && isShortHost(uri.host);
  }

  /// Uzun (kısa olmayan) bağlantıyı çözümler. Kısa bağlantıda
  /// `SHORT_URL_UNRESOLVED` fırlatır — `RouteService.preview` önce çözer.
  static MapDestination parse(String input) {
    final allowed = assertAllowed(input);
    if (isShortHost(allowed.url.host)) {
      throw const RouteShareException(
        'SHORT_URL_UNRESOLVED',
        'Kısa harita bağlantısı önce çözülmeli.',
      );
    }
    return parseUri(allowed.url, sourceUrl: allowed.url.toString());
  }

  /// Nihai (kısa olmayan) bir URL'den hedef çıkarır.
  static MapDestination parseUri(
    Uri finalUrl, {
    required String sourceUrl,
    String? resolvedUrl,
  }) {
    final provider = providerForHost(finalUrl.host);
    if (provider == null) {
      throw const RouteShareException(
        'UNSUPPORTED_URL',
        'Harita bağlantısı desteklenen bir sağlayıcıya çözülemedi.',
      );
    }
    final coords = _coordinates(finalUrl, provider);
    final name = _name(finalUrl, provider);
    return MapDestination(
      provider: provider,
      sourceUrl: sourceUrl,
      resolvedUrl: resolvedUrl,
      name: name ?? (coords != null ? 'Harita hedefi' : null),
      latitude: coords?.lat,
      longitude: coords?.lng,
      hint: provider == MapProvider.google
          ? placeHintFromUrl(finalUrl.toString())
          : null,
    );
  }

  // -------------------------------------------------------------------------
  // İç yardımcılar
  // -------------------------------------------------------------------------

  static String _decodePart(String value) {
    final plain = value.replaceAll('+', ' ');
    try {
      return Uri.decodeComponent(plain);
    } on FormatException {
      return plain;
    } on ArgumentError {
      return plain;
    }
  }

  /// URLSearchParams.get benzeri: ilk değer kazanır, `+` → boşluk.
  static Map<String, String> _query(Uri uri) {
    final out = <String, String>{};
    final q = uri.query;
    if (q.isEmpty) return out;
    for (final part in q.split('&')) {
      if (part.isEmpty) continue;
      final i = part.indexOf('=');
      final key = _decodePart(i < 0 ? part : part.substring(0, i));
      final val = i < 0 ? '' : _decodePart(part.substring(i + 1));
      out.putIfAbsent(key, () => val);
    }
    return out;
  }

  static final RegExp _pairRe = RegExp(
    r'^(-?\d{1,2}(?:\.\d+)?)\s*,\s*(-?\d{1,3}(?:\.\d+)?)$',
  );
  static final RegExp _rawPairRe = RegExp(
    r'^(-?\d{1,3}(?:\.\d+)?)\s*,\s*(-?\d{1,3}(?:\.\d+)?)$',
  );

  static ({double lat, double lng})? _validated(double? a, double? b) {
    if (a == null || b == null || !a.isFinite || !b.isFinite) return null;
    if (a < -90 || a > 90 || b < -180 || b > 180) return null;
    return (lat: a, lng: b);
  }

  /// "lat,lng" (opsiyonel `loc:` öneki) → koordinat; geçersizse null.
  static ({double lat, double lng})? _pair(String value) {
    final text = _decodePart(value)
        .replaceFirst(RegExp(r'^loc:', caseSensitive: false), '')
        .trim();
    final m = _pairRe.firstMatch(text);
    if (m == null) return null;
    return _validated(
      double.tryParse(m.group(1)!),
      double.tryParse(m.group(2)!),
    );
  }

  /// Yandex `ll` = "boylam,enlem" → (enlem, boylam). Node'dan farkı: ters çevirme
  /// aralık denetiminden ÖNCE yapılır (boylam ≥ 100 için de çalışır).
  static ({double lat, double lng})? _yandexPair(String value) {
    final text = _decodePart(value).trim();
    final m = _rawPairRe.firstMatch(text);
    if (m == null) return null;
    return _validated(
      double.tryParse(m.group(2)!),
      double.tryParse(m.group(1)!),
    );
  }

  static ({double lat, double lng})? _firstPair(
    Map<String, String> params,
    List<String> keys,
  ) {
    for (final k in keys) {
      final p = _pair(params[k] ?? '');
      if (p != null) return p;
    }
    return null;
  }

  static ({double lat, double lng})? _coordinates(
    Uri url,
    MapProvider provider,
  ) {
    final path = _decodePart(url.path);
    final params = _query(url);

    switch (provider) {
      case MapProvider.google:
        final at =
            RegExp(r'@(-?\d{1,2}(?:\.\d+)?),(-?\d{1,3}(?:\.\d+)?)')
                .firstMatch(path) ??
            RegExp(r'@(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)').firstMatch(path);
        final dataText = '$path&${params['data'] ?? ''}';
        final d3 = RegExp(r'!3d(-?\d+(?:\.\d+)?)').firstMatch(dataText);
        final d4 = RegExp(r'!4d(-?\d+(?:\.\d+)?)').firstMatch(dataText);
        if (d3 != null && d4 != null) {
          final lat = double.tryParse(d3.group(1)!);
          final lng = double.tryParse(d4.group(1)!);
          if (lat != null && lng != null && lat.isFinite && lng.isFinite) {
            return (lat: lat, lng: lng);
          }
        }
        if (at != null) {
          final lat = double.tryParse(at.group(1)!);
          final lng = double.tryParse(at.group(2)!);
          if (lat != null && lng != null && lat.isFinite && lng.isFinite) {
            return (lat: lat, lng: lng);
          }
        }
        // İğneyle seçilen nokta: /maps/search/41.01,+29.02
        final search = RegExp(r'/(?:search|place)/([^/@]+)').firstMatch(path);
        final typed = search == null ? null : _pair(search.group(1)!);
        return typed ??
            _firstPair(params, const [
              'query',
              'q',
              'll',
              'sll',
              'center',
              'destination',
              'daddr',
            ]);
      case MapProvider.apple:
        return _firstPair(params, const [
          'll',
          'q',
          'daddr',
          'address',
          'saddr',
        ]);
      case MapProvider.yandex:
        return _yandexPair(params['ll'] ?? '');
      case MapProvider.here:
        return _firstPair(params, const ['l', 'map', 'q']);
    }
  }

  /// İlk anahtar için boş olmayan ve koordinat olmayan değeri ad olarak döndürür.
  static String? _nameFrom(
    Map<String, String> params,
    List<String> keys, {
    bool skipCoordinates = true,
  }) {
    for (final k in keys) {
      final value = cleanText(params[k] ?? '');
      if (value.isEmpty) continue;
      if (skipCoordinates && _pair(value) != null) continue;
      return cleanText(_decodePart(value));
    }
    return null;
  }

  static String? _name(Uri url, MapProvider provider) {
    final path = _decodePart(url.path);
    final params = _query(url);

    switch (provider) {
      case MapProvider.google:
        final place = RegExp(r'/place/([^/@]+)').firstMatch(path);
        if (place != null) {
          final name = cleanText(_decodePart(place.group(1)!));
          if (name.isNotEmpty && _pair(name) == null) return name;
        }
        return _nameFrom(params, const [
          'query',
          'q',
          'address',
          'destination',
        ]);
      case MapProvider.apple:
        return _nameFrom(params, const ['q', 'address', 'daddr']);
      case MapProvider.yandex:
        return _nameFrom(params, const ['text', 'q'], skipCoordinates: false);
      case MapProvider.here:
        return _nameFrom(params, const ['name', 'q', 'title']);
    }
  }
}

/// Kısa Google bağlantısını (maps.app.goo.gl / goo.gl) yönlendirmeleri elle
/// izleyerek çözer. Yalnızca Google/kısa alan adlarına ve desteklenen
/// sağlayıcılara yönlenmeye izin verilir (aksi halde UNSAFE_REDIRECT).
Future<Uri> resolveShortMapUrl(
  Uri input, {
  required http.Client client,
  Duration timeout = const Duration(seconds: 12),
  int maxRedirects = 5,
}) async {
  var current = input;
  if (!MapUrlParser.isShortHost(current.host)) return current;

  for (var step = 0; step < maxRedirects; step++) {
    final host = current.host.toLowerCase();
    if (!MapUrlParser.isGoogleHost(host) && !MapUrlParser.isShortHost(host)) {
      throw const RouteShareException(
        'UNSAFE_REDIRECT',
        'Harita bağlantısı beklenmeyen bir adrese yönleniyor.',
      );
    }
    http.StreamedResponse response;
    try {
      final request = http.Request('GET', current)
        ..followRedirects = false
        ..headers['User-Agent'] = 'opento66/0.1 (route preview)';
      response = await client.send(request).timeout(timeout);
      // Gövdeyi okumadan bırak (yalnızca başlık gerekli).
      unawaited(response.stream.drain<void>().catchError((Object _) {}));
    } catch (_) {
      throw const RouteShareException(
        'MAP_RESOLVE_FAILED',
        'Kısa harita bağlantısı çözülemedi.',
      );
    }
    final location = response.headers['location'];
    if (location == null || location.isEmpty) {
      if (!MapUrlParser.isShortHost(host) &&
          MapUrlParser.providerForHost(host) != null) {
        return current;
      }
      throw const RouteShareException(
        'MAP_RESOLVE_FAILED',
        'Kısa harita bağlantısı hedef adrese çözülemedi.',
      );
    }
    final next = current.resolve(location);
    final scheme = next.scheme.toLowerCase();
    if (scheme != 'https' && scheme != 'http') {
      throw const RouteShareException(
        'UNSAFE_REDIRECT',
        'Harita bağlantısı geçersiz bir protokole yönleniyor.',
      );
    }
    if (MapUrlParser.providerForHost(next.host) == null) {
      throw const RouteShareException(
        'UNSAFE_REDIRECT',
        'Harita bağlantısı desteklenmeyen bir adrese yönleniyor.',
      );
    }
    current = next;
    if (!MapUrlParser.isShortHost(current.host)) return current;
  }
  throw const RouteShareException(
    'MAP_RESOLVE_FAILED',
    'Çok fazla yönlendirme nedeniyle harita bağlantısı çözülemedi.',
  );
}

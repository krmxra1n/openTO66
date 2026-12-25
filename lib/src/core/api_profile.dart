/// API dosyası: sunucu adresleri, yollar ve giriş ayarları.
///
/// Kaynak kodda hiçbir sunucu bilgisi yoktur. Kullanıcı Ayarlar > API'den bir
/// JSON dosyası ekler; değerler [ApiProfile.active] üzerinden okunur. Biçim:
/// docs/API-DOSYASI.md.
///
/// GÜVENLİK: Dosya, giriş sayfasını ve oturum anahtarının gideceği sunucuyu
/// belirler. Yalnızca `https` kabul edilir ve arayüz eklemeden önce adresleri
/// gösterip onay ister. Hata mesajlarına dosya içeriği yazılmaz.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Dosya okunamadı veya kurallara uymuyor; [message] kullanıcıya gösterilir.
class ApiProfileFormatException implements Exception {
  const ApiProfileFormatException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// API dosyası eklenmeden sunucuya erişilmek istendi.
class ApiProfileMissingException implements Exception {
  const ApiProfileMissingException();

  @override
  String toString() => 'API dosyası eklenmedi.';
}

/// Eklenen API dosyası bu özelliğin adresini içermiyor.
class ApiFeatureMissingException implements Exception {
  const ApiFeatureMissingException();

  static const String message =
      'API dosyanız bu özelliği içermiyor. Ayarlar > API sayfasından güncel '
      'dosyayı ekleyin.';

  @override
  String toString() => message;
}

/// Dosyadaki `paths` anahtarları.
enum ApiPath {
  otaUpdate,
  vehicleList,
  vehicleInfo,
  configuration,
  navVehicles,
  route,
  driveBase,
  driveWeekly(segment: true),
  driveMonthly(segment: true),
  driveAnnual(segment: true),
  driveJourneys(segment: true),
  navJourneys,
  climateStatus,
  climateCommand,
  certificateList,
  certificateGet,
  certificateCreate,
  certificateDelete,
  ownerClaim,
  phoneRelation,
  driveInsights(segment: true, optional: true),
  serviceCards(optional: true),
  supportTickets(optional: true);

  const ApiPath({this.segment = false, this.optional = false});

  /// Sonradan eklenen özellikler: eski API dosyaları bu yolları içermez.
  /// Dosya yine geçerlidir, yalnızca o özellik kullanılamaz.
  final bool optional;

  /// `driveBase` altına eklenen tek yol parçası (`/` içermez).
  final bool segment;
}

/// Aracın Bluetooth adı ve GATT kimlikleri (`bluetooth` bölümü).
@immutable
class ApiBluetooth {
  const ApiBluetooth({
    required this.namePrefix,
    required this.service,
    required this.command,
    required this.status,
  });

  final String namePrefix;
  final String service;
  final String command;
  final String status;
}

@immutable
class ApiProfile {
  const ApiProfile._({
    required this.name,
    required this.authorizeEndpoint,
    required this.tokenEndpoint,
    required this.clientId,
    required this.redirectUri,
    required this.callbackScheme,
    required this.scope,
    required this.vehicleHost,
    required this.navigationHost,
    required this.supportHost,
    required this.bluetooth,
    required this.grpcHost,
    required this.grpcPort,
    required this.headers,
    required this.suvCode,
    required this.sedanCode,
    required this.routeSource,
    required this.routeOwnerField,
    required this._paths,
    required this.source,
  });

  static const String format = 'opento66-api';
  static const int version = 1;

  /// Bundan büyük dosya okunmaz.
  static const int maxBytes = 64 * 1024;

  /// Bu izolatta kullanılan profil; `null` → API dosyası eklenmedi.
  static ApiProfile? active;

  static ApiProfile get require =>
      active ?? (throw const ApiProfileMissingException());

  final String name;
  final String authorizeEndpoint;
  final String tokenEndpoint;
  final String clientId;
  final String redirectUri;
  final String callbackScheme;
  final String scope;
  final String vehicleHost;
  final String navigationHost;

  /// Destek kayıtları sunucusu; eski API dosyalarında yoktur.
  final String? supportHost;

  /// Eski API dosyalarında yoktur; yoksa dijital anahtar kullanılamaz.
  final ApiBluetooth? bluetooth;
  final String grpcHost;
  final int grpcPort;

  /// Her REST isteğine eklenen `x-…` başlıkları.
  final Map<String, String> headers;

  /// Sunucunun gönderdiği model kodları.
  final String suvCode;
  final String sedanCode;

  /// Rota gönderirken beklenen sabit kaynak değeri.
  final String routeSource;

  /// Rota yanıtında hesap kimliğini taşıyan alan.
  final String routeOwnerField;
  final Map<ApiPath, String> _paths;

  /// Saklanan sade JSON (karşılaştırma ve kayıt için).
  final String source;

  String path(ApiPath p) =>
      _paths[p] ?? (throw const ApiFeatureMissingException());

  ApiBluetooth get requireBluetooth =>
      bluetooth ?? (throw const ApiFeatureMissingException());

  String get requireSupportHost =>
      supportHost ?? (throw const ApiFeatureMissingException());

  /// Oturum anahtarının gidebileceği bütün sunucular.
  Set<String> get serverHosts => {
    Uri.parse(tokenEndpoint).host,
    Uri.parse(vehicleHost).host,
    Uri.parse(navigationHost).host,
    grpcHost,
    if (supportHost case final h?) Uri.parse(h).host,
  };

  String get loginHost => Uri.parse(authorizeEndpoint).host;

  static ApiProfile fromBytes(Uint8List bytes) {
    if (bytes.length > maxBytes) {
      throw const ApiProfileFormatException('Bu dosya bir API dosyası değil.');
    }
    final String text;
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      throw const ApiProfileFormatException('Bu dosya bir API dosyası değil.');
    }
    return parse(text);
  }

  static ApiProfile parse(String text) {
    Object? json;
    try {
      // Windows'ta kaydedilen dosyanın başındaki işaret atlanır.
      json = jsonDecode(text.startsWith('\uFEFF') ? text.substring(1) : text);
    } on FormatException {
      throw const ApiProfileFormatException('Bu dosya bir API dosyası değil.');
    }
    if (json is! Map || json['format'] != format) {
      throw const ApiProfileFormatException('Bu dosya bir API dosyası değil.');
    }
    if (json['version'] != version) {
      throw const ApiProfileFormatException(
        'Bu API dosyası uygulamanın bu sürümüyle uyumlu değil.',
      );
    }
    final auth = _Section(json, 'auth');
    final hosts = _Section(json, 'hosts');
    final paths = _Section(json, 'paths');
    final models = _Section(json, 'models');
    final route = _Section(json, 'route');

    final ble = json.containsKey('bluetooth')
        ? _Section(json, 'bluetooth')
        : null;

    final redirect = auth.text('redirectUri');
    final scheme = auth.text('callbackScheme');
    if (Uri.tryParse(redirect)?.scheme != scheme) auth.fail('callbackScheme');

    return ApiProfile._(
      name: _Section(json, null).text('name'),
      authorizeEndpoint: auth.url('authorizeEndpoint'),
      tokenEndpoint: auth.url('tokenEndpoint'),
      clientId: auth.text('clientId'),
      redirectUri: redirect,
      callbackScheme: scheme,
      scope: auth.text('scope'),
      vehicleHost: hosts.origin('vehicle'),
      navigationHost: hosts.origin('navigation'),
      supportHost: hosts.has('support') || paths.has('supportTickets')
          ? hosts.origin('support')
          : null,
      bluetooth: ble == null
          ? null
          : ApiBluetooth(
              namePrefix: ble.text('namePrefix'),
              service: ble.uuid('service'),
              command: ble.uuid('command'),
              status: ble.uuid('status'),
            ),
      grpcHost: hosts.hostName('climate'),
      grpcPort: hosts.port('climatePort'),
      headers: _headers(json['headers']),
      suvCode: models.text('suv').toUpperCase(),
      sedanCode: models.text('sedan').toUpperCase(),
      routeSource: route.text('source'),
      routeOwnerField: route.text('ownerField'),
      paths: {
        for (final p in ApiPath.values)
          if (!p.optional || paths.has(p.name))
            p: p.segment ? paths.segment(p.name) : paths.path(p.name),
      },
      source: jsonEncode(json),
    );
  }

  static Map<String, String> _headers(Object? raw) {
    if (raw == null) return const {};
    if (raw is! Map) throw _bad('headers');
    final out = <String, String>{};
    for (final e in raw.entries) {
      final name = e.key, value = e.value;
      // Authorization gibi başlıklar dosyadan değiştirilemez.
      if (name is! String ||
          value is! String ||
          !RegExp(r'^x-[a-z0-9-]+$').hasMatch(name) ||
          !RegExp(r'^[\x20-\x7e]{1,200}$').hasMatch(value)) {
        throw _bad('headers');
      }
      out[name] = value;
    }
    return Map.unmodifiable(out);
  }

  static ApiProfileFormatException _bad(String field) =>
      ApiProfileFormatException('API dosyasında "$field" eksik veya hatalı.');
}

class _Section {
  _Section(Map<dynamic, dynamic> root, this.name)
    : _map = name == null
          ? root
          : root[name] is Map
          ? root[name] as Map
          : throw ApiProfile._bad(name);

  final String? name;
  final Map<dynamic, dynamic> _map;

  bool has(String key) => _map.containsKey(key);

  Never fail(String key) =>
      throw ApiProfile._bad(name == null ? key : '$name.$key');

  String text(String key) {
    final v = _map[key];
    if (v is! String || v.trim().isEmpty || v.length > 500) fail(key);
    if (v.contains(RegExp(r'[\x00-\x1f]'))) fail(key);
    return v.trim();
  }

  Uri _https(String key) {
    final u = Uri.tryParse(text(key));
    if (u == null ||
        u.scheme != 'https' ||
        !_isHost(u.host) ||
        u.userInfo.isNotEmpty ||
        u.hasFragment ||
        u.hasQuery) {
      fail(key);
    }
    return u;
  }

  String url(String key) => _https(key).toString();

  String origin(String key) {
    final u = _https(key);
    if (u.path.isNotEmpty && u.path != '/') fail(key);
    return u.origin;
  }

  String hostName(String key) {
    final v = text(key);
    if (!_isHost(v)) fail(key);
    return v;
  }

  String uuid(String key) {
    final v = text(key).toLowerCase();
    if (!RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$').hasMatch(v)) {
      fail(key);
    }
    return v;
  }

  int port(String key) {
    final v = _map[key];
    if (v is! int || v < 1 || v > 65535) fail(key);
    return v;
  }

  String path(String key) {
    final v = text(key);
    if (!RegExp(r'^(/[A-Za-z0-9._~-]+)+$').hasMatch(v) || v.contains('..')) {
      fail(key);
    }
    return v;
  }

  String segment(String key) {
    final v = text(key);
    if (!RegExp(r'^[A-Za-z0-9_~-]+$').hasMatch(v)) fail(key);
    return v;
  }

  static bool _isHost(String v) =>
      RegExp(r'^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z][a-z0-9-]*[a-z0-9]$')
          .hasMatch(v);
}

/// Eklenen dosyayı telefonda saklar. İçinde kişisel veri veya parola yoktur.
class ApiProfileStore {
  const ApiProfileStore(this._prefs);

  static const String key = 'api.profile.v1';

  final SharedPreferences? _prefs;

  /// Bozuk veya eski biçimli kayıt yok sayılır.
  ApiProfile? load() {
    final raw = _prefs?.getString(key);
    if (raw == null) return null;
    try {
      return ApiProfile.parse(raw);
    } on ApiProfileFormatException {
      return null;
    }
  }

  Future<void> save(ApiProfile profile) async =>
      _prefs?.setString(key, profile.source);

  Future<void> clear() async => _prefs?.remove(key);
}

// API dosyası: biçim, güvenlik sınırları, saklama ve repoda adres bulunmaması.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/core/api_profile.dart';
import 'package:opento66/src/core/app_config.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _json() =>
    jsonDecode(File('docs/api-ornek.json').readAsStringSync())
        as Map<String, dynamic>;

String _with(void Function(Map<String, dynamic> j) change) {
  final j = _json();
  change(j);
  return jsonEncode(j);
}

Matcher _rejects(String field) => throwsA(
  isA<ApiProfileFormatException>().having(
    (e) => e.message,
    'message',
    contains(field),
  ),
);

/// Sonradan eklenen, eski API dosyalarında bulunmayan yollar.
final _optional = {
  for (final p in ApiPath.values)
    if (p.optional) p.name,
};

/// Bu özelliklerden önce hazırlanmış API dosyası.
String _older() => _with((j) {
  (j['paths'] as Map).removeWhere((k, _) => _optional.contains(k));
  (j['hosts'] as Map).remove('support');
  j.remove('bluetooth');
});

void main() {
  test('örnek dosya okunur; bütün değerler servis sabitlerine akar', () {
    final p = ApiProfile.parse(jsonEncode(_json()));
    expect(p.loginHost, 'login.example.com');
    expect(p.serverHosts, {
      'login.example.com',
      'vehicle.example.com',
      'navigation.example.com',
      'climate.example.com',
      'support.example.com',
    });
    expect(p.headers, {'x-app-build-number': '1'});
    expect(ApiHosts.vehicle, 'https://vehicle.example.com');
    expect(ApiHosts.climatePort, 443);
    expect(OAuthConfig.clientId, 'example-client');
    for (final path in ApiPath.values) {
      expect(p.path(path), isNotEmpty);
    }
  });

  test('Windows Not Defteri işareti (BOM) sorun olmaz', () {
    final bytes = Uint8List.fromList([
      0xEF, 0xBB, 0xBF, //
      ...utf8.encode(jsonEncode(_json())),
    ]);
    expect(ApiProfile.fromBytes(bytes).name, 'Örnek araç bulutu');
  });

  test('ilgisiz, bozuk veya çok büyük dosya reddedilir', () {
    for (final s in ['', 'merhaba', '[]', '{}', '{"format":"baska"}']) {
      expect(() => ApiProfile.parse(s), _rejects('API dosyası değil'));
    }
    expect(
      () => ApiProfile.fromBytes(Uint8List(ApiProfile.maxBytes + 1)),
      _rejects('API dosyası değil'),
    );
    expect(
      () => ApiProfile.fromBytes(Uint8List.fromList([0xff, 0xfe, 0x00])),
      _rejects('API dosyası değil'),
    );
    expect(
      () => ApiProfile.parse(_with((j) => j['version'] = 2)),
      _rejects('uyumlu değil'),
    );
  });

  test('yalnızca temiz https adresleri kabul edilir', () {
    for (final bad in [
      'http://login.example.com/token',
      'https://user:pass@login.example.com/token',
      'https://login.example.com/token?a=b',
      'https://login.example.com/token#x',
      'https://xn--/token',
      'https:///token',
      'login.example.com',
      '',
    ]) {
      expect(
        () => ApiProfile.parse(_with((j) => j['auth']['tokenEndpoint'] = bad)),
        _rejects('auth.tokenEndpoint'),
        reason: bad,
      );
    }
    for (final bad in ['http://a.example.com', 'https://a.example.com/yol']) {
      expect(
        () => ApiProfile.parse(_with((j) => j['hosts']['vehicle'] = bad)),
        _rejects('hosts.vehicle'),
        reason: bad,
      );
    }
    expect(
      () => ApiProfile.parse(
        _with((j) => j['hosts']['climate'] = 'https://a.example.com'),
      ),
      _rejects('hosts.climate'),
    );
  });

  test('yol, başlık ve dönüş şeması sınırları', () {
    for (final bad in ['yol', '//baska.example.com/x', '/a/../b', '/a?b=c']) {
      expect(
        () => ApiProfile.parse(_with((j) => j['paths']['vehicleInfo'] = bad)),
        _rejects('paths.vehicleInfo'),
        reason: bad,
      );
    }
    expect(
      () => ApiProfile.parse(_with((j) => j['paths']['driveWeekly'] = '/a')),
      _rejects('paths.driveWeekly'),
    );
    for (final h in [
      {'Authorization': 'x'},
      {'x-a': 'b\r\nHost: c'},
      {'x-a': 1},
    ]) {
      expect(
        () => ApiProfile.parse(_with((j) => j['headers'] = h)),
        _rejects('headers'),
      );
    }
    expect(
      () => ApiProfile.parse(_with((j) => j['auth']['callbackScheme'] = 'x')),
      _rejects('auth.callbackScheme'),
    );
  });

  test('her zorunlu alan eksikken anlaşılır hata verir', () {
    for (final s in ['auth', 'hosts', 'paths', 'models', 'route']) {
      expect(() => ApiProfile.parse(_with((j) => j.remove(s))), _rejects(s));
      for (final k in (_json()[s] as Map).keys) {
        if (_optional.contains(k)) continue;
        expect(
          () => ApiProfile.parse(_with((j) => (j[s] as Map).remove(k))),
          _rejects('$s.'),
          reason: '$s.$k',
        );
      }
    }
  });

  test(
    'eski API dosyası geçerli kalır; eksik özellik anlaşılır hata verir',
    () {
      final before = ApiProfile.active;
      addTearDown(() => ApiProfile.active = before);
      final p = ApiProfile.parse(_older());
      expect(p.serverHosts, isNot(contains('support.example.com')));
      ApiProfile.active = p;
      expect(ApiPaths.vehicleInfo, isNotEmpty);
      for (final read in [
        () => ApiPaths.driveInsights,
        () => ApiPaths.serviceCardsBase,
        () => ApiPaths.supportTickets,
        () => ApiHosts.support,
        () => BleGatt.devicePrefix,
        () => BleGatt.serviceUuid,
      ]) {
        expect(read, throwsA(isA<ApiFeatureMissingException>()));
      }
    },
  );

  test('Bluetooth kimlikleri dosyadan gelir ve denetlenir', () {
    expect(BleGatt.devicePrefix, 'Example Car');
    for (final k in ['namePrefix', 'service', 'command', 'status']) {
      expect(
        () => ApiProfile.parse(_with((j) => (j['bluetooth'] as Map).remove(k))),
        _rejects('bluetooth.$k'),
      );
    }
    expect(
      () => ApiProfile.parse(_with((j) => j['bluetooth']['service'] = '180a')),
      _rejects('bluetooth.service'),
    );
  });

  test('isteğe bağlı alan varsa kuralları yine geçerlidir', () {
    expect(
      () =>
          ApiProfile.parse(_with((j) => j['hosts']['support'] = 'http://a.b')),
      _rejects('hosts.support'),
    );
    expect(
      () => ApiProfile.parse(_with((j) => j['paths']['serviceCards'] = 'x')),
      _rejects('paths.serviceCards'),
    );
  });

  test('saklanır, geri okunur, silinir; bozuk kayıt yok sayılır', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = ApiProfileStore(prefs);
    expect(store.load(), isNull);
    final p = ApiProfile.parse(jsonEncode(_json()));
    await store.save(p);
    expect(store.load()!.source, p.source);
    await prefs.setString(ApiProfileStore.key, '{"format":');
    expect(store.load(), isNull);
    await store.clear();
    expect(prefs.getKeys(), isEmpty);
  });

  test('dosya yokken sunucu değeri okunamaz, model tahmini çökmez', () {
    final before = ApiProfile.active;
    addTearDown(() => ApiProfile.active = before);
    ApiProfile.active = null;
    expect(() => ApiHosts.vehicle, throwsA(isA<ApiProfileMissingException>()));
    expect(VehicleModelCodes.all, isEmpty);
    expect(VehicleModelCodes.sedan, isNull);
  });

  test('uygulama kodunda sunucu adresi veya API yolu yok', () {
    final server = RegExp(r'https?://[a-z0-9.-]+\.[a-z]{2,}|/api/v\d');
    for (final f in Directory('lib').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      expect(
        server.firstMatch(f.readAsStringSync())?.group(0),
        isNull,
        reason: f.path,
      );
    }
  });
}

/// İnternet yokken araca bağlanabilmek için gereken en az bilgi.
///
/// Yalnızca şifreli depoda (Android Keystore / iOS Keychain) tutulur: son
/// kullanılan araç, o aracın dijital anahtar sertifikası ve son bilinen
/// batarya/menzil/kilometre. Konum, token ve imza anahtarı burada TUTULMAZ; imza anahtarı
/// zaten Keystore'dadır ve dışarı çıkmaz.
///
/// Kayıtlar hesaba (accountId özeti) bağlıdır; çıkışta hepsi silinir. İçerik hiçbir
/// yere loglanmaz.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../cloud/models.dart';
import '../cloud/vin_service.dart';
import '../digitalkey/certificate_dates.dart';

/// Şifreli anahtar/değer deposu.
abstract class SecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class SecureSecretStore implements SecretStore {
  const SecureSecretStore([this._storage = const FlutterSecureStorage()]);

  final FlutterSecureStorage _storage;

  static const _android = AndroidOptions(encryptedSharedPreferences: true);

  /// Yedeğe ve yeni cihaza taşınmaz.
  static const _ios = IOSOptions(
    accessibility: KeychainAccessibility.first_unlock_this_device,
  );

  @override
  Future<String?> read(String key) =>
      _storage.read(key: key, aOptions: _android, iOptions: _ios);

  @override
  Future<void> write(String key, String value) => _storage.write(
    key: key,
    value: value,
    aOptions: _android,
    iOptions: _ios,
  );

  @override
  Future<void> delete(String key) =>
      _storage.delete(key: key, aOptions: _android, iOptions: _ios);
}

/// Bellek içi depo — testler için.
class InMemorySecretStore implements SecretStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

/// Aracın son bilinen batarya, menzil ve toplam kilometresi.
@immutable
class LastKnownEnergy {
  const LastKnownEnergy({
    required this.at,
    this.percent,
    this.range,
    this.odometer,
  });

  final DateTime at;
  final int? percent;
  final UnitValue? range;
  final UnitValue? odometer;
}

/// Telefonun daha önce bağlandığı aracın Bluetooth kimliği ve adı.
@immutable
class PairedCar {
  const PairedCar({this.deviceId, this.name});

  final String? deviceId;
  final String? name;

  bool matches(String deviceId, String name) =>
      this.name == null ||
      this.deviceId == deviceId ||
      this.name!.trim() == name.trim();

  @override
  bool operator ==(Object other) =>
      other is PairedCar && other.deviceId == deviceId && other.name == name;

  @override
  int get hashCode => Object.hash(deviceId, name);
}

/// Saatteki anahtarın geçerliliği. Sertifika veya anahtar değeri içermez.
@immutable
class WatchKeyRecord {
  const WatchKeyRecord(this.dates, {this.seenAt});

  final CertificateDates dates;

  /// Saatten son haber.
  final DateTime? seenAt;
}

/// Saklı araç sertifikası ve sessiz yenilemenin durumu.
class StoredCertificate {
  const StoredCertificate(
    this.current, {
    this.previous,
    this.rejected,
    this.renewalTriedAt,
  });

  final Uint8List current;

  /// Yenisi araçta bir kez çalışana kadar yedekte tutulan eski sertifika.
  final Uint8List? previous;

  /// Araçta çalışmayan yenisi: sunucu yine verse de kullanılmaz.
  final Uint8List? rejected;
  final DateTime? renewalTriedAt;
}

class OfflineVault {
  OfflineVault(this._store);

  static const _vehicleKey = 'opento66.offline.vehicle.v1';
  static const _certificateKey = 'opento66.offline.certificate.v1';
  static const _energyKey = 'opento66.offline.energy.v1';
  static const _pairedKey = 'opento66.offline.paired.v1';
  static const _watchKey = 'opento66.offline.watch.v1';

  /// 0x21 uygulama sertifikasının sabit boyu.
  static const certificateLength = 247;

  final SecretStore _store;

  /// Yazma ve silmeler sırayla yürür; geç biten yazma silmeyi ezemez.
  Future<void> _tail = Future<void>.value();
  int _session = 0;

  /// Çıkışta değişir. Ağdan geç dönen yanıt eski oturumun numarasıyla yazmaya
  /// kalkarsa yok sayılır.
  int get session => _session;

  // ------------------------------------------------------------------- araç

  Future<VinEntry?> readVehicle(String accountId) async {
    final j = await _read(_vehicleKey, accountId);
    return j == null ? null : VinEntry.tryFromJson(j['vehicle']);
  }

  Future<void> saveVehicle(String accountId, VinEntry e, {int? session}) =>
      _write(_vehicleKey, accountId, session, {
        'vehicle': {
          'vinNumber': e.vin,
          'plateNumber': e.plate,
          'name': e.name,
          'manufacture': e.brand,
          'model': e.model,
          'year': e.year,
        },
      });

  // -------------------------------------------------------------- sertifika

  /// Saklı sertifika. [phonePublicKey] verilirse yalnızca o telefon anahtarına
  /// ait kayıt döner (anahtar yenilendiyse eski sertifika kullanılmaz).
  Future<Uint8List?> readCertificate({
    required String accountId,
    required String vin,
    String? phonePublicKey,
  }) async => (await readStoredCertificate(
    accountId: accountId,
    vin: vin,
    phonePublicKey: phonePublicKey,
  ))?.current;

  Future<StoredCertificate?> readStoredCertificate({
    required String accountId,
    required String vin,
    String? phonePublicKey,
  }) async {
    final j = await _read(_certificateKey, accountId);
    if (j == null || j['vehicle'] != vehicleKeyFor(vin)) return null;
    if (phonePublicKey != null && j['phoneKey'] != phonePublicKey) return null;
    Uint8List? certificate(Object? raw) {
      if (raw is! String) return null;
      try {
        final bytes = base64Decode(raw);
        return bytes.length == certificateLength ? bytes : null;
      } on FormatException {
        return null;
      }
    }

    final current = certificate(j['certificate']);
    if (current == null) return null;
    final tried = j['renewalTriedAt'];
    return StoredCertificate(
      current,
      previous: certificate(j['previous']),
      rejected: certificate(j['rejected']),
      renewalTriedAt: tried is int
          ? DateTime.fromMillisecondsSinceEpoch(tried)
          : null,
    );
  }

  Future<void> saveCertificate({
    required String accountId,
    required String vin,
    required String phonePublicKey,
    required Uint8List certificate,
    int? session,
  }) => saveStoredCertificate(
    accountId: accountId,
    vin: vin,
    phonePublicKey: phonePublicKey,
    certificate: StoredCertificate(certificate),
    session: session,
  );

  Future<void> saveStoredCertificate({
    required String accountId,
    required String vin,
    required String phonePublicKey,
    required StoredCertificate certificate,
    int? session,
  }) => _write(_certificateKey, accountId, session, {
    'vehicle': vehicleKeyFor(vin),
    'phoneKey': phonePublicKey,
    'certificate': base64Encode(certificate.current),
    if (certificate.previous case final p?) 'previous': base64Encode(p),
    if (certificate.rejected case final r?) 'rejected': base64Encode(r),
    if (certificate.renewalTriedAt case final t?)
      'renewalTriedAt': t.millisecondsSinceEpoch,
  });

  Future<void> removeCertificate() => _enqueue(() => _delete(_certificateKey));

  // ---------------------------------------------------------------- batarya

  Future<LastKnownEnergy?> readEnergy(String accountId, String vin) async {
    final j = await _read(_energyKey, accountId);
    if (j == null || j['vehicle'] != vehicleKeyFor(vin)) return null;
    final at = j['at'];
    if (at is! int) return null;
    final percent = j['percent'];
    return LastKnownEnergy(
      at: DateTime.fromMillisecondsSinceEpoch(at),
      percent: percent is int ? percent : null,
      range: _unitValue(j['range']),
      odometer: _unitValue(j['odometer']),
    );
  }

  Future<void> saveEnergy(
    String accountId,
    String vin,
    LastKnownEnergy e, {
    int? session,
  }) => _write(_energyKey, accountId, session, {
    'vehicle': vehicleKeyFor(vin),
    'at': e.at.millisecondsSinceEpoch,
    'percent': e.percent,
    'range': _unitJson(e.range),
    'odometer': _unitJson(e.odometer),
  });

  static Map<String, Object>? _unitJson(UnitValue? v) =>
      v == null ? null : {'value': v.value, 'unit': v.unit, 'raw': v.raw};

  static UnitValue? _unitValue(Object? j) => switch (j) {
    {'value': final num v, 'unit': final String u, 'raw': final num r} =>
      UnitValue(value: v.toDouble(), unit: u, raw: r.toDouble()),
    _ => null,
  };

  // --------------------------------------------------------------- eşleşme

  /// Bu telefonun daha önce bağlandığı araç; hiç bağlanılmadıysa `null`.
  Future<PairedCar?> readPairedCar(String accountId, String vin) async {
    final car = (await _pairedCars(accountId))[vehicleKeyFor(vin)];
    return car == null
        ? null
        : PairedCar(deviceId: car['id'], name: car['name']);
  }

  Future<void> savePairedCar(
    String accountId,
    String vin,
    PairedCar car, {
    int? session,
  }) async {
    final cars = await _pairedCars(accountId);
    cars[vehicleKeyFor(vin)] = {'id': car.deviceId, 'name': car.name};
    await _write(_pairedKey, accountId, session, {'vehicles': cars});
  }

  Future<Map<String, Map<String, String?>>> _pairedCars(
    String accountId,
  ) async {
    final cars = (await _read(_pairedKey, accountId))?['vehicles'];
    return {
      if (cars is Map<String, dynamic>)
        for (final MapEntry(:key, :value) in cars.entries)
          if (value case {'id': final String? id, 'name': final String? name})
            key: {'id': id, 'name': name},
    };
  }

  // ----------------------------------------------------------- saatteki anahtar

  Future<WatchKeyRecord?> readWatchKey(String accountId, String vin) async {
    final j = await _read(_watchKey, accountId);
    if (j == null || j['vehicle'] != vehicleKeyFor(vin)) return null;
    final dates = CertificateDates.fromMillis(j['issuedAt'], j['expiresAt']);
    if (dates == null) return null;
    final seenAt = j['seenAt'];
    return WatchKeyRecord(
      dates,
      seenAt: seenAt is int
          ? DateTime.fromMillisecondsSinceEpoch(seenAt)
          : null,
    );
  }

  /// [record] `null` ise saatte anahtar kalmamıştır; kayıt silinir.
  Future<void> saveWatchKey(
    String accountId,
    String vin,
    WatchKeyRecord? record, {
    int? session,
  }) => record == null
      ? _enqueue(() => _delete(_watchKey))
      : _write(_watchKey, accountId, session, {
          'vehicle': vehicleKeyFor(vin),
          'issuedAt': record.dates.issuedAt.millisecondsSinceEpoch,
          'expiresAt': record.dates.expiresAt.millisecondsSinceEpoch,
          if (record.seenAt case final t?) 'seenAt': t.millisecondsSinceEpoch,
        });

  // ------------------------------------------------------------------ silme

  /// Çıkışta veya araç hesaptan kaldırıldığında her şeyi siler.
  Future<void> clear() {
    _session++;
    return _enqueue(() async {
      await _delete(_certificateKey);
      await _delete(_vehicleKey);
      await _delete(_energyKey);
      await _delete(_pairedKey);
      await _delete(_watchKey);
    });
  }

  // ------------------------------------------------------------------- iç

  /// Hesabın geri döndürülemez özeti; kullanıcı kimliği açık yazılmaz.
  static String _ownerOf(String accountId) =>
      sha256.convert(utf8.encode(accountId)).toString();

  Future<Map<String, dynamic>?> _read(String key, String accountId) async {
    await _tail;
    try {
      final raw = await _store.read(key);
      if (raw == null || raw.isEmpty) return null;
      final j = jsonDecode(raw);
      if (j is! Map<String, dynamic> || j['owner'] != _ownerOf(accountId)) {
        return null;
      }
      return j;
    } on Exception {
      // Keystore/kayıt bozuk ya da eklenti yok: kayıt yokmuş gibi sürer.
      return null;
    }
  }

  Future<void> _write(
    String key,
    String accountId,
    int? session,
    Map<String, Object?> value,
  ) => _enqueue(() async {
    if (session != null && session != _session) return;
    try {
      await _store.write(
        key,
        jsonEncode({'owner': _ownerOf(accountId), ...value}),
      );
    } on Exception {
      // Saklanamadıysa yalnızca internetsiz kullanım olmaz; akış sürer.
    }
  });

  Future<void> _delete(String key) async {
    try {
      await _store.delete(key);
    } on Exception {
      // En iyi çaba; kayıt hesaba bağlı olduğundan başka hesapta okunmaz.
    }
  }

  Future<void> _enqueue(Future<void> Function() op) =>
      _tail = _tail.then((_) => op());
}

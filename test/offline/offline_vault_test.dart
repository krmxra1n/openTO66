// İnternetsiz kullanım kaydı. Bütün değerler sentetiktir.

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/cloud/models.dart';
import 'package:opento66/src/cloud/vin_service.dart';
import 'package:opento66/src/digitalkey/certificate_dates.dart';
import 'package:opento66/src/offline/offline_vault.dart';

const _account = '123e4567-e89b-12d3-a456-426614174000';
const _otherAccount = '00000000-e89b-12d3-a456-426614174000';
const _vin = 'XXXSENTETIK012345';
const _otherVin = 'XXXSENTETIK098765';
const _phone = '04aa';

final _cert = Uint8List.fromList(List.generate(247, (i) => i % 256));

class _BrokenStore implements SecretStore {
  @override
  Future<String?> read(String key) => throw PlatformException(code: 'keystore');
  @override
  Future<void> write(String key, String value) =>
      throw PlatformException(code: 'keystore');
  @override
  Future<void> delete(String key) => throw PlatformException(code: 'keystore');
}

/// İlk yazma, kapı açılana kadar bekler.
class _SlowStore extends InMemorySecretStore {
  final gate = Completer<void>();

  @override
  Future<void> write(String key, String value) async {
    await gate.future;
    await super.write(key, value);
  }
}

void main() {
  late InMemorySecretStore store;
  late OfflineVault vault;

  setUp(() {
    store = InMemorySecretStore();
    vault = OfflineVault(store);
  });

  Future<void> saveCert({int? session}) => vault.saveCertificate(
    accountId: _account,
    vin: _vin,
    phonePublicKey: _phone,
    certificate: _cert,
    session: session,
  );

  test('araç, sertifika ve batarya aynen geri okunur', () async {
    await vault.saveVehicle(
      _account,
      VinEntry(vin: _vin, name: 'Araç', plate: '00 TEST 00', model: 'MODELX'),
    );
    await saveCert();
    final at = DateTime(2026, 12, 22, 10);
    await vault.saveEnergy(
      _account,
      _vin,
      LastKnownEnergy(
        at: at,
        percent: 64,
        range: const UnitValue(value: 210, unit: 'km', raw: 210),
        odometer: const UnitValue(value: 24518, unit: 'km', raw: 24517.6),
      ),
    );

    // Yeni açılış: aynı depo, yeni nesne.
    final next = OfflineVault(store);
    final v = await next.readVehicle(_account);
    expect(v?.vin, _vin);
    expect(v?.name, 'Araç');
    expect(v?.model, 'MODELX');
    expect(
      await next.readCertificate(
        accountId: _account,
        vin: _vin,
        phonePublicKey: _phone,
      ),
      _cert,
    );
    final e = await next.readEnergy(_account, _vin);
    expect(e?.percent, 64);
    expect(e?.range, const UnitValue(value: 210, unit: 'km', raw: 210));
    expect(e?.odometer?.value, 24518);
    expect(e?.at, at);
  });

  test('başka hesap, araç veya telefon anahtarı kaydı okuyamaz', () async {
    await vault.saveVehicle(_account, VinEntry(vin: _vin));
    await saveCert();
    expect(await vault.readVehicle(_otherAccount), isNull);
    expect(
      await vault.readCertificate(accountId: _otherAccount, vin: _vin),
      isNull,
    );
    expect(
      await vault.readCertificate(accountId: _account, vin: _otherVin),
      isNull,
    );
    expect(
      await vault.readCertificate(
        accountId: _account,
        vin: _vin,
        phonePublicKey: '04bb',
      ),
      isNull,
    );
    // Kullanıcı kimliği açık yazılmaz.
    expect(store.values.values.join(), isNot(contains(_account)));
  });

  test('bağlanılan araç araca ve hesaba göre saklanır', () async {
    const car = PairedCar(deviceId: 'AA', name: 'Example Car TEST');
    expect(await vault.readPairedCar(_account, _vin), isNull);
    await vault.savePairedCar(_account, _vin, car);
    await vault.savePairedCar(
      _account,
      _otherVin,
      const PairedCar(deviceId: 'BB'),
    );
    expect(await vault.readPairedCar(_account, _vin), car);
    expect(
      await vault.readPairedCar(_account, _otherVin),
      const PairedCar(deviceId: 'BB'),
    );
    expect(await vault.readPairedCar(_otherAccount, _vin), isNull);
    // Şasi numarası açık yazılmaz.
    expect(store.values.values.join(), isNot(contains(_vin)));
  });

  test(
    'saatteki anahtarın yalnızca tarihleri, araca ve hesaba göre saklanır',
    () async {
      final record = WatchKeyRecord(
        CertificateDates(
          issuedAt: DateTime.utc(2026, 12, 1),
          expiresAt: DateTime.utc(2027, 12, 1),
        ),
        seenAt: DateTime(2026, 12, 25, 12),
      );
      expect(await vault.readWatchKey(_account, _vin), isNull);
      await vault.saveWatchKey(_account, _vin, record);
      final read = await vault.readWatchKey(_account, _vin);
      expect(read?.dates.issuedAt, record.dates.issuedAt);
      expect(read?.dates.expiresAt, record.dates.expiresAt);
      expect(read?.seenAt, record.seenAt);
      expect(await vault.readWatchKey(_account, _otherVin), isNull);
      expect(await vault.readWatchKey(_otherAccount, _vin), isNull);
      expect(store.values.values.join(), isNot(contains(_vin)));

      await vault.saveWatchKey(_account, _vin, null);
      expect(store.values, isEmpty);
    },
  );

  test('bozuk veya tutarsız tarih yok sayılır', () {
    final ms = DateTime.utc(2027).millisecondsSinceEpoch;
    expect(CertificateDates.fromMillis(ms, ms + 1), isNotNull);
    for (final (a, b) in [
      (null, ms),
      ('1', ms),
      (ms, ms),
      (ms + 1, ms),
      (0, ms),
      (ms, 1 << 60),
    ]) {
      expect(CertificateDates.fromMillis(a, b), isNull, reason: '$a $b');
    }
  });

  test('çıkış her şeyi siler', () async {
    await vault.saveVehicle(_account, VinEntry(vin: _vin));
    await saveCert();
    await vault.saveEnergy(
      _account,
      _vin,
      LastKnownEnergy(at: DateTime(2026), percent: 1),
    );
    await vault.savePairedCar(_account, _vin, const PairedCar());
    await vault.saveWatchKey(
      _account,
      _vin,
      WatchKeyRecord(
        CertificateDates(
          issuedAt: DateTime.utc(2026),
          expiresAt: DateTime.utc(2027),
        ),
      ),
    );
    expect(store.values, hasLength(5));
    await vault.clear();
    expect(store.values, isEmpty);
  });

  test('çıkıştan sonra gelen geç yanıt yazılmaz', () async {
    final session = vault.session;
    await vault.clear();
    await saveCert(session: session);
    expect(store.values, isEmpty);
  });

  test('sürmekte olan yazma çıkıştaki silmeyi ezemez', () async {
    final slow = _SlowStore();
    final v = OfflineVault(slow);
    final write = v.saveVehicle(
      _account,
      VinEntry(vin: _vin),
      session: v.session,
    );
    await Future<void>.delayed(Duration.zero);
    final clear = v.clear();
    slow.gate.complete();
    await Future.wait([write, clear]);
    expect(slow.values, isEmpty);
  });

  test('bozuk kayıt ve çalışmayan depo "kayıt yok" sayılır', () async {
    for (final raw in ['', 'x', '[]', '{}', '{"owner":1}']) {
      store.values['opento66.offline.vehicle.v1'] = raw;
      expect(await vault.readVehicle(_account), isNull);
    }
    final broken = OfflineVault(_BrokenStore());
    await broken.saveVehicle(_account, VinEntry(vin: _vin));
    expect(await broken.readVehicle(_account), isNull);
    await broken.clear();
  });
}

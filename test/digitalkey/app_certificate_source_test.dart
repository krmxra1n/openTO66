// Sertifikanın önce telefondan, yoksa sunucudan verilmesi. Sentetik değerler.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/cloud/api_client.dart';
import 'package:opento66/src/digitalkey/app_certificate_loader.dart';
import 'package:opento66/src/digitalkey/app_certificate_source.dart';
import 'package:opento66/src/digitalkey/certificate_service.dart';
import 'package:opento66/src/offline/offline_vault.dart';

const _account = '123e4567-e89b-12d3-a456-426614174000';
const _vin = 'XXXSENTETIK012345';

Uint8List _cert(int fill) => Uint8List(247)..fillRange(0, 247, fill);

void main() {
  late OfflineVault vault;
  late AppCertificateSource source;
  late DateTime now;
  late String phoneKey;
  late int calls;
  late int revoked;
  late Object
  answer; // Uint8List → sertifika, Exception → hata, null-benzeri ''

  setUp(() {
    vault = OfflineVault(InMemorySecretStore());
    now = DateTime(2026, 12, 22, 10);
    phoneKey = '04AA';
    calls = 0;
    revoked = 0;
    answer = _cert(1);
    source = AppCertificateSource(
      vault: vault,
      service: CertificateService(
        call: (_, _, {query, body}) async {
          calls++;
          final a = answer;
          if (a is Exception) throw a;
          return a is Uint8List
              ? {'certificateBase64': base64Encode(a)}
              : {'resultEnum': 'NotFound'};
        },
      ),
      getPublicKey: (_, _) async => phoneKey,
      onRevoked: () => revoked++,
      clock: () => now,
    );
  });

  Future<Uint8List> load() => source.load(vin: _vin, accountId: _account);
  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 5));
  Future<Uint8List?> stored() =>
      vault.readCertificate(accountId: _account, vin: _vin);

  test('ilk seferde sunucudan alınır ve saklanır', () async {
    expect(await load(), _cert(1));
    expect(await stored(), _cert(1));
    expect(calls, 1);
  });

  test('internet yokken saklı sertifika verilir ve korunur', () async {
    await load();
    now = now.add(const Duration(days: 3));
    for (final e in [
      const ApiNetworkException('yok'),
      const ApiAuthException(),
      const ApiHttpException('arıza', statusCode: 503),
    ]) {
      answer = e;
      now = now.add(const Duration(hours: 1));
      expect(await load(), _cert(1));
      await settle();
      expect(await stored(), _cert(1));
    }
    expect(revoked, 0);
  });

  test('saklı kopya yokken internet hatası olduğu gibi iletilir', () async {
    answer = const ApiNetworkException('yok');
    await expectLater(load(), throwsA(isA<ApiNetworkException>()));
  });

  test('arkada gelen yeni sertifika sonraki bağlantıda kullanılır', () async {
    await load();
    now = now.add(const Duration(hours: 1));
    answer = _cert(2);
    expect(await load(), _cert(1));
    await settle();
    expect(await load(), _cert(2));
  });

  test('sunucu anahtarı tanımıyorsa saklı kopya silinir', () async {
    for (final a in <Object>[
      'yok',
      const ApiHttpException('yok', statusCode: 404),
    ]) {
      answer = _cert(1);
      await load();
      now = now.add(const Duration(hours: 1));
      answer = a;
      await load();
      await settle();
      expect(await stored(), isNull);
      await expectLater(load(), throwsA(anything));
    }
    expect(revoked, 2);
  });

  test('telefon anahtarı yenilendiyse eski sertifika kullanılmaz', () async {
    await load();
    phoneKey = '04BB';
    answer = _cert(3);
    expect(await load(), _cert(3));
  });

  test('telefon anahtarı okunamazsa kurulum gerekir', () async {
    await load();
    phoneKey = '';
    await expectLater(load(), throwsA(isA<DigitalKeyMissingError>()));
    expect(await stored(), isNotNull);
  });

  test('art arda ve eşzamanlı istekler sunucuyu yormaz', () async {
    await Future.wait([load(), load(), load()]);
    expect(calls, 1);
    await load();
    await settle();
    expect(calls, 1);
    now = now.add(const Duration(minutes: 2));
    await Future.wait([load(), load()]);
    await settle();
    expect(calls, 2);
  });

  test('çıkıştan sonra gelen yanıt sertifikayı geri yazmaz', () async {
    final pending = load();
    await Future<void>.delayed(Duration.zero);
    await vault.clear();
    await pending;
    await settle();
    expect(await stored(), isNull);
  });
}

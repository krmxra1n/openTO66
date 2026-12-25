// Araç sertifikasının süresi dolmadan sessizce yenilenmesi. Sentetik değerler.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/cloud/api_client.dart';
import 'package:opento66/src/digitalkey/app_certificate_source.dart';
import 'package:opento66/src/digitalkey/certificate_dates.dart';
import 'package:opento66/src/digitalkey/certificate_renewer.dart';
import 'package:opento66/src/digitalkey/certificate_service.dart';
import 'package:opento66/src/offline/offline_vault.dart';

import 'support/test_certificate.dart';

const _account = '123e4567-e89b-12d3-a456-426614174000';
const _vin = 'XXXSENTETIK012345';
const _phoneKey = '04aa';

final _setupDay = DateTime.utc(2026, 12, 1, 12, 30);

class _Env {
  _Env() {
    source = AppCertificateSource(
      vault: vault,
      service: CertificateService(
        call: (_, _, {query, body}) async => {
          'certificateBase64': base64Encode(server),
        },
      ),
      getPublicKey: (_, _) async => _phoneKey,
      renew: ({required vin, required phonePublicKey}) async {
        renewals++;
        if (renewError case final e?) throw e;
        return server = testCertificate(issued: now, fill: 9);
      },
      onRevoked: () => revoked++,
      clock: () => now,
    );
  }

  int revoked = 0;
  final store = InMemorySecretStore();
  late final vault = OfflineVault(store);
  late final AppCertificateSource source;
  DateTime now = _setupDay;
  Uint8List server = testCertificate(issued: _setupDay, fill: 1);
  Object? renewError;
  int renewals = 0;

  final original = testCertificate(issued: _setupDay, fill: 1);

  /// Araca bağlanma: saklı sertifikayı verir, arkadaki işler biter.
  Future<Uint8List> connect() async {
    final c = await source.load(vin: _vin, accountId: _account);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    return c;
  }

  Future<void> report({required bool worked}) =>
      source.report(vin: _vin, accountId: _account, worked: worked);

  Future<StoredCertificate?> stored() =>
      vault.readStoredCertificate(accountId: _account, vin: _vin);

  void after(int days) => now = _setupDay.add(Duration(days: days));
}

void main() {
  group('tarihler', () {
    test('sertifikadaki düzen okunur', () {
      // 15.01.2026 10:30 → 15.01.2027 10:30 (dakika, saat, gün, ay, yıl).
      final bytes = Uint8List(247)
        ..setAll(34, [30, 10, 15, 1, 0xea, 0x07, 30, 10, 15, 1, 0xeb, 0x07]);
      final d = CertificateDates.read(bytes)!;
      expect(d.issuedAt, DateTime.utc(2026, 1, 15, 10, 30));
      expect(d.expiresAt, DateTime.utc(2027, 1, 15, 10, 30));
      expect(d.isExpired(DateTime.utc(2027, 1, 15, 10, 29)), isFalse);
      expect(d.isExpired(DateTime.utc(2027, 1, 15, 10, 30)), isTrue);
    });

    test('bozuk ya da ters tarihten karar çıkmaz', () {
      expect(CertificateDates.read(Uint8List(247)), isNull);
      expect(CertificateDates.read(Uint8List(20)), isNull);
      final reversed = testCertificate(
        issued: _setupDay,
        expires: _setupDay.subtract(const Duration(days: 1)),
      );
      expect(CertificateDates.read(reversed), isNull);
      final noSuchDay = testCertificate(issued: _setupDay)..[36] = 31;
      noSuchDay[37] = 2;
      expect(CertificateDates.read(noSuchDay), isNull);
    });

    test('bir yıllık sertifika yaklaşık üç ay sonra yenilenir', () {
      final d = CertificateDates.read(testCertificate(issued: _setupDay))!;
      DateTime day(int n) => _setupDay.add(Duration(days: n));
      expect(d.needsRenewal(day(0)), isFalse);
      expect(d.needsRenewal(day(90)), isFalse);
      expect(d.needsRenewal(day(92)), isTrue);
    });
  });

  group('telefon', () {
    test(
      'günü gelince yenilenir; araç beklemez, eskisi yedekte kalır',
      () async {
        final e = _Env();
        await e.connect();
        e.after(60);
        await e.connect();
        expect(e.renewals, 0);

        e.after(100);
        expect(await e.connect(), e.original, reason: 'bağlantı beklemez');
        expect(e.renewals, 1);
        final s = (await e.stored())!;
        expect(CertificateDates.read(s.current)!.issuedAt, e.now);
        expect(s.previous, e.original);

        // Sonraki bağlantı yenisiyle olur; çalışınca yedeğe gerek kalmaz.
        expect(await e.connect(), s.current);
        await e.report(worked: true);
        expect((await e.stored())!.previous, isNull);
        expect(e.renewals, 1);
      },
    );

    test('araçta çalışmayan yenisi bırakılır, eskisine dönülür', () async {
      final e = _Env();
      await e.connect();
      e.after(100);
      await e.connect();
      expect(await e.connect(), isNot(e.original));
      await e.report(worked: false);

      // Sunucu hâlâ yenisini verse de eskisi kullanılır.
      for (final day in [100, 101, 129]) {
        e.after(day);
        expect(await e.connect(), e.original);
      }
      expect(e.renewals, 1);
      e.after(131);
      await e.connect();
      expect(e.renewals, 2, reason: 'bir ay sonra yeniden denenir');
    });

    test('eskisiyle süren bağlantının sonucu yenisine yazılmaz', () async {
      for (final worked in [true, false]) {
        final e = _Env();
        await e.connect();
        e.after(100);
        // Yenileme bu bağlantı sürerken biter.
        expect(await e.connect(), e.original);
        await e.report(worked: worked);
        final s = (await e.stored())!;
        expect(s.current, isNot(e.original));
        expect(s.previous, e.original, reason: 'yenisi araçta denenmedi');
      }
    });

    test('yenilenemezse eskisi kalır ve ertesi gün denenir', () async {
      final e = _Env()..renewError = const ApiNetworkException('yok');
      await e.connect();
      e.after(100);
      expect(await e.connect(), e.original);
      await e.connect();
      expect(e.renewals, 1, reason: 'aynı gün üst üste denenmez');
      expect((await e.stored())!.current, e.original);

      e
        ..renewError = null
        ..after(102);
      await e.connect();
      expect(e.renewals, 2);
      expect(await e.connect(), isNot(e.original));
    });

    test('sunucu yenilemeyi reddederse çalışan anahtar silinmez', () async {
      // Aynı yanıtlar certificateGet için "anahtar yok" demektir.
      for (final code in [400, 404]) {
        final e = _Env()
          ..renewError = ApiHttpException('ret', statusCode: code);
        await e.connect();
        e.after(100);
        await e.connect();
        expect(e.renewals, 1);
        expect((await e.stored())!.current, e.original);
        expect(e.revoked, 0);
      }
    });

    test('kuyruğu yeniden imzalanan aynı sertifika yedeği düşürmez', () async {
      final e = _Env();
      await e.connect();
      e.after(100);
      await e.connect();
      e.server = Uint8List.fromList(e.server)..fillRange(183, 247, 0x55);
      e.after(101);
      await e.connect();
      expect((await e.stored())!.previous, e.original);
    });

    test('aylarca araca bağlanmayan telefon da güncel kalır', () async {
      final e = _Env();
      await e.connect();
      e.after(100);
      await e.connect();
      final first = (await e.stored())!.current;
      e.after(200);
      await e.connect();
      expect(e.renewals, 2);
      // Yedek hâlâ araçta çalıştığı bilinen ilk sertifikadır.
      expect((await e.stored())!.current, isNot(first));
      expect((await e.stored())!.previous, e.original);
      // Onun da süresi dolunca yedek kalmaz; yenisi reddedilse bile durur.
      e.after(400);
      await e.connect();
      expect((await e.stored())!.previous, isNot(e.original));
    });

    test('süresi dolmuş anahtar da kendini yeniler', () async {
      final e = _Env();
      await e.connect();
      e.after(400);
      await e.connect();
      expect(e.renewals, 1);
      expect(
        CertificateDates.read((await e.stored())!.current)!.isExpired(e.now),
        isFalse,
      );
    });

    test('sunucunun verdiği daha eski sertifika yenisini ezmez', () async {
      final e = _Env()..server = testCertificate(issued: _setupDay, fill: 1);
      e.after(100);
      final newer = testCertificate(issued: e.now, fill: 5);
      await e.vault.saveCertificate(
        accountId: _account,
        vin: _vin,
        phonePublicKey: _phoneKey,
        certificate: newer,
      );
      await e.connect();
      expect((await e.stored())!.current, newer);
    });

    test('kullanıcı isterse hemen yenilenir', () async {
      final e = _Env();
      await e.connect();
      e.after(1);
      expect(await e.source.renewNow(vin: _vin, accountId: _account), isTrue);
      expect((await e.stored())!.previous, e.original);
      // Araçta denenmeden ikinci kez yenilenmez.
      e.after(2);
      expect(await e.source.renewNow(vin: _vin, accountId: _account), isFalse);

      final failing = _Env()..renewError = StateError('olmadı');
      await failing.connect();
      expect(
        await failing.source.renewNow(vin: _vin, accountId: _account),
        isFalse,
      );
      expect((await failing.stored())!.current, failing.original);
    });

    test('yedek ve deneme bilgisi uygulama kapansa da saklanır', () async {
      final e = _Env();
      await e.connect();
      e.after(100);
      await e.connect();
      final reopened = await OfflineVault(e.store)
          .readStoredCertificate(accountId: _account, vin: _vin);
      expect(reopened!.previous, e.original);
      expect(reopened.renewalTriedAt!.toUtc(), e.now);
    });
  });

  group('sunucu isteği', () {
    late List<(String, Map<String, dynamic>?)> calls;
    late Map<String, dynamic> created;
    late Uint8List answer;

    setUp(() {
      calls = [];
      created = {'resultEnum': 'Success'};
      answer = testCertificate(issued: _setupDay, fill: 9);
    });

    CertificateRenewer renewer({bool ownerHere = true}) => CertificateRenewer(
      certificates: CertificateService(
        call: (_, path, {query, body}) async {
          calls.add((path.split('/').last, body));
          return switch (path.split('/').last) {
            'certificateCreate' => created,
            'certificateGet' => {'certificateBase64': base64Encode(answer)},
            _ => {'resultEnum': 'Updated'},
          };
        },
      ),
      ownerShortCertificate: () async => ownerHere
          ? base64Encode(testCertificate(issued: _setupDay).sublist(0, 183))
          : null,
      wait: (_) async {},
    );

    test('kurulumun son adımıyla aynıdır, sahiplik istenmez', () async {
      final fresh = await renewer().renew(vin: _vin, phonePublicKey: _phoneKey);
      expect(fresh, answer);
      expect(calls.map((c) => c.$1), [
        'phoneRelation',
        'certificateCreate',
        'certificateGet',
      ]);
      expect(calls[1].$2!.keys, {
        'vin',
        'shortCertificateBase64',
        'isOwnerCertificate',
      });
      expect(calls[1].$2!['isOwnerCertificate'], isTrue);
    });

    test('ret, başka anahtar ve eksik owner anahtarı hata verir', () async {
      Future<void> fails(CertificateRenewer r) => expectLater(
        r.renew(vin: _vin, phonePublicKey: _phoneKey),
        throwsStateError,
      );
      await fails(renewer(ownerHere: false));
      expect(calls, isEmpty, reason: 'sunucuya hiç gidilmez');

      created = {'resultEnum': 'InvalidCertificate'};
      await fails(renewer());
      expect(calls.last.$1, 'certificateCreate');

      created = {'resultEnum': 'Success'};
      answer = testCertificate(issued: _setupDay)..[60] = 0;
      await fails(renewer());
    });
  });
}

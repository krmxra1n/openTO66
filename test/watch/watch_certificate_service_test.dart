import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/digitalkey/certificate_service.dart';
import 'package:opento66/src/watch/watch_certificate_service.dart';

final _watchKey = '04${'ab' * 64}';
const _vin = 'TESTVIN0000000001';
const _shortOwner = 'OWNER-SHORT-SECRET';

class _Calls {
  final calls =
      <(String, String, Map<String, String>?, Map<String, dynamic>?)>[];
  bool failCreate = false;
  int certLength = 247;
  final queuedCertificates = <String>[];

  Future<Map<String, dynamic>?> call(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, dynamic>? body,
  }) async {
    calls.add((method, path, query, body));
    if (path.endsWith('phoneRelation')) {
      return {'resultEnum': 'Updated', 'resultIndex': 0};
    }
    if (path.endsWith('certificateCreate')) {
      return failCreate
          ? {'resultEnum': 'Failure', 'resultIndex': 2}
          : {
              'resultEnum': 'Success',
              'resultIndex': 0,
              'timeToWaitBeforeFetch': 'PT1S',
            };
    }
    if (path.endsWith('certificateGet')) {
      if (queuedCertificates.isNotEmpty) {
        return {
          'resultEnum': 'Success',
          'resultIndex': 0,
          'certificateBase64': queuedCertificates.removeAt(0),
        };
      }
      return {
        'resultEnum': 'Success',
        'resultIndex': 0,
        'certificateBase64': base64Encode(_certificate(certLength, _watchKey)),
      };
    }
    return null;
  }
}

Uint8List _certificate(int length, String keyHex) {
  final bytes = Uint8List(length);
  if (length >= 119) {
    final key = List<int>.generate(
      keyHex.length ~/ 2,
      (i) => int.parse(keyHex.substring(i * 2, i * 2 + 2), radix: 16),
    );
    bytes.setRange(54, 54 + key.length, key);
  }
  return bytes;
}

void main() {
  late _Calls calls;
  late List<Duration> waits;

  WatchCertificateService service({String? owner = _shortOwner}) {
    calls = _Calls();
    waits = [];
    return WatchCertificateService(
      certificates: CertificateService(call: calls.call),
      ownerShortCertificateBase64: () async => owner,
      wait: (d) async => waits.add(d),
      clock: () => DateTime.utc(2026, 12, 23, 10),
    );
  }

  test(
    'saat anahtarı: relation → create → bekle → get; telefon/claim yok',
    () async {
      final cert = await service().provision(
        vin: _vin,
        watchPublicKeyHex: _watchKey.toUpperCase(),
        vehicleName: 'Sentetik Araç',
      );
      expect(base64Decode(cert), hasLength(247));
      expect(calls.calls.map((c) => c.$2.split('/').last), [
        'phoneRelation',
        'certificateCreate',
        'certificateGet',
      ]);
      final relation = calls.calls[0];
      expect(relation.$3?['publicKey'], _watchKey);
      final created = calls.calls[1];
      expect(created.$3?['phonePublicKey'], _watchKey);
      expect(created.$4?['vin'], _vin);
      expect(created.$4?['shortCertificateBase64'], _shortOwner);
      expect(created.$4?['isOwnerCertificate'], isTrue);
      expect(created.$4?['vehicleName'], 'Sentetik Araç');
      expect(created.$4?.containsKey('sessionId'), isTrue);
      expect(created.$4?['sessionId'], isNull);
      final fetched = calls.calls[2];
      expect(fetched.$3?['phonePublicKey'], _watchKey);
      expect(fetched.$3?['vin'], _vin);
      expect(fetched.$3?['isOwner'], 'true');
      expect(waits, [
        const Duration(seconds: 1) + certificateFetchSafetyMargin,
      ]);
      expect(calls.calls.any((c) => c.$2.endsWith('ownerClaim')), isFalse);
    },
  );

  test('owner kısa sertifikası yoksa hiç ağ çağrısı yapılmaz', () async {
    final s = service(owner: null);
    await expectLater(
      s.provision(vin: _vin, watchPublicKeyHex: _watchKey),
      throwsA(
        isA<WatchCertificateException>().having(
          (e) => e.message,
          'message',
          WatchCertificateService.missingOwnerCertificate,
        ),
      ),
    );
    expect(calls.calls, isEmpty);
  });

  test('geçersiz public key ve create failure güvenli hata', () async {
    final s = service();
    await expectLater(
      s.provision(vin: _vin, watchPublicKeyHex: 'bozuk'),
      throwsA(isA<WatchCertificateException>()),
    );
    expect(calls.calls, isEmpty);
    calls.failCreate = true;
    await expectLater(
      s.provision(vin: _vin, watchPublicKeyHex: _watchKey),
      throwsA(
        isA<WatchCertificateException>().having(
          (e) => e.message,
          'message',
          allOf(
            contains('adım: oluşturma, yanıt: Failure'),
            isNot(contains(_shortOwner)),
            isNot(contains(_vin)),
          ),
        ),
      ),
    );
    expect(calls.calls.map((c) => c.$2.split('/').last), [
      'phoneRelation',
      'certificateCreate',
    ]);
  });

  test('beklenmeyen sertifika uzunluğu reddedilir', () async {
    final s = service();
    calls.certLength = 100;
    await expectLater(
      s.provision(vin: _vin, watchPublicKeyHex: _watchKey),
      throwsA(isA<WatchCertificateException>()),
    );
  });

  test(
    'base64 satır sonları kanonik hale getirilir ve sertifika doğrulanır',
    () async {
      final s = service();
      final wrapped = base64Encode(_certificate(247, _watchKey))
          .replaceAllMapped(RegExp(r'.{1,60}'), (m) => '${m[0]}\n');
      calls.queuedCertificates.add(wrapped);
      final cert = await s.provision(vin: _vin, watchPublicKeyHex: _watchKey);
      expect(cert, isNot(contains('\n')));
      expect(base64Decode(cert), _certificate(247, _watchKey));
    },
  );

  test(
    'başka anahtara ait sertifika kabul edilmez ve kısa süre yeniden okunur',
    () async {
      final s = service();
      final wrong = _certificate(247, '04${'cd' * 64}');
      calls.queuedCertificates.addAll([
        base64Encode(wrong),
        base64Encode(wrong),
        base64Encode(wrong),
      ]);
      await expectLater(
        s.provision(vin: _vin, watchPublicKeyHex: _watchKey),
        throwsA(
          isA<WatchCertificateException>().having(
            (e) => e.message,
            'message',
            contains('adım: doğrulama'),
          ),
        ),
      );
      expect(
        calls.calls.where((c) => c.$2.endsWith('certificateGet')).length,
        3,
      );
      expect(waits.where((d) => d == const Duration(seconds: 2)).length, 2);
    },
  );
}

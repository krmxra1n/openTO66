import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/core/app_config.dart';
import 'package:opento66/src/digitalkey/app_certificate_loader.dart';
import 'package:opento66/src/digitalkey/certificate_service.dart';

// SENTETİK değerler (gerçek VIN/anahtar yok).
const String _vin = 'SENTETIKVIN000001';
const String _account = '123e4567-e89b-12d3-a456-426614174000';
const String _phonePub = 'sentetik-phone-public-key';

class _Recorder {
  final List<
    ({
      String method,
      String path,
      Map<String, String>? query,
      Map<String, dynamic>? body,
    })
  >
  calls = [];

  Map<String, dynamic>? response = <String, dynamic>{
    'certificateBase64': base64Encode(List<int>.generate(247, (i) => i % 256)),
    'resultEnum': 'Success',
    'resultIndex': 0,
  };

  Future<Map<String, dynamic>?> call(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, dynamic>? body,
  }) async {
    calls.add((method: method, path: path, query: query, body: body));
    return response;
  }
}

void main() {
  late _Recorder rec;
  late CertificateService service;
  late List<({String accountId, String vin})> phoneKeyCalls;

  setUp(() {
    rec = _Recorder();
    service = CertificateService(call: rec.call);
    phoneKeyCalls = [];
  });

  Future<String> getPublicKey(String accountId, String vin) async {
    phoneKeyCalls.add((accountId: accountId, vin: vin));
    return _phonePub;
  }

  test(
    'certificateGet yanıtındaki 247 baytlık sertifikayı 0x21 için döndürür',
    () async {
      final bytes = await loadBleAppCertificate(
        vin: _vin,
        accountId: _account,
        getPublicKey: getPublicKey,
        certificateService: service,
      );

      expect(bytes, hasLength(247));
      final call = rec.calls.single;
      expect(call.method, 'GET');
      expect(call.path, ApiPaths.fetchCertificate);
      expect(call.query, {
        'vin': _vin,
        'isOwner': 'true',
        'phonePublicKey': _phonePub,
      });
      expect(call.body, isNull);
      expect(phoneKeyCalls.single.accountId, _account);
      expect(phoneKeyCalls.single.vin, 'PhoneKey');
    },
  );

  test('sertifika yoksa açık StateError; 20 sn el sıkışma beklenmez', () async {
    rec.response = const <String, dynamic>{
      'resultEnum': 'Failure',
      'resultIndex': 1,
    };
    await expectLater(
      loadBleAppCertificate(
        vin: _vin,
        accountId: _account,
        getPublicKey: getPublicKey,
        certificateService: service,
      ),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('dijital anahtar yok'),
        ),
      ),
    );
  });

  test('telefon anahtarı okunamazsa açık StateError', () async {
    await expectLater(
      loadBleAppCertificate(
        vin: _vin,
        accountId: _account,
        getPublicKey: (_, _) async => throw StateError('yok'),
        certificateService: service,
      ),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('dijital anahtar yok'),
        ),
      ),
    );
    expect(rec.calls, isEmpty);
  });

  test('beklenmeyen sertifika uzunluğu / bozuk base64 reddedilir', () async {
    rec.response = <String, dynamic>{
      'certificateBase64': base64Encode(List<int>.filled(246, 1)),
      'resultEnum': 'Success',
      'resultIndex': 0,
    };
    await expectLater(
      loadBleAppCertificate(
        vin: _vin,
        accountId: _account,
        getPublicKey: getPublicKey,
        certificateService: service,
      ),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('247 bayt'),
        ),
      ),
    );

    rec.response = const <String, dynamic>{
      'certificateBase64': '!!!bozuk!!!',
      'resultEnum': 'Success',
      'resultIndex': 0,
    };
    await expectLater(
      loadBleAppCertificate(
        vin: _vin,
        accountId: _account,
        getPublicKey: getPublicKey,
        certificateService: service,
      ),
      throwsA(isA<StateError>()),
    );
  });
}

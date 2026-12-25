import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/core/app_config.dart';
import 'package:opento66/src/digitalkey/certificate_service.dart';

/// Çağrıları kaydeden sahte kimlikli çağrı (SENTETİK değerler).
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
  Map<String, dynamic>? response = <String, dynamic>{'ok': true};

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

const _fakeKey = 'sentetik-public-key';
const _fakeVin = 'SENTETIKVIN000001';

void main() {
  late _Recorder rec;
  late CertificateService service;

  setUp(() {
    rec = _Recorder();
    service = CertificateService(call: rec.call);
  });

  test(
    'listCertificates: GET + phonePublicKey sorgusu, "unverified" işaretli',
    () async {
      final r = await service.listCertificates(_fakeKey);
      final c = rec.calls.single;
      expect(c.method, 'GET');
      expect(c.path, ApiPaths.listCertificates);
      expect(c.query, {'phonePublicKey': _fakeKey});
      expect(c.body, isNull);
      expect(r.verified, isFalse);
      expect(r.endpoint, ApiPaths.listCertificates);
      expect(r.toString(), contains('doğrulanmadı'));
      expect(r.toString(), isNot(contains(_fakeKey)));
    },
  );

  test('fetchCertificate: vin/isOwner/phonePublicKey sorgusu', () async {
    final r = await service.fetchCertificate(
      vin: _fakeVin,
      isOwner: true,
      phonePublicKey: _fakeKey,
    );
    final c = rec.calls.single;
    expect(c.method, 'GET');
    expect(c.path, ApiPaths.fetchCertificate);
    expect(c.query, {
      'vin': _fakeVin,
      'isOwner': 'true',
      'phonePublicKey': _fakeKey,
    });
    expect(r.verified, isFalse);
  });

  test('requestCertificate: phonePublicKey SORGUDA, owner kısa sertifikası gövdede', () async {
    final r = await service.requestCertificate(
      phonePublicKey: _fakeKey,
      requestBody: buildCertificateRequest(
        vin: _fakeVin,
        shortCertificateBase64: 'SENTETIKSERIFIKA',
      ),
    );
    final c = rec.calls.single;
    expect(c.method, 'POST');
    expect(c.path, ApiPaths.requestCertificate);
    expect(c.query, {'phonePublicKey': _fakeKey});
    expect(c.body, {
      'vin': _fakeVin,
      'shortCertificateBase64': 'SENTETIKSERIFIKA',
      'isOwnerCertificate': true,
    });
    expect(c.body!.containsKey('phonePublicKey'), isFalse);
    expect(c.body!.containsKey('isOwner'), isFalse);
    expect(r.verified, isFalse);
    expect(UnverifiedResponse.warning, contains('DOĞRULANMADI'));
  });

  test('requestCertificate gövdesi isOwnerCertificate bayrağını korur', () {
    final body = buildCertificateRequest(
      vin: _fakeVin,
      shortCertificateBase64: 'KISA',
      isOwnerCertificate: false,
    );
    expect(body, {
      'vin': _fakeVin,
      'shortCertificateBase64': 'KISA',
      'isOwnerCertificate': false,
    });
    expect(body.containsKey('phonePublicKey'), isFalse);
    expect(
      () => buildCertificateRequest(vin: _fakeVin, shortCertificateBase64: ' '),
      throwsArgumentError,
    );
  });

  test('requestCertificate: boş gövde / boş anahtar reddedilir', () {
    expect(
      () => service.requestCertificate(
        phonePublicKey: _fakeKey,
        requestBody: <String, dynamic>{},
      ),
      throwsArgumentError,
    );
    expect(
      () => service.requestCertificate(
        phonePublicKey: ' ',
        requestBody: {'vin': _fakeVin},
      ),
      throwsArgumentError,
    );
    expect(rec.calls, isEmpty);
  });

  test(
    'publishPhoneRelation: publicKey SORGUDA, dört alan gövdede liste',
    () async {
      final r = await service.publishPhoneRelation(phonePublicKey: _fakeKey);
      final c = rec.calls.single;
      expect(c.method, 'POST');
      expect(c.path, ApiPaths.publishPhoneRelation);
      expect(c.query, {'publicKey': _fakeKey});
      expect(c.body, {
        'publicKey': [_fakeKey],
        'Platform': ['android'],
        'Language': ['tr'],
        'PushNotificationToken': [''],
      });
      expect(r.verified, isFalse);
      expect(r.endpoint, ApiPaths.publishPhoneRelation);
    },
  );

  test('publishPhoneRelation: platform/dil/token listeye girer, boş anahtar reddedilir', () async {
    await service.publishPhoneRelation(
      phonePublicKey: _fakeKey,
      platform: 'ios',
      language: 'en',
      pushNotificationToken: 'SENTETIKPUSH',
    );
    final c = rec.calls.single;
    expect(c.body, {
      'publicKey': [_fakeKey],
      'Platform': ['ios'],
      'Language': ['en'],
      'PushNotificationToken': ['SENTETIKPUSH'],
    });
    expect(
      () => service.publishPhoneRelation(phonePublicKey: ' '),
      throwsArgumentError,
    );
  });

  test('claimOwner: resmî biçim — tüm alanlar SORGUDA, gövde {}', () async {
    final r = await service.claimOwner(ownerPublicKey: _fakeKey, vin: _fakeVin);
    final c = rec.calls.single;
    expect(c.method, 'POST');
    expect(c.path, ApiPaths.claimOwner);
    expect(c.query, {
      'ownerPublicKey': _fakeKey,
      'vin': _fakeVin,
      'overwritePhoneRelation': 'false',
    });
    expect(c.body, isEmpty);
    expect(r.verified, isFalse);
  });

  test('claimOwner: overwritePhoneRelation=true sorguda', () async {
    await service.claimOwner(
      ownerPublicKey: _fakeKey,
      vin: _fakeVin,
      overwritePhoneRelation: true,
    );
    final c = rec.calls.single;
    expect(c.method, 'POST');
    expect(c.path, ApiPaths.claimOwner);
    expect(c.query, {
      'ownerPublicKey': _fakeKey,
      'vin': _fakeVin,
      'overwritePhoneRelation': 'true',
    });
    expect(c.body, isEmpty);
  });

  test('boş parametre ArgumentError; mesajda değer sızmaz', () {
    expect(() => service.listCertificates(' '), throwsArgumentError);
    expect(
      () => service.claimOwner(ownerPublicKey: '', vin: _fakeVin),
      throwsArgumentError,
    );
    expect(rec.calls, isEmpty);
  });

  test('yanıt null → data null, yine unverified', () async {
    rec.response = null;
    final r = await service.listCertificates(_fakeKey);
    expect(r.data, isNull);
    expect(r.verified, isFalse);
  });
}

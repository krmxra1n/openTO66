import 'dart:convert';
import 'dart:typed_data';

import 'package:convert/convert.dart' show hex;
import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/core/app_config.dart';
import 'package:opento66/src/digitalkey/blockers.dart';
import 'package:opento66/src/digitalkey/certificate_dates.dart';
import 'package:opento66/src/digitalkey/certificate_service.dart';
import 'package:opento66/src/digitalkey/provisioning_controller.dart';
import 'package:opento66/src/digitalkey/provisioning_models.dart';
import 'package:opento66/src/secure_key/secure_key_models.dart';

// SENTETİK değerler (gerçek VIN/anahtar/kullanıcı yok).
const String _vin = 'SENTETIKVIN000001';
const String _account = '123e4567-e89b-12d3-a456-426614174000';
final String _phonePub = '04${'11' * 64}';
final String _ownerPub = '04${'22' * 64}';
final String _signatureHex = 'cd' * 64;

const ProvisioningConsent _step = ProvisioningConsent(stepConfirmed: true);

const Map<String, dynamic> _success = <String, dynamic>{
  'timeToWaitBeforeFetch': 'PT0S',
  'resultEnum': 'Success',
  'resultIndex': 0,
};

const Map<String, dynamic> _overwriteDetection = <String, dynamic>{
  'resultEnum': 'OverwriteDetection',
  'resultIndex': 3,
};

const Map<String, dynamic> _phoneRelationUpdated = <String, dynamic>{
  'resultEnum': 'Updated',
  'resultIndex': 2,
};

final Uint8List _expectedOwnerPayload = () {
  final b = BytesBuilder(copy: false)
    ..addByte(0x01)
    ..add(hex.decode(_account.replaceAll('-', '')))
    ..add(ascii.encode(_vin))
    ..add(<int>[44, 17, 21, 12, 0xea, 0x07]) // 2026-12-21 17:44 UTC
    ..add(<int>[44, 17, 21, 12, 0xeb, 0x07]) // 2027-12-21 17:44 UTC
    ..add(const <int>[1, 1, 1, 1, 1, 0, 0, 0])
    ..add(hex.decode(_ownerPub));
  return b.toBytes();
}();

String get _expectedOwnerShortCert =>
    base64Encode(<int>[..._expectedOwnerPayload, ...hex.decode(_signatureHex)]);

class _RecordedCall {
  const _RecordedCall(this.method, this.path, this.query, this.body);

  final String method;
  final String path;
  final Map<String, String>? query;
  final Map<String, dynamic>? body;
}

/// Sahte AuthedJsonCall: uçları ve çağrı biçimlerini kaydeder.
class _FakeApi {
  final List<_RecordedCall> calls = <_RecordedCall>[];

  /// Claim sırayla tüketilir; boşsa Success döner.
  List<Map<String, dynamic>> claimResponses = <Map<String, dynamic>>[_success];
  Map<String, dynamic> phoneRelationResponse = _phoneRelationUpdated;
  Map<String, dynamic> createResponse = _success;
  Map<String, dynamic> getResponse = <String, dynamic>{
    'certificateBase64': 'SENTETIKCERT',
    'shortCertificateBase64': 'KISA',
    'resultEnum': 'Success',
    'resultIndex': 0,
  };

  Future<Map<String, dynamic>?> call(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, dynamic>? body,
  }) async {
    calls.add(_RecordedCall(method, path, query, body));
    if (path.endsWith('ownerClaim')) {
      if (claimResponses.isEmpty) return _success;
      return claimResponses.removeAt(0);
    }
    if (path.endsWith('phoneRelation')) {
      return phoneRelationResponse;
    }
    if (path.endsWith('certificateCreate')) return createResponse;
    if (path.endsWith('certificateGet')) return getResponse;
    return const <String, dynamic>{'ok': true};
  }
}

class _Harness {
  _Harness({this.pairVehicle}) {
    controller = ProvisioningController(
      isEnabled: () => true,
      accountId: _account,
      vin: _vin,
      generateKeystore: (account, vin) async {
        generatedVins.add(vin);
        return true;
      },
      getPublicKey: (account, vin) async {
        pubVins.add(vin);
        if (vin == _vin && ownerKeyError != null) throw ownerKeyError!;
        return vin == 'PhoneKey' ? _phonePub : _ownerPub;
      },
      signMsg: (data, account, vin) async {
        signedData = Uint8List.fromList(data);
        signedAccount = account;
        signedVin = vin;
        return _signatureHex;
      },
      certificateService: CertificateService(call: api.call),
      pairVehicle: pairVehicle,
      wait: (_) async {},
      now: () => now,
    );
  }

  final Future<String> Function()? pairVehicle;
  DateTime now = DateTime.utc(2026, 12, 21, 17, 44);
  SecureKeyException? ownerKeyError;
  final _FakeApi api = _FakeApi();
  final List<String> generatedVins = <String>[];
  final List<String> pubVins = <String>[];
  Uint8List? signedData;
  String? signedAccount;
  String? signedVin;
  late final ProvisioningController controller;

  ProvisioningConsent get fullConsent =>
      ProvisioningConsent.acknowledgeAll(controller.state.blockers);

  ProvisioningConsent get fullConsentWithoutClaimAck {
    final all = fullConsent;
    return ProvisioningConsent(
      stepConfirmed: true,
      acknowledgedBlockerIds: all.acknowledgedBlockerIds
          .where((id) => id != BlockerIds.claimChangesOwnership)
          .toSet(),
    );
  }

  Future<void> ready() async {
    await controller.generateKey(consent: _step);
    await controller.getPublicKey(consent: _step);
  }

  Future<void> ownerCertificate() async {
    await ready();
    await controller.createOwnerCertificate(consent: fullConsent);
  }

  Future<void> claimed() async {
    await ownerCertificate();
    await controller.claimOwnership(consent: fullConsent);
  }

  List<_RecordedCall> callsFor(String suffix) =>
      api.calls.where((c) => c.path.endsWith(suffix)).toList(growable: false);
}

void main() {
  late _Harness h;

  setUp(() => h = _Harness());
  tearDown(() => h.controller.dispose());

  test(
    'yeniden açılan uygulama owner kısa sertifikasını yerelde üretir',
    () async {
      // Kurulum adımlarının hiçbiri çalışmadı: bellek boş, anahtarlar cihazda.
      final first = await h.controller.ownerShortCertificateForSharing();
      expect(first, _expectedOwnerShortCert);
      expect(h.signedVin, _vin);
      expect(h.signedAccount, _account);
      expect(h.generatedVins, isEmpty);
      expect(h.api.calls, isEmpty);
      expect(h.controller.state.completedSteps, isEmpty);

      h.signedData = null;
      expect(await h.controller.ownerShortCertificateForSharing(), first);
      expect(h.signedData, isNull, reason: 'İkinci kez imza atılmaz');

      // Aylarca açık kalan uygulama eski tarihli kopyayı kullanmaz; yenileme
      // ise her zaman bugünün tarihini ister.
      h.now = DateTime.utc(2027, 3, 25, 9);
      final later = await h.controller.ownerShortCertificateForSharing();
      expect(
        CertificateDates.read(base64Decode(later!))!.issuedAt,
        DateTime.utc(2027, 3, 25, 9),
      );
      h.now = DateTime.utc(2027, 3, 25, 9, 5);
      final fresh = await h.controller.ownerShortCertificateForSharing(
        fresh: true,
      );
      expect(
        CertificateDates.read(base64Decode(fresh!))!.expiresAt,
        DateTime.utc(2028, 3, 25, 9, 5),
      );
    },
  );

  test('owner anahtarı yoksa üretilmez, null döner', () async {
    h.ownerKeyError = const SecureKeyException(
      code: 'key_not_found',
      message: 'yok',
    );
    expect(await h.controller.ownerShortCertificateForSharing(), isNull);
    expect(h.generatedVins, isEmpty);
    expect(h.api.calls, isEmpty);
  });

  test(
    'watch kısa sertifikası watch anahtarını taşır, owner ile imzalanır',
    () async {
      final watchPub = '04${'33' * 64}';
      final cert = await h.controller.watchShortCertificateForSharing(watchPub);
      expect(cert, isNotNull);
      final bytes = base64Decode(cert!);
      expect(bytes, hasLength(183));
      final payload = bytes.sublist(0, 119);
      expect(payload.sublist(0, 54), _expectedOwnerPayload.sublist(0, 54));
      expect(payload.sublist(54), hex.decode(watchPub));
      expect(bytes.sublist(119), hex.decode(_signatureHex));
      expect(h.signedData, payload);
      expect(h.signedVin, _vin);
      expect(h.signedAccount, _account);
      expect(h.generatedVins, isEmpty);
      expect(h.api.calls, isEmpty);

      // Owner kısa sertifikası ve önbelleği bundan etkilenmez.
      expect(
        await h.controller.ownerShortCertificateForSharing(),
        _expectedOwnerShortCert,
      );
      expect(
        await h.controller.watchShortCertificateForSharing('bozuk'),
        isNull,
      );
    },
  );

  test('iki ayrı anahtar: telefon PhoneKey, owner VIN alias', () async {
    await h.ready();

    expect(h.generatedVins, <String>['PhoneKey', _vin]);
    expect(h.pubVins, <String>['PhoneKey', _vin]);
    final s = h.controller.state;
    expect(s.phonePublicKeyMasked, isNotNull);
    expect(s.ownerPublicKeyMasked, isNotNull);
    expect(s.phonePublicKeyMasked, isNot(s.ownerPublicKeyMasked));
    expect(s.completedSteps, contains(ProvisioningStep.gettingPublicKey));
  });

  test(
    'owner kısa sertifikası YEREL: 119B gövde + 64B imza, sunucu çağrısı yok',
    () async {
      await h.ready();
      await h.controller.createOwnerCertificate(consent: h.fullConsent);

      expect(h.api.calls, isEmpty);
      expect(h.signedData, _expectedOwnerPayload);
      expect(h.signedData!.length, 119);
      expect(h.signedAccount, _account);
      expect(h.signedVin, _vin);
      expect(_signatureHex.length, 128);
      expect(h.expectedShortCertBytesLength, 183);

      final s = h.controller.state;
      expect(
        s.completedSteps,
        contains(ProvisioningStep.creatingOwnerCertificate),
      );
      expect(s.message, contains('119B gövde'));
      expect(s.message, contains('64B owner imzası'));
      expect(s.message, contains('183B'));
      expect(s.message, isNot(contains(_ownerPub)));
      expect(s.message, isNot(contains(_phonePub)));
      expect(s.toString(), isNot(contains(_ownerPub)));
    },
  );

  test('claim ack YOKKEN çağrı YAPILMAZ (blokta)', () async {
    await h.ownerCertificate();
    final before = h.api.calls.length;
    await h.controller.claimOwnership(consent: h.fullConsentWithoutClaimAck);

    expect(h.api.calls.length, before);
    expect(h.callsFor('ownerClaim'), isEmpty);
    expect(h.controller.state.step, ProvisioningStep.blocked);
    expect(h.controller.state.blockedAt, ProvisioningStep.claimingOwnership);
    expect(
      h.controller.state.message,
      contains(BlockerIds.claimChangesOwnership),
    );
  });

  test(
    'claim resmî sıra: overwrite=false → OverwriteDetection → true → Success',
    () async {
      h.api.claimResponses = <Map<String, dynamic>>[
        _overwriteDetection,
        _success,
      ];
      await h.ownerCertificate();
      await h.controller.claimOwnership(consent: h.fullConsent);

      final calls = h.callsFor('ownerClaim');
      expect(calls, hasLength(2));
      expect(calls[0].method, 'POST');
      expect(calls[0].path, ApiPaths.claimOwner);
      expect(calls[0].query, {
        'ownerPublicKey': _ownerPub,
        'vin': _vin,
        'overwritePhoneRelation': 'false',
      });
      expect(calls[0].body, isEmpty);
      expect(calls[1].query, {
        'ownerPublicKey': _ownerPub,
        'vin': _vin,
        'overwritePhoneRelation': 'true',
      });
      expect(calls[1].body, isEmpty);

      final s = h.controller.state;
      expect(s.completedSteps, contains(ProvisioningStep.claimingOwnership));
      expect(s.message, contains('OverwriteDetection'));
      expect(s.message, contains('Success(0)'));
      expect(s.message, contains('HTTP 200'));
    },
  );

  test('claim ilk çağrı Success ise ikinci çağrı yok', () async {
    h.api.claimResponses = <Map<String, dynamic>>[_success];
    await h.ownerCertificate();
    await h.controller.claimOwnership(consent: h.fullConsent);

    final calls = h.callsFor('ownerClaim');
    expect(calls, hasLength(1));
    expect(calls.single.query!['overwritePhoneRelation'], 'false');
    expect(
      h.controller.state.completedSteps,
      contains(ProvisioningStep.claimingOwnership),
    );
  });

  test('claim RelationAlreadyExists ilerlemeyi engellemez', () async {
    h.api.claimResponses = <Map<String, dynamic>>[
      <String, dynamic>{
        'resultEnum': 'RelationAlreadyExists',
        'resultIndex': 2,
      },
    ];
    await h.ownerCertificate();
    await h.controller.claimOwnership(consent: h.fullConsent);

    expect(h.callsFor('ownerClaim'), hasLength(1));
    final s = h.controller.state;
    expect(s.completedSteps, contains(ProvisioningStep.claimingOwnership));
    expect(s.message, contains('RelationAlreadyExists'));
    expect(s.message, contains('zaten vardı'));
  });

  test('claim Failure(2) → tek çağrı, hata; otomatik retry yok', () async {
    h.api.claimResponses = <Map<String, dynamic>>[
      <String, dynamic>{
        'resultEnum': 'Failure',
        'resultIndex': 2,
        'message': 'İlişki kurulamadı $_vin $_ownerPub',
      },
    ];
    await h.ownerCertificate();
    await h.controller.claimOwnership(consent: h.fullConsent);

    expect(h.callsFor('ownerClaim'), hasLength(1));
    final s = h.controller.state;
    expect(s.step, ProvisioningStep.error);
    expect(s.message, contains('Failure(2)'));
    expect(s.message, contains('HTTP 200'));
    for (final text in [s.message!, s.serverMessage ?? '', s.toString()]) {
      expect(text, isNot(contains(_vin)));
      expect(text, isNot(contains(_ownerPub)));
      expect(text, isNot(contains(_phonePub)));
    }
    expect(
      s.completedSteps,
      isNot(contains(ProvisioningStep.claimingOwnership)),
    );
  });

  test('claim OverwriteDetection sonrası Failure → iki çağrı, hata', () async {
    h.api.claimResponses = <Map<String, dynamic>>[
      _overwriteDetection,
      <String, dynamic>{
        'resultEnum': 'Failure',
        'resultIndex': 2,
        'message': 'Overwrite reddedildi',
      },
    ];
    await h.ownerCertificate();
    await h.controller.claimOwnership(consent: h.fullConsent);

    expect(h.callsFor('ownerClaim'), hasLength(2));
    final s = h.controller.state;
    expect(s.step, ProvisioningStep.error);
    expect(s.message, contains('OverwriteDetection'));
    expect(s.message, contains('Failure(2)'));
    expect(
      s.completedSteps,
      isNot(contains(ProvisioningStep.claimingOwnership)),
    );
  });

  test('certificateCreate: owner kısa sertifikası gövdede, certificateGet isOwner=true', () async {
    await h.claimed();
    await h.controller.requestCertificate(consent: h.fullConsent);

    final calls = h.api.calls;
    expect(calls, hasLength(4)); // claim + telefon ilişkisi + create + get
    expect(calls[0].path, ApiPaths.claimOwner);
    final relation = calls[1];
    expect(relation.method, 'POST');
    expect(relation.path, ApiPaths.publishPhoneRelation);
    expect(relation.query, {'publicKey': _phonePub});
    expect(relation.body, {
      'publicKey': [_phonePub],
      'Platform': ['android'],
      'Language': ['tr'],
      'PushNotificationToken': [''],
    });
    final create = calls[2];
    expect(create.method, 'POST');
    expect(create.path, ApiPaths.requestCertificate);
    expect(create.query, {'phonePublicKey': _phonePub});
    expect(create.body, {
      'vin': _vin,
      'shortCertificateBase64': _expectedOwnerShortCert,
      'isOwnerCertificate': true,
    });
    expect(create.body!.containsKey('phonePublicKey'), isFalse);
    expect(create.body!.containsKey('isOwner'), isFalse);

    final get = calls[3];
    expect(get.method, 'GET');
    expect(get.path, ApiPaths.fetchCertificate);
    expect(get.query, {
      'vin': _vin,
      'isOwner': 'true',
      'phonePublicKey': _phonePub,
    });

    final s = h.controller.state;
    expect(s.step, ProvisioningStep.done);
    expect(s.certificateResponseReceived, isTrue);
    expect(
      s.completedSteps,
      containsAll(<ProvisioningStep>[
        ProvisioningStep.creatingOwnerCertificate,
        ProvisioningStep.claimingOwnership,
        ProvisioningStep.creatingCertificate,
      ]),
    );
    expect(
      s.message,
      startsWith(
        '[telefon ilişkisi: Updated] sertifika alındı '
        '(shortCert len=4, cert len=12)',
      ),
    );
    expect(s.message, contains('Success(0)'));
    expect(s.message, isNot(contains('SENTETIKCERT')));
    expect(s.toString(), isNot(contains('SENTETIKCERT')));
    expect(s.toString(), isNot(contains(_expectedOwnerShortCert)));
  });

  test('phoneRelation Failure → certificateCreate yok', () async {
    h.api.phoneRelationResponse = <String, dynamic>{
      'resultEnum': 'Failure',
      'resultIndex': 5,
    };
    await h.claimed();
    await h.controller.requestCertificate(consent: h.fullConsent);

    expect(h.api.calls, hasLength(2)); // claim + telefon ilişkisi
    expect(h.api.calls.last.path, ApiPaths.publishPhoneRelation);
    expect(
      h.api.calls.where((c) => c.path.endsWith('certificateCreate')),
      isEmpty,
    );
    final s = h.controller.state;
    expect(s.step, ProvisioningStep.error);
    expect(s.message, contains('Telefon ilişkisi'));
    expect(s.message, contains('Failure(5)'));
    expect(s.certificateResponseReceived, isFalse);
  });

  test('certificateCreate Failure(2) → hata, certificateGet yok', () async {
    h.api.createResponse = <String, dynamic>{
      'timeToWaitBeforeFetch': 'PT0S',
      'resultEnum': 'Failure',
      'resultIndex': 2,
      'message': 'Owner sertifikası reddedildi $_vin',
    };
    await h.claimed();
    await h.controller.requestCertificate(consent: h.fullConsent);

    final calls = h.api.calls;
    expect(calls, hasLength(3)); // claim + telefon ilişkisi + create
    expect(calls.where((c) => c.path.endsWith('certificateGet')), isEmpty);
    final s = h.controller.state;
    expect(s.step, ProvisioningStep.error);
    expect(s.message, contains('Failure(2)'));
    expect(s.message, contains('HTTP 200'));
    expect(s.certificateResponseReceived, isFalse);
    expect(
      s.completedSteps,
      isNot(contains(ProvisioningStep.creatingCertificate)),
    );
    expect(s.message, isNot(contains(_vin)));
    expect(s.toString(), isNot(contains(_phonePub)));
  });

  test('BLE eşleştirme callback çağrılır ve sunucu çağrısı yapmaz', () async {
    var called = false;
    final p = _Harness(
      pairVehicle: () async {
        called = true;
        return 'Araç bağlantısı kuruldu; VIN son 6 hane onaylandı.';
      },
    );
    addTearDown(p.controller.dispose);
    await p.ready();
    await p.controller.pairVehicle(consent: _step);

    expect(called, isTrue);
    expect(p.api.calls, isEmpty);
    expect(
      p.controller.state.completedSteps,
      contains(ProvisioningStep.pairingVehicle),
    );
    expect(p.controller.state.message, contains('Araç bağlantısı'));
  });

  test(
    'BLE eşleştirme başarısız olsa da sonraki adımlar kilitlenmez',
    () async {
      final p = _Harness(
        pairVehicle: () async =>
            throw const VehiclePairingException('Araç bulunamadı.'),
      );
      addTearDown(p.controller.dispose);
      await p.ready();
      await p.controller.pairVehicle(consent: _step);

      expect(p.controller.state.step, ProvisioningStep.error);
      expect(
        p.controller.state.completedSteps,
        isNot(contains(ProvisioningStep.pairingVehicle)),
      );
      await p.controller.createOwnerCertificate(consent: p.fullConsent);
      expect(
        p.controller.state.completedSteps,
        contains(ProvisioningStep.creatingOwnerCertificate),
      );
      expect(p.api.calls, isEmpty);
    },
  );
}

extension on _Harness {
  int get expectedShortCertBytesLength =>
      base64Decode(_expectedOwnerShortCert).length;
}

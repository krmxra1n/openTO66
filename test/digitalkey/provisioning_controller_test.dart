import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/core/app_config.dart';
import 'package:opento66/src/digitalkey/blockers.dart';
import 'package:opento66/src/digitalkey/certificate_service.dart';
import 'package:opento66/src/digitalkey/provisioning_controller.dart';
import 'package:opento66/src/digitalkey/provisioning_models.dart';
import 'package:opento66/src/secure_key/secure_key_models.dart';

// SENTETİK değerler (gerçek VIN/anahtar kullanıcı yok).
const String _vin = 'SENTETIKVIN000001';
const String _account = '123e4567-e89b-12d3-a456-426614174000';
final String _phonePub = '04${'11' * 64}';
final String _ownerPub = '04${'22' * 64}';

const ProvisioningConsent _stepOnly = ProvisioningConsent(stepConfirmed: true);

const Map<String, dynamic> _createSuccess = <String, dynamic>{
  'timeToWaitBeforeFetch': 'PT3S',
  'resultEnum': 'Success',
  'resultIndex': 0,
};

const Map<String, dynamic> _claimSuccess = <String, dynamic>{
  'resultEnum': 'Success',
  'resultIndex': 0,
};

const Map<String, dynamic> _phoneRelationUpdated = <String, dynamic>{
  'resultEnum': 'Updated',
  'resultIndex': 2,
};

const Map<String, dynamic> _getSuccess = <String, dynamic>{
  'certificateBase64': 'SENTETIKCERT',
  'shortCertificateBase64': 'KISA',
  'resultEnum': 'Success',
  'resultIndex': 0,
};

class _Harness {
  _Harness({
    this.enabled = true,
    String? phoneKeyOverride,
    String? ownerKeyOverride,
    this.generateThrowsKeyExists = false,
    String? signatureHexOverride,
    this.signError,
    this.phoneRelationResponse = _phoneRelationUpdated,
    this.createResponse = _createSuccess,
    this.getResponse = _getSuccess,
  }) : phoneKey = phoneKeyOverride ?? _defaultPhoneKey,
       ownerKey = ownerKeyOverride ?? _defaultOwnerKey,
       signatureHex = signatureHexOverride ?? _defaultSignatureHex {
    final service = CertificateService(
      call: (method, path, {query, body}) async {
        apiCalls.add('$method $path');
        queries.add(query);
        bodies.add(body);
        if (path.endsWith('ownerClaim')) return _claimSuccess;
        if (path.endsWith('phoneRelation')) {
          return phoneRelationResponse;
        }
        if (path.endsWith('certificateCreate')) return createResponse;
        if (path.endsWith('certificateGet')) return getResponse;
        return const <String, dynamic>{'ok': true};
      },
    );
    controller = ProvisioningController(
      isEnabled: () => enabled,
      accountId: _account,
      vin: _vin,
      generateKeystore: (account, vin) async {
        generateCalls.add(vin);
        if (generateThrowsKeyExists) {
          throw const SecureKeyException(
            code: SecureKeyErrorCodes.keyExists,
            message: 'Anahtar zaten var.',
          );
        }
        return true;
      },
      getPublicKey: (account, vin) async {
        pubKeyCalls.add(vin);
        return vin == _phoneKeyVin ? phoneKey : ownerKey;
      },
      signMsg: (data, account, vin) async {
        signedDataLengths.add(data.length);
        if (signError != null) throw signError!;
        return signatureHex;
      },
      certificateService: service,
      wait: (d) async => waits.add(d),
      now: () => DateTime.utc(2026, 12, 21, 17, 44),
    );
  }

  static const String _phoneKeyVin = 'PhoneKey';
  static final String _defaultPhoneKey = '04${'11' * 64}';
  static final String _defaultOwnerKey = '04${'22' * 64}';
  static final String _defaultSignatureHex = 'ab' * 64;

  final bool enabled;
  final String phoneKey;
  final String ownerKey;
  final bool generateThrowsKeyExists;
  final String signatureHex;
  final Object? signError;
  final Map<String, dynamic>? phoneRelationResponse;
  final Map<String, dynamic>? createResponse;
  final Map<String, dynamic>? getResponse;

  final List<String> generateCalls = <String>[];
  final List<String> pubKeyCalls = <String>[];
  final List<int> signedDataLengths = <int>[];
  final List<Duration> waits = <Duration>[];
  final List<Map<String, String>?> queries = <Map<String, String>?>[];
  final List<Map<String, dynamic>?> bodies = <Map<String, dynamic>?>[];
  final List<String> apiCalls = <String>[];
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
    await controller.generateKey(consent: _stepOnly);
    await controller.getPublicKey(consent: _stepOnly);
  }

  Future<void> ownerCertificate() async {
    await ready();
    await controller.createOwnerCertificate(consent: fullConsent);
  }

  Future<void> claimed() async {
    await ownerCertificate();
    await controller.claimOwnership(consent: fullConsent);
  }
}

void main() {
  test('bayrak kapalıyken hiçbir adım başlamaz', () async {
    final h = _Harness(enabled: false);
    addTearDown(h.controller.dispose);
    await h.controller.generateKey(consent: h.fullConsent);

    expect(h.generateCalls, isEmpty);
    expect(h.controller.state.step, ProvisioningStep.blocked);
    expect(h.controller.state.blockedAt, ProvisioningStep.generatingKey);
    expect(
      h.controller.state.blockers.map((b) => b.id),
      contains(BlockerIds.featureFlagDisabled),
    );
    expect(h.controller.state.completedSteps, isEmpty);
  });

  test('onaysız (stepConfirmed=false) ilerlemez', () async {
    final h = _Harness();
    addTearDown(h.controller.dispose);
    await h.controller.generateKey(); // ProvisioningConsent.none

    expect(h.generateCalls, isEmpty);
    expect(h.controller.state.step, ProvisioningStep.idle);
    expect(
      h.controller.state.awaitingConsentFor,
      ProvisioningStep.generatingKey,
    );
    expect(h.controller.state.completedSteps, isEmpty);
  });

  test('sıra denetimi: önceki adım olmadan sonraki çalışmaz', () async {
    final h = _Harness();
    addTearDown(h.controller.dispose);
    await h.controller.getPublicKey(consent: _stepOnly);
    expect(h.pubKeyCalls, isEmpty);
    expect(h.controller.state.step, ProvisioningStep.blocked);
  });

  test(
    'blocker\'lar state\'e düşer ve onaysız owner kısa sertifikası çağrılmaz',
    () async {
      final h = _Harness();
      addTearDown(h.controller.dispose);
      await h.ready();

      expect(h.controller.state.phonePublicKeyMasked, isNotNull);
      expect(h.controller.state.ownerPublicKeyMasked, isNotNull);
      expect(
        h.controller.state.phonePublicKeyMasked,
        isNot(contains(_phonePub)),
      );
      expect(
        h.controller.state.ownerPublicKeyMasked,
        isNot(contains(_ownerPub)),
      );

      // Adım onayı var ama blocker onayı YOK; signMsg çağrılmamalı.
      await h.controller.createOwnerCertificate(consent: _stepOnly);

      expect(h.signedDataLengths, isEmpty);
      expect(h.controller.state.step, ProvisioningStep.blocked);
      expect(
        h.controller.state.blockedAt,
        ProvisioningStep.creatingOwnerCertificate,
      );

      final ids = h.controller.state.blockers.map((b) => b.id).toSet();
      expect(
        ids,
        containsAll(<String>[
          BlockerIds.signedData0x21,
          BlockerIds.thirdPartyBackendPermission,
          BlockerIds.phoneKeyInvalidatesOthers,
          BlockerIds.certificateRequestSchema,
          BlockerIds.deviceIntegrity, // Android varsayılan
          BlockerIds.claimChangesOwnership,
        ]),
      );
      expect(ids, isNot(contains(BlockerIds.iosSecureEnclave)));
      expect(
        h.controller.state.message,
        contains(BlockerIds.phoneKeyInvalidatesOthers),
      );
    },
  );

  test(
    'iki anahtar ayrı alias ile okunur; mevcut anahtarlar korunur',
    () async {
      final h = _Harness(generateThrowsKeyExists: true);
      addTearDown(h.controller.dispose);
      await h.controller.generateKey(consent: _stepOnly);
      expect(h.controller.state.message, contains('mevcut'));
      await h.controller.getPublicKey(consent: _stepOnly);

      expect(h.generateCalls, <String>['PhoneKey', _vin]);
      expect(h.pubKeyCalls, <String>['PhoneKey', _vin]);
      expect(
        h.controller.state.completedSteps,
        containsAll(<ProvisioningStep>[
          ProvisioningStep.generatingKey,
          ProvisioningStep.gettingPublicKey,
        ]),
      );
    },
  );

  test('geçersiz telefon public key biçimi error durumuna düşer', () async {
    final h = _Harness(phoneKeyOverride: 'kısa');
    addTearDown(h.controller.dispose);
    await h.ready();
    expect(h.controller.state.step, ProvisioningStep.error);
    expect(h.controller.state.phonePublicKeyMasked, isNull);
  });

  test('geçersiz owner public key biçimi error durumuna düşer', () async {
    final h = _Harness(ownerKeyOverride: 'kısa');
    addTearDown(h.controller.dispose);
    await h.ready();
    expect(h.controller.state.step, ProvisioningStep.error);
    expect(h.controller.state.ownerPublicKeyMasked, isNull);
    expect(
      h.controller.state.completedSteps,
      isNot(contains(ProvisioningStep.gettingPublicKey)),
    );
  });

  test(
    'owner kısa sertifikası: 119B gövde imzalanır, 64B imza eklenir',
    () async {
      final h = _Harness();
      addTearDown(h.controller.dispose);
      await h.ready();
      await h.controller.createOwnerCertificate(consent: h.fullConsent);
      expect(h.signedDataLengths, <int>[119]);
      expect(h.apiCalls, isEmpty);
      expect(
        h.controller.state.completedSteps,
        contains(ProvisioningStep.creatingOwnerCertificate),
      );
      expect(h.controller.state.message, contains('183B')); // 119+64
    },
  );

  test(
    'owner imzası 128 hex değilse error; kısa sertifika oluşturulmaz',
    () async {
      final h = _Harness(signatureHexOverride: 'abc');
      addTearDown(h.controller.dispose);
      await h.ready();
      await h.controller.createOwnerCertificate(consent: h.fullConsent);

      expect(h.controller.state.step, ProvisioningStep.error);
      expect(h.controller.state.message, contains('128 karakter'));
      expect(
        h.controller.state.completedSteps,
        isNot(contains(ProvisioningStep.creatingOwnerCertificate)),
      );
      expect(h.apiCalls, isEmpty);
    },
  );

  test('signMsg hata verirse error; sunucu çağrısı yapılmaz', () async {
    final h = _Harness(
      signError: const SecureKeyException(
        code: SecureKeyErrorCodes.keyNotFound,
        message: 'Owner anahtarı yok.',
      ),
    );
    addTearDown(h.controller.dispose);
    await h.ready();
    await h.controller.createOwnerCertificate(consent: h.fullConsent);

    expect(h.controller.state.step, ProvisioningStep.error);
    expect(h.controller.state.message, contains('Owner anahtarı yok'));
    expect(h.apiCalls, isEmpty);
  });

  test(
    'claim için ayrı sahiplik-değişikliği onayı yoksa çağrı YAPILMAZ',
    () async {
      final h = _Harness();
      addTearDown(h.controller.dispose);
      await h.ownerCertificate();
      await h.controller.claimOwnership(consent: h.fullConsentWithoutClaimAck);

      expect(h.apiCalls, isEmpty);
      expect(h.controller.state.step, ProvisioningStep.blocked);
      expect(h.controller.state.blockedAt, ProvisioningStep.claimingOwnership);
      expect(
        h.controller.state.message,
        contains(BlockerIds.claimChangesOwnership),
      );
    },
  );

  test('owner kısa sertifikası tamamlanmadan claim çalışmaz', () async {
    final h = _Harness();
    addTearDown(h.controller.dispose);
    await h.ready();
    await h.controller.claimOwnership(consent: h.fullConsent);

    expect(h.apiCalls, isEmpty);
    expect(h.controller.state.step, ProvisioningStep.blocked);
    expect(h.controller.state.message, contains('creatingOwnerCertificate'));
  });

  test('claim tamamlanmadan sunucu sertifikası çalışmaz', () async {
    final h = _Harness();
    addTearDown(h.controller.dispose);
    await h.ownerCertificate();
    await h.controller.requestCertificate(consent: h.fullConsent);

    expect(h.apiCalls, isEmpty);
    expect(h.controller.state.step, ProvisioningStep.blocked);
    expect(h.controller.state.message, contains('claimingOwnership'));
  });

  test('claim 200 sonrası certificateCreate (owner kısa sertifikası) ve certificateGet', () async {
    final h = _Harness();
    addTearDown(h.controller.dispose);
    await h.claimed();
    expect(h.apiCalls, <String>['POST ${ApiPaths.claimOwner}']);
    expect(
      h.controller.state.completedSteps,
      contains(ProvisioningStep.claimingOwnership),
    );

    await h.controller.requestCertificate(consent: h.fullConsent);

    expect(h.apiCalls, <String>[
      'POST ${ApiPaths.claimOwner}',
      'POST ${ApiPaths.publishPhoneRelation}',
      'POST ${ApiPaths.requestCertificate}',
      'GET ${ApiPaths.fetchCertificate}',
    ]);
    // Claim resmî biçim: tüm alanlar sorguda, gövde {}.
    expect(h.queries[0], {
      'ownerPublicKey': _ownerPub,
      'vin': _vin,
      'overwritePhoneRelation': 'false',
    });
    expect(h.bodies[0], isEmpty);
    // Telefon ilişkisi: publicKey SORGUDA; dört alan da gövdede liste.
    expect(h.queries[1], {'publicKey': _phonePub});
    expect(h.bodies[1], {
      'publicKey': [_phonePub],
      'Platform': ['android'],
      'Language': ['tr'],
      'PushNotificationToken': [''],
    });
    // certificateCreate: telefon anahtarı sorguda, owner kısa sertifikası gövdede.
    expect(h.queries[2], {'phonePublicKey': _phonePub});
    expect(h.bodies[2]!.containsKey('vin'), isTrue);
    expect(h.bodies[2]!.containsKey('shortCertificateBase64'), isTrue);
    expect(h.bodies[2]!['isOwnerCertificate'], isTrue);
    expect(h.bodies[2]!.containsKey('isOwner'), isFalse);
    expect(h.bodies[2]!.containsKey('phonePublicKey'), isFalse);
    expect(h.queries[3], {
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
  });

  test('phoneRelation Failure → certificateCreate çağrılmaz', () async {
    final h = _Harness(
      phoneRelationResponse: const <String, dynamic>{
        'resultEnum': 'Failure',
        'resultIndex': 4,
      },
    );
    addTearDown(h.controller.dispose);
    await h.claimed();
    await h.controller.requestCertificate(consent: h.fullConsent);

    expect(h.apiCalls, <String>[
      'POST ${ApiPaths.claimOwner}',
      'POST ${ApiPaths.publishPhoneRelation}',
    ]);
    final s = h.controller.state;
    expect(s.step, ProvisioningStep.error);
    expect(s.message, contains('Telefon ilişkisi'));
    expect(s.message, contains('Failure(4)'));
    expect(s.certificateResponseReceived, isFalse);
    expect(
      s.completedSteps,
      isNot(contains(ProvisioningStep.creatingCertificate)),
    );
  });

  test('phoneRelation Created sonucu başarı sayılır', () async {
    final h = _Harness(
      phoneRelationResponse: const <String, dynamic>{
        'resultEnum': 'Created',
        'resultIndex': 1,
      },
    );
    addTearDown(h.controller.dispose);
    await h.claimed();
    await h.controller.requestCertificate(consent: h.fullConsent);

    expect(h.apiCalls, <String>[
      'POST ${ApiPaths.claimOwner}',
      'POST ${ApiPaths.publishPhoneRelation}',
      'POST ${ApiPaths.requestCertificate}',
      'GET ${ApiPaths.fetchCertificate}',
    ]);
    final s = h.controller.state;
    expect(s.step, ProvisioningStep.done);
    expect(s.message, contains('[telefon ilişkisi: Created]'));
    expect(s.certificateResponseReceived, isTrue);
  });

  test('Success: timeToWaitBeforeFetch + güvenlik payı bekler, sertifika uzunlukları gösterilir', () async {
    final h = _Harness();
    addTearDown(h.controller.dispose);
    await h.claimed();
    await h.controller.requestCertificate(consent: h.fullConsent);

    expect(h.waits, [const Duration(milliseconds: 3500)]);
    final s = h.controller.state;
    expect(s.certificateResponseReceived, isTrue);
    expect(s.completedSteps, contains(ProvisioningStep.creatingCertificate));
    expect(
      s.message,
      startsWith(
        '[telefon ilişkisi: Updated] sertifika alındı '
        '(shortCert len=4, cert len=12)',
      ),
    );
    expect(s.message, isNot(contains('SENTETIKCERT')));
    expect(s.toString(), isNot(contains('SENTETIKCERT')));
  });

  test('timeToWaitBeforeFetch aşırı büyükse 10 sn ile sınırlanır', () async {
    final h = _Harness(
      createResponse: const <String, dynamic>{
        'timeToWaitBeforeFetch': 'PT3600S',
        'resultEnum': 'Success',
        'resultIndex': 0,
      },
    );
    addTearDown(h.controller.dispose);
    await h.claimed();
    await h.controller.requestCertificate(consent: h.fullConsent);
    expect(h.waits, [maxWaitBeforeFetch + certificateFetchSafetyMargin]);
  });

  test('geçersiz timeToWaitBeforeFetch → bekleme yok, yine de çeker', () async {
    final h = _Harness(
      createResponse: const <String, dynamic>{
        'timeToWaitBeforeFetch': 'saçma',
        'resultEnum': 'Success',
        'resultIndex': 0,
      },
    );
    addTearDown(h.controller.dispose);
    await h.claimed();
    await h.controller.requestCertificate(consent: h.fullConsent);
    expect(h.waits, isEmpty);
    expect(h.apiCalls, hasLength(4));
    expect(h.controller.state.certificateResponseReceived, isTrue);
  });

  test('certificateCreate Failure: adım hata, certificateGet çağrılmaz, ham resultEnum/index', () async {
    final h = _Harness(
      createResponse: const <String, dynamic>{
        'timeToWaitBeforeFetch': 'PT0S',
        'resultEnum': 'Failure',
        'resultIndex': 2,
      },
    );
    addTearDown(h.controller.dispose);
    await h.claimed();
    await h.controller.requestCertificate(consent: h.fullConsent);

    final s = h.controller.state;
    expect(s.step, ProvisioningStep.error);
    expect(s.message, contains('Failure(2)'));
    expect(s.message, contains('HTTP 200'));
    expect(h.apiCalls, hasLength(3)); // claim + telefon ilişkisi + create
    expect(s.certificateResponseReceived, isFalse);
    expect(
      s.completedSteps,
      isNot(contains(ProvisioningStep.creatingCertificate)),
    );
  });

  test('resultEnum yoksa başarı sayılmaz', () async {
    final h = _Harness(createResponse: const <String, dynamic>{'ok': true});
    addTearDown(h.controller.dispose);
    await h.claimed();
    await h.controller.requestCertificate(consent: h.fullConsent);
    expect(h.controller.state.step, ProvisioningStep.error);
    expect(h.controller.state.message, contains('(yok)'));
    expect(h.apiCalls, hasLength(3));
  });

  test('certificateCreate yanıtsızsa error (otomatik retry yok)', () async {
    final h = _Harness(createResponse: null);
    addTearDown(h.controller.dispose);
    await h.claimed();
    await h.controller.requestCertificate(consent: h.fullConsent);
    expect(h.controller.state.step, ProvisioningStep.error);
    expect(h.apiCalls, hasLength(3));
    expect(h.controller.state.message, contains('boş gövde'));
  });

  test(
    'certificateGet Failure (bulunamadı) → hata, sertifika alındı sayılmaz',
    () async {
      final h = _Harness(
        getResponse: const <String, dynamic>{
          'vin': _vin,
          'resultEnum': 'Failure',
          'resultIndex': 1,
        },
      );
      addTearDown(h.controller.dispose);
      await h.claimed();
      await h.controller.requestCertificate(consent: h.fullConsent);

      final s = h.controller.state;
      expect(s.step, ProvisioningStep.error);
      expect(s.message, contains('certificateGet'));
      expect(s.message, contains('Sunucu: Failure (resultIndex 1)'));
      expect(s.message, isNot(contains(_vin)));
      expect(s.certificateResponseReceived, isFalse);
      expect(h.apiCalls, hasLength(4));
    },
  );

  test('UI onay seti: claim adımında claimChangesOwnership eklenir, diğer adımlarda çıkar', () {
    final base = <String>{
      BlockerIds.phoneKeyInvalidatesOthers,
      BlockerIds.claimChangesOwnership,
    };
    final claim = acknowledgedBlockerIdsForStep(
      step: ProvisioningStep.claimingOwnership,
      requiredAcknowledgements: base,
    );
    expect(claim, contains(BlockerIds.claimChangesOwnership));
    expect(claim, contains(BlockerIds.phoneKeyInvalidatesOthers));

    for (final step in <ProvisioningStep>[
      ProvisioningStep.generatingKey,
      ProvisioningStep.gettingPublicKey,
      ProvisioningStep.pairingVehicle,
      ProvisioningStep.probingCertificates,
      ProvisioningStep.creatingOwnerCertificate,
      ProvisioningStep.creatingCertificate,
    ]) {
      final ids = acknowledgedBlockerIdsForStep(
        step: step,
        requiredAcknowledgements: base,
      );
      expect(
        ids,
        isNot(contains(BlockerIds.claimChangesOwnership)),
        reason: step.name,
      );
    }

    expect(
      acknowledgedBlockerIdsForStep(
        step: ProvisioningStep.claimingOwnership,
        requiredAcknowledgements: const <String>{},
      ),
      <String>{BlockerIds.claimChangesOwnership},
    );
  });

  group('parseTimeToWaitBeforeFetch', () {
    final now = DateTime.utc(2026, 1, 1, 12);
    test('biçimler', () {
      expect(parseTimeToWaitBeforeFetch('PT5S'), const Duration(seconds: 5));
      expect(parseTimeToWaitBeforeFetch('PT1M'), maxWaitBeforeFetch);
      expect(
        parseTimeToWaitBeforeFetch('PT0.5S'),
        const Duration(milliseconds: 500),
      );
      expect(
        parseTimeToWaitBeforeFetch('00:00:04'),
        const Duration(seconds: 4),
      );
      expect(
        parseTimeToWaitBeforeFetch('00:00:02.5000000'),
        const Duration(milliseconds: 2500),
      );
      expect(parseTimeToWaitBeforeFetch(7), const Duration(seconds: 7));
      expect(
        parseTimeToWaitBeforeFetch('2026-01-01T12:00:06Z', now: now),
        const Duration(seconds: 6),
      );
      expect(
        parseTimeToWaitBeforeFetch('2026-01-01T12:00:06.800Z', now: now),
        const Duration(milliseconds: 6800),
      );
    });
    test('geçersiz / negatif / aşırı güvenli', () {
      for (final v in <Object?>[
        null,
        '',
        ' ',
        'P',
        'PT',
        'abc',
        -3,
        double.nan,
        double.infinity,
        '2026-01-01T11:00:00Z',
        'P99999999999999999999D',
        '99999999.00:00:00',
      ]) {
        final d = parseTimeToWaitBeforeFetch(v, now: now);
        expect(
          d >= Duration.zero && d <= maxWaitBeforeFetch,
          isTrue,
          reason: '$v',
        );
      }
      expect(parseTimeToWaitBeforeFetch('abc'), Duration.zero);
      expect(parseTimeToWaitBeforeFetch(-3), Duration.zero);
      expect(
        parseTimeToWaitBeforeFetch('2026-01-01T11:00:00Z', now: now),
        Duration.zero,
      );
    });
  });
}

import 'dart:convert';

import 'package:convert/convert.dart' show hex;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opento66/src/cloud/api_client.dart';
import 'package:opento66/src/cloud/cloud_providers.dart';
import 'package:opento66/src/cloud/vin_service.dart';
import 'package:opento66/src/core/app_config.dart';
import 'package:opento66/src/core/feature_flags.dart';
import 'package:opento66/src/core/mask.dart';
import 'package:opento66/src/digitalkey/blockers.dart';
import 'package:opento66/src/digitalkey/certificate_service.dart';
import 'package:opento66/src/digitalkey/provisioning_controller.dart';
import 'package:opento66/src/digitalkey/provisioning_models.dart';
import 'package:opento66/src/secure_key/secure_key_channel.dart';
import 'package:opento66/src/ui/ui_providers.dart';

// SENTETİK değerler: gerçek VIN/anahtar/token yok.
const String _vin = 'XXXSENTETIK000001'; // 17 karakter, I/O/Q yok
final String _phonePub = '04${'11' * 64}';
final String _ownerPub = '04${'22' * 64}';
final String _pub = _phonePub;
const String _account = '123e4567-e89b-12d3-a456-426614174000';
const String _token = 'sentetik.token.degeri';
final String _signatureHex = 'cd' * 64;

/// Canlı sözleşmeye benzer SENTETİK yanıtlar: owner/phone create Success,
/// claim Success, get sertifika.
Future<http.Response> _liveLike(
  http.Request req, {
  int certLen = 300,
  int shortLen = 90,
}) async {
  if (req.url.path == ApiPaths.claimOwner) {
    final overwrite = req.url.queryParameters['overwritePhoneRelation'];
    return http.Response(
      jsonEncode({
        'resultEnum': overwrite == 'false' ? 'OverwriteDetection' : 'Success',
        'resultIndex': overwrite == 'false' ? 3 : 0,
      }),
      200,
    );
  }
  if (req.url.path == ApiPaths.publishPhoneRelation) {
    return http.Response(
      jsonEncode({'resultEnum': 'Updated', 'resultIndex': 2}),
      200,
    );
  }
  if (req.url.path == ApiPaths.requestCertificate) {
    return http.Response(
      jsonEncode({
        'timeToWaitBeforeFetch': 'PT0S',
        'resultEnum': 'Success',
        'resultIndex': 0,
        'timestamp': '2026-01-01T00:00:00Z',
      }),
      200,
    );
  }
  return http.Response(
    jsonEncode({
      'certificateBase64': 'A' * certLen,
      'shortCertificateBase64': 'B' * shortLen,
      'resultEnum': 'Success',
      'resultIndex': 0,
    }),
    200,
  );
}

/// Sahte http istemcisi: gelen istekleri kaydeder, [handler] yanıtlar.
class _FakeServer {
  _FakeServer(this.handler);

  final Future<http.Response> Function(http.Request) handler;
  final List<http.Request> requests = [];

  http.Client get client => MockClient((req) async {
    requests.add(req);
    return handler(req);
  });
}

ProviderContainer _container(_FakeServer server) {
  final c = ProviderContainer(
    overrides: [
      apiClientProvider.overrideWith(
        (ref) => ApiClient(
          tokenProvider: () async => _token,
          httpClient: server.client,
        ),
      ),
      accountIdProvider.overrideWithValue(_account),
      secureKeyChannelProvider.overrideWithValue(
        SecureKeyChannel(channel: const MethodChannel('wiring_test_channel')),
      ),
    ],
  );
  c.read(selectedVehicleProvider.notifier).state = VinEntry(vin: _vin);
  c.read(featureFlagsProvider.notifier).setDigitalKeyProvisioning(true);
  return c;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    // Native köprüyü sentetik yanıtlarla taklit et.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('wiring_test_channel'), (
          call,
        ) async {
          switch (call.method) {
            case 'generateKeystore':
              return true;
            case 'getPublicKey':
              final args = call.arguments as Map<Object?, Object?>;
              return args['vin'] == 'PhoneKey' ? _phonePub : _ownerPub;
            case 'signMsg':
              return _signatureHex;
          }
          throw MissingPluginException();
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('wiring_test_channel'),
          null,
        );
  });

  group('certificateRequestBody', () {
    test(
      'yalnızca vin / shortCertificateBase64 / isOwnerCertificate üretir',
      () {
        expect(
          buildCertificateRequest(vin: _vin, shortCertificateBase64: 'KISA'),
          <String, dynamic>{
            'vin': _vin,
            'shortCertificateBase64': 'KISA',
            'isOwnerCertificate': true,
          },
        );
        expect(
          buildCertificateRequest(
            vin: _vin,
            shortCertificateBase64: 'KISA',
            isOwnerCertificate: false,
          ),
          <String, dynamic>{
            'vin': _vin,
            'shortCertificateBase64': 'KISA',
            'isOwnerCertificate': false,
          },
        );
      },
    );

    test('provisioningControllerProvider: owner kısa sertifika → claim → sunucu sertifikası → certificateGet', () async {
      final server = _FakeServer(_liveLike);
      final c = _container(server);
      addTearDown(c.dispose);
      final sub = c.listen(provisioningControllerProvider, (_, _) {});
      addTearDown(sub.close);
      final ctrl = c.read(provisioningControllerProvider.notifier);
      const step = ProvisioningConsent(stepConfirmed: true);

      await ctrl.generateKey(consent: step);
      await ctrl.getPublicKey(consent: step);
      await ctrl.createOwnerCertificate(
        consent: ProvisioningConsent.acknowledgeAll(ctrl.state.blockers),
      );
      await ctrl.claimOwnership(
        consent: ProvisioningConsent.acknowledgeAll(ctrl.state.blockers),
      );
      await ctrl.requestCertificate(
        consent: ProvisioningConsent.acknowledgeAll(ctrl.state.blockers),
      );

      expect(server.requests, hasLength(5));
      // 1) Claim overwrite=false: tüm alanlar sorguda, gövde {}.
      final claimFirst = server.requests[0];
      expect(claimFirst.method, 'POST');
      expect(claimFirst.url.host, Uri.parse(ApiHosts.vehicle).host);
      expect(claimFirst.url.path, ApiPaths.claimOwner);
      expect(claimFirst.headers['x-app-build-number'], isNotEmpty);
      expect(claimFirst.headers['Content-Type'], contains('application/json'));
      expect(claimFirst.url.queryParameters, {
        'ownerPublicKey': _ownerPub,
        'vin': _vin,
        'overwritePhoneRelation': 'false',
      });
      expect(jsonDecode(claimFirst.body), isEmpty);

      // 2) OverwriteDetection sonrası açık onaylı overwrite=true.
      final claimSecond = server.requests[1];
      expect(claimSecond.method, 'POST');
      expect(claimSecond.url.path, ApiPaths.claimOwner);
      expect(claimSecond.url.queryParameters, {
        'ownerPublicKey': _ownerPub,
        'vin': _vin,
        'overwritePhoneRelation': 'true',
      });
      expect(jsonDecode(claimSecond.body), isEmpty);

      // 3) Telefon ilişkisi: publicKey sorguda; dört alan da gövdede liste.
      final phoneRelation = server.requests[2];
      expect(phoneRelation.method, 'POST');
      expect(phoneRelation.url.path, ApiPaths.publishPhoneRelation);
      expect(phoneRelation.url.queryParameters, {'publicKey': _phonePub});
      expect(jsonDecode(phoneRelation.body), {
        'publicKey': [_phonePub],
        'Platform': ['android'],
        'Language': ['tr'],
        'PushNotificationToken': [''],
      });

      // 4) certificateCreate: telefon anahtarı sorguda; gövde owner kısa
      // sertifikası + isOwnerCertificate:true (ayrı isOwner:false yok).
      final phoneCreate = server.requests[3];
      expect(phoneCreate.method, 'POST');
      expect(phoneCreate.url.path, ApiPaths.requestCertificate);
      expect(phoneCreate.url.queryParameters, {'phonePublicKey': _phonePub});
      final createBody = jsonDecode(phoneCreate.body) as Map<String, dynamic>;
      expect(createBody['vin'], _vin);
      expect(createBody['isOwnerCertificate'], isTrue);
      expect(createBody.containsKey('isOwner'), isFalse);
      expect(createBody.containsKey('phonePublicKey'), isFalse);
      final shortCert = base64Decode(
        createBody['shortCertificateBase64'] as String,
      );
      expect(shortCert.length, 183);
      expect(shortCert[0], 1);
      expect(String.fromCharCodes(shortCert.sublist(17, 34)), _vin);
      expect(shortCert.sublist(54, 119), hex.decode(_ownerPub));
      expect(shortCert.sublist(119), hex.decode(_signatureHex));

      // 5) certificateGet, telefon için isOwner=true.
      final get = server.requests.last;
      expect(get.method, 'GET');
      expect(get.url.path, ApiPaths.fetchCertificate);
      expect(get.url.queryParameters, {
        'vin': _vin,
        'isOwner': 'true',
        'phonePublicKey': _phonePub,
      });

      // Ham sertifika state'te yok, yalnızca uzunluk.
      final s = ctrl.state;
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
          '(shortCert len=90, cert len=300)',
        ),
      );
      expect(s.message, isNot(contains('A' * 20)));
      expect(s.toString(), isNot(contains('A' * 20)));
    });

    test(
      'sunucu create Failure/resultIndex 2 → hata, certificateGet atılmaz',
      () async {
        final server = _FakeServer((req) async {
          if (req.url.path == ApiPaths.requestCertificate) {
            return http.Response(
              jsonEncode({
                'timeToWaitBeforeFetch': 'PT0S',
                'resultEnum': 'Failure',
                'resultIndex': 2,
                'timestamp': '2026-01-01T00:00:00Z',
              }),
              200,
            );
          }
          return _liveLike(req);
        });
        final c = _container(server);
        addTearDown(c.dispose);
        c.listen(provisioningControllerProvider, (_, _) {});
        final ctrl = c.read(provisioningControllerProvider.notifier);
        const step = ProvisioningConsent(stepConfirmed: true);
        await ctrl.generateKey(consent: step);
        await ctrl.getPublicKey(consent: step);
        await ctrl.createOwnerCertificate(
          consent: ProvisioningConsent.acknowledgeAll(ctrl.state.blockers),
        );
        await ctrl.claimOwnership(
          consent: ProvisioningConsent.acknowledgeAll(ctrl.state.blockers),
        );
        await ctrl.requestCertificate(
          consent: ProvisioningConsent.acknowledgeAll(ctrl.state.blockers),
        );

        final s = ctrl.state;
        expect(s.step, ProvisioningStep.error);
        expect(s.message, contains('Failure(2)'));
        expect(s.certificateResponseReceived, isFalse);
        expect(
          server.requests,
          hasLength(4),
        ); // claim false + claim true + telefon ilişkisi + create; Get yok
      },
    );
  });

  test(
    'provisioningControllerProvider ekrandan çıkıp dönünce durumu korur',
    () async {
      final server = _FakeServer(_liveLike);
      final c = _container(server);
      addTearDown(c.dispose);
      final sub = c.listen(provisioningControllerProvider, (_, _) {});
      final first = c.read(provisioningControllerProvider.notifier);
      await first.generateKey(
        consent: const ProvisioningConsent(stepConfirmed: true),
      );
      expect(
        first.state.completedSteps,
        contains(ProvisioningStep.generatingKey),
      );

      // Ekrandan çıkış: son dinleyici kapanır. Provider autoDispose olsaydı
      // controller ve tamamlanan adımlar burada atılırdı.
      sub.close();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      final second = c.read(provisioningControllerProvider.notifier);
      expect(identical(first, second), isTrue);
      expect(
        second.state.completedSteps,
        contains(ProvisioningStep.generatingKey),
      );
    },
  );

  group('host', () {
    test(
      'sertifika çağrıları ApiHosts.vehicle\'ya gider (GET: query)',
      () async {
        final server = _FakeServer((req) async => http.Response('[]', 200));
        final c = _container(server);
        addTearDown(c.dispose);
        final service = c.read(certificateServiceProvider);

        final all = await service.listCertificates(_pub);
        await service.fetchCertificate(
          vin: _vin,
          isOwner: true,
          phonePublicKey: _pub,
        );

        expect(server.requests, hasLength(2));
        for (final r in server.requests) {
          expect(r.method, 'GET');
          expect(r.url.origin, ApiHosts.vehicle);
          expect(r.url.host, isNot(contains('superapp')));
          expect(r.body, isEmpty);
          expect(r.headers['x-app-build-number'], isNotEmpty);
          expect(r.headers['Authorization'], 'Bearer $_token');
        }
        expect(server.requests[0].url.path, ApiPaths.listCertificates);
        expect(server.requests[0].url.queryParameters, {
          'phonePublicKey': _pub,
        });
        expect(server.requests[1].url.path, ApiPaths.fetchCertificate);
        expect(server.requests[1].url.queryParameters, {
          'vin': _vin,
          'isOwner': 'true',
          'phonePublicKey': _pub,
        });
        // Kök liste: veri taşınır ama içerik gösterilmez.
        expect(all.data, {CertificateService.listKey: <dynamic>[]});
      },
    );
  });

  group('probe (salt okunur)', () {
    Future<ProvisioningController> ready(ProviderContainer c) async {
      c.listen(provisioningControllerProvider, (_, _) {});
      final ctrl = c.read(provisioningControllerProvider.notifier);
      const step = ProvisioningConsent(stepConfirmed: true);
      await ctrl.generateKey(consent: step);
      await ctrl.getPublicKey(consent: step);
      return ctrl;
    }

    test('yalnızca GET yapar, yazma yapmaz, blocker onayı istemez', () async {
      final server = _FakeServer((req) async => http.Response('[]', 200));
      final c = _container(server);
      addTearDown(c.dispose);
      final ctrl = await ready(c);

      // Blocker onayı YOK; yalnızca adım onayı.
      await ctrl.probeCertificates(
        consent: const ProvisioningConsent(stepConfirmed: true),
      );

      expect(server.requests.map((r) => r.method), everyElement('GET'));
      expect(server.requests, hasLength(2));
      expect(server.requests.where((r) => r.method != 'GET'), isEmpty);
      expect(
        server.requests.map((r) => r.url.path),
        isNot(contains(ApiPaths.requestCertificate)),
      );
      expect(
        ctrl.state.completedSteps,
        contains(ProvisioningStep.probingCertificates),
      );
      expect(ctrl.state.certificateResponseReceived, isFalse);
      expect(ctrl.state.message, contains('başarılı'));
    });

    test('onaysız çağrıda ağ çağrısı yapılmaz', () async {
      final server = _FakeServer((req) async => http.Response('[]', 200));
      final c = _container(server);
      addTearDown(c.dispose);
      final ctrl = await ready(c);

      await ctrl.probeCertificates(); // consent yok
      expect(server.requests, isEmpty);
      expect(
        ctrl.state.awaitingConsentFor,
        ProvisioningStep.probingCertificates,
      );
    });

    test('403 → mesaj maskeli yüzeye çıkar, akış bozulmaz', () async {
      final server = _FakeServer(
        (req) async => http.Response(
          jsonEncode({
            'message':
                'Forbidden for vin $_vin token Bearer $_token '
                'key ${'ab' * 65}',
          }),
          403,
        ),
      );
      final c = _container(server);
      addTearDown(c.dispose);
      final ctrl = await ready(c);
      final before = ctrl.state.completedSteps;

      await ctrl.probeCertificates(
        consent: const ProvisioningConsent(stepConfirmed: true),
      );

      final s = ctrl.state;
      expect(s.step, ProvisioningStep.error);
      expect(s.lastHttpStatus, 403);
      expect(s.serverRejection, ServerRejection.forbidden);
      expect(s.message, contains('HTTP 403'));
      expect(s.message, contains('REDDETTİ'));
      // Ham değerler yüzeyde yok.
      for (final text in [s.message!, s.serverMessage!, s.toString()]) {
        expect(text, isNot(contains(_vin)));
        expect(text, isNot(contains(_token)));
        expect(text, isNot(contains(_pub)));
        expect(text, isNot(contains('ab' * 20)));
      }
      expect(s.serverMessage!.length, lessThanOrEqualTo(160));
      // Akış bozulmadı: önceki adımlar duruyor, probe tamamlanmış sayılmadı,
      // busy bırakıldı ve sonraki adımın kapısı hâlâ çalışıyor.
      expect(s.completedSteps, before);
      expect(
        s.completedSteps,
        isNot(contains(ProvisioningStep.probingCertificates)),
      );
      expect(s.inProgress, isFalse);
      // Otomatik tekrar yok: iki GET (her uç bir kez).
      expect(server.requests, hasLength(2));
      expect(server.requests.every((r) => r.method == 'GET'), isTrue);
    });

    test(
      'cihaz doğrulama benzeri yanıt ayrı raporlanır (atlatılmaz)',
      () async {
        final server = _FakeServer(
          (req) async => http.Response(
            jsonEncode({'error': 'Device integrity verdict is not acceptable'}),
            400,
          ),
        );
        final c = _container(server);
        addTearDown(c.dispose);
        final ctrl = await ready(c);

        await ctrl.probeCertificates(
          consent: const ProvisioningConsent(stepConfirmed: true),
        );

        final s = ctrl.state;
        expect(s.serverRejection, ServerRejection.deviceVerification);
        expect(s.lastHttpStatus, 400);
        expect(s.message, contains('CİHAZ DOĞRULAMA'));
        expect(s.message, contains('atlatılmaz'));
      },
    );
  });

  group('requestCertificate hata yüzeyi', () {
    test(
      'HTTP durumu ve maskeli sunucu mesajı görünür ("Beklenmeyen hata" değil)',
      () async {
        final server = _FakeServer(
          (req) async => http.Response(
            jsonEncode({
              'message':
                  'Geçersiz istek: $_vin / ${'cd' * 70} / '
                  'eyJhbGciOiJub25lIn0.eyJzdWIiOiJ4In0.sig / $_account',
              'errorCode': 'E42',
            }),
            422,
          ),
        );
        final c = _container(server);
        addTearDown(c.dispose);
        c.listen(provisioningControllerProvider, (_, _) {});
        final ctrl = c.read(provisioningControllerProvider.notifier);
        const step = ProvisioningConsent(stepConfirmed: true);
        await ctrl.generateKey(consent: step);
        await ctrl.getPublicKey(consent: step);
        await ctrl.createOwnerCertificate(
          consent: ProvisioningConsent.acknowledgeAll(ctrl.state.blockers),
        );
        await ctrl.claimOwnership(
          consent: ProvisioningConsent.acknowledgeAll(ctrl.state.blockers),
        );

        final s = ctrl.state;
        expect(s.step, ProvisioningStep.error);
        expect(s.lastHttpStatus, 422);
        expect(s.message, contains('HTTP 422'));
        expect(s.message, contains('E42'));
        expect(s.message, isNot(contains('Beklenmeyen')));
        expect(s.message, isNot(contains('ApiHttpException')));
        for (final text in [s.message!, s.serverMessage!]) {
          expect(text, isNot(contains(_vin)));
          expect(text, isNot(contains(_account)));
          expect(text, isNot(contains('cd' * 20)));
          expect(text, isNot(contains('eyJ')));
        }
        expect(s.certificateResponseReceived, isFalse);
        expect(server.requests, hasLength(1)); // ilk claim; otomatik retry yok
      },
    );

    test('401 ve 403 ayrı sınıflanır', () async {
      for (final (code, expected) in [
        (401, ServerRejection.unauthorized),
        (403, ServerRejection.forbidden),
      ]) {
        final server = _FakeServer((req) async => http.Response('', code));
        final c = _container(server);
        addTearDown(c.dispose);
        c.listen(provisioningControllerProvider, (_, _) {});
        final ctrl = c.read(provisioningControllerProvider.notifier);
        const step = ProvisioningConsent(stepConfirmed: true);
        await ctrl.generateKey(consent: step);
        await ctrl.getPublicKey(consent: step);
        await ctrl.createOwnerCertificate(
          consent: ProvisioningConsent.acknowledgeAll(ctrl.state.blockers),
        );
        await ctrl.claimOwnership(
          consent: ProvisioningConsent.acknowledgeAll(ctrl.state.blockers),
        );
        expect(ctrl.state.lastHttpStatus, code);
        expect(ctrl.state.serverRejection, expected);
        expect(ctrl.state.serverMessage, isNull);
      }
    });
  });

  group('owner / claim', () {
    test(
      'sahiplik-değişikliği onayı yoksa claim blokta, istek gitmez',
      () async {
        final server = _FakeServer(
          (req) => _liveLike(req, certLen: 50, shortLen: 20),
        );
        final c = _container(server);
        addTearDown(c.dispose);
        c.listen(provisioningControllerProvider, (_, _) {});
        final ctrl = c.read(provisioningControllerProvider.notifier);
        const step = ProvisioningConsent(stepConfirmed: true);
        await ctrl.generateKey(consent: step);
        await ctrl.getPublicKey(consent: step);
        await ctrl.createOwnerCertificate(
          consent: ProvisioningConsent.acknowledgeAll(ctrl.state.blockers),
        );
        expect(server.requests, isEmpty); // owner kısa sertifikası YEREL

        final all = ProvisioningConsent.acknowledgeAll(ctrl.state.blockers);
        final noClaimAck = ProvisioningConsent(
          stepConfirmed: true,
          acknowledgedBlockerIds: all.acknowledgedBlockerIds
              .where((id) => id != BlockerIds.claimChangesOwnership)
              .toSet(),
        );
        await ctrl.claimOwnership(consent: noClaimAck);

        expect(server.requests, isEmpty); // claim isteği ATILMADI
        expect(ctrl.state.step, ProvisioningStep.blocked);
        expect(ctrl.state.blockedAt, ProvisioningStep.claimingOwnership);
        expect(ctrl.state.message, contains(BlockerIds.claimChangesOwnership));
        expect(
          server.requests.map((r) => r.url.path),
          isNot(contains(ApiPaths.claimOwner)),
        );
        // Blocker'lar kapatılmadı.
        expect(
          ctrl.state.blockers.map((b) => b.id),
          contains(BlockerIds.certificateRequestSchema),
        );
      },
    );

    test('owner sertifikası tamamlanmadan claim çalışmaz', () async {
      final server = _FakeServer(_liveLike);
      final c = _container(server);
      addTearDown(c.dispose);
      c.listen(provisioningControllerProvider, (_, _) {});
      final ctrl = c.read(provisioningControllerProvider.notifier);
      const step = ProvisioningConsent(stepConfirmed: true);
      await ctrl.generateKey(consent: step);
      await ctrl.getPublicKey(consent: step);

      await ctrl.claimOwnership(
        consent: ProvisioningConsent.acknowledgeAll(ctrl.state.blockers),
      );

      expect(server.requests, isEmpty);
      expect(ctrl.state.step, ProvisioningStep.blocked);
      expect(ctrl.state.blockedAt, ProvisioningStep.claimingOwnership);
      expect(ctrl.state.message, contains('creatingOwnerCertificate'));
    });
  });

  group('sanitizeServerText', () {
    test('VIN / token / JWT / UUID / uzun hex-base64 maskelenir, ≤160', () {
      final raw =
          'vin=$_vin Bearer abc.def.ghi '
          'jwt=eyJhbGciOiJub25lIn0.eyJzdWIiOiJ4In0.imza '
          'id=123e4567-e89b-12d3-a456-426614174000 '
          'hex=${'0f' * 40} b64=${'Qx' * 30} bilinen=gizli-deger-1';
      final out = sanitizeServerText(
        raw,
        maxLength: 400,
        secrets: const ['gizli-deger-1'],
      );
      expect(out, isNot(contains(_vin)));
      expect(out, isNot(contains('abc.def.ghi')));
      expect(out, isNot(contains('eyJ')));
      expect(out, isNot(contains('123e4567')));
      expect(out, isNot(contains('0f0f0f')));
      expect(out, isNot(contains('QxQxQx')));
      expect(out, isNot(contains('gizli-deger-1')));
      expect(out, contains('<VIN>'));
      expect(out, contains('<gizli>'));
    });

    test('uzun metin 160 karaktere kısaltılır; null/boş → boş', () {
      expect(sanitizeServerText('x ' * 500).length, lessThanOrEqualTo(160));
      expect(sanitizeServerText(null), '');
      expect(sanitizeServerText('   '), '');
    });
  });

  test('ApiClient hata gövdesini maskeli serverMessage olarak taşır', () async {
    final api = ApiClient(
      tokenProvider: () async => _token,
      httpClient: MockClient(
        (req) async => http.Response(
          '<html><body>Blocked $_vin $_token</body></html>',
          403,
        ),
      ),
    );
    try {
      await api.getJson(ApiHosts.vehicle, '/x');
      fail('fırlatmalıydı');
    } on ApiAuthException catch (e) {
      expect(e.statusCode, 403);
      expect(e.serverMessage, contains('Blocked'));
      expect(e.serverMessage, isNot(contains(_vin)));
      expect(e.serverMessage, isNot(contains(_token)));
      expect(e.serverMessage, isNot(contains('<html>')));
      expect(e.toString(), isNot(contains('Blocked')));
    }
  });
}

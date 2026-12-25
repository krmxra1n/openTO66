import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/digitalkey/certificate_service.dart';
import 'package:opento66/src/digitalkey/provisioning_controller.dart';
import 'package:opento66/src/digitalkey/provisioning_models.dart';
import 'package:opento66/src/secure_key/secure_key_models.dart';

// SENTETİK değerler.
const _vin = 'SENTETIKVIN000001';
const _account = 'sentetik-hesap';

ProvisioningController _controller(Future<bool> Function() gen) =>
    ProvisioningController(
      isEnabled: () => true,
      accountId: _account,
      vin: _vin,
      generateKeystore: (_, _) => gen(),
      getPublicKey: (_, _) async => '04${'ab' * 64}',
      signMsg: (_, _, _) async => 'ab' * 64,
      certificateService: CertificateService(
        call: (method, path, {query, body}) async => const {'ok': true},
      ),
    );

const _consent = ProvisioningConsent(stepConfirmed: true);

void main() {
  test('anahtar zaten varsa adım başarılı sayılır, üzerine yazılmaz', () async {
    final c = _controller(
      () async => throw const SecureKeyException(
        code: SecureKeyErrorCodes.keyExists,
        message: 'Bu alias için anahtar zaten var.',
      ),
    );
    await c.generateKey(consent: _consent);
    expect(c.state.step, isNot(ProvisioningStep.error));
    expect(c.state.completedSteps, contains(ProvisioningStep.generatingKey));
    expect(c.state.message, contains('Daha önce üretilmiş'));
    c.dispose();
  });

  test(
    'adım bitince inProgress false olur ve sonraki adım (public key) çalışır',
    () async {
      final c = _controller(() async => true);
      await c.generateKey(consent: _consent);
      expect(c.state.inProgress, isFalse);
      expect(c.state.completedSteps, contains(ProvisioningStep.generatingKey));
      await c.getPublicKey(consent: _consent);
      expect(
        c.state.completedSteps,
        contains(ProvisioningStep.gettingPublicKey),
      );
      expect(c.state.inProgress, isFalse);
      c.dispose();
    },
  );

  test('güvenli anahtar hatası kod ve açıklamayla, VIN/kimlik maskeli gösterilir', () async {
    final c = _controller(
      () async => throw const SecureKeyException(
        code: SecureKeyErrorCodes.keystoreError,
        message:
            'Failed to generate opento66_key_${_account}_$_vin: $_vin / $_account',
      ),
    );
    await c.generateKey(consent: _consent);
    final msg = c.state.message ?? '';
    expect(c.state.step, ProvisioningStep.error);
    expect(msg, contains('[keystore_error]'));
    expect(msg, isNot(contains(_vin)));
    expect(msg, isNot(contains(_account)));
    expect(msg, contains('opento66_key_<gizli>'));
    c.dispose();
  });
}

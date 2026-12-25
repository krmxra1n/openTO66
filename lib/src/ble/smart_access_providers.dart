/// Riverpod bağlantıları (Smart Access BLE).
///
/// İmzalayıcı, sabitlenmiş SAM public key ve uygulama sertifikası bu modülün
/// DIŞINDAN gelir (secure_key / digitalkey modülleri); burada yalnızca
/// override edilebilir yer tutucular vardır. Varsayılan imzalayıcı bilerek
/// HATA fırlatır: imzalayıcı bağlanmadan komut/el sıkışma çalışamaz.
library;

import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/feature_flags.dart';
import 'ble_transport.dart';
import 'reactive_ble_transport.dart';
import 'smart_access_controller.dart';

/// Gerçek BLE taşıması. Testlerde/UI önizlemede override edin.
final bleTransportProvider = Provider<BleTransport>(
  (ref) => ReactiveBleTransport(),
);

/// secure_key modülünün `signMsg` → 64 bayt ham imza köprüsü. OVERRIDE EDİLMELİ.
final smartAccessSignerProvider = Provider<MessageSigner>(
  (ref) =>
      (data) async => throw UnimplementedError(
        'smartAccessSignerProvider secure_key modülüyle override edilmeli.',
      ),
);

/// Sabitlenmiş SAM public key (65 bayt `04‖X‖Y`) ya da `null` (ilk kullanım).
final samPublicKeyProvider = Provider<Uint8List?>((ref) => null);

/// 0x21 için uygulama sertifikası baytları. Kök wiring'de, telefon anahtarı
/// için sunucudan `certificateGet` ile 247 baytlık sertifika alınır; testler
/// sahte bir sağlayıcı enjekte edebilir.
final appCertificateProvider = Provider<Future<Uint8List> Function()?>(
  (ref) => null,
);

/// Smart Access denetleyicisi. Komut kapısı her çağrıda GÜNCEL feature flag'i
/// okur (`ref.read`), böylece bayrak kapatılınca komutlar hemen reddedilir.
final smartAccessControllerProvider = Provider<SmartAccessController>((ref) {
  final controller = SmartAccessController(
    transport: ref.watch(bleTransportProvider),
    signer: ref.watch(smartAccessSignerProvider),
    flags: () => ref.read(featureFlagsProvider),
    samPublicKey: ref.watch(samPublicKeyProvider),
    appCertificateProvider: ref.watch(appCertificateProvider),
  );
  ref.onDispose(controller.dispose);
  return controller;
});

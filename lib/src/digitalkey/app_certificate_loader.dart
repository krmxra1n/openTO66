/// Smart Access BLE 0x21 uygulama sertifikasını sunucudan yükler.
///
/// Resmî uygulama akışında `certificateGet` yanıtındaki `certificateBase64`,
/// 183 baytlık owner kısa sertifikası + 64 baytlık sunucu kuyruğundan oluşan
/// 247 baytlık 0x21 app→car yüküdür. Smart Access el sıkışması bu yük
/// gönderilmeden tamamlanmadığı için `appCertificateProvider` buradan beslenir.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'certificate_service.dart';

/// Bu telefonda/sunucuda kullanılabilir dijital anahtar yok → kurulum gerekir.
class DigitalKeyMissingError extends StateError {
  DigitalKeyMissingError()
    : super('Bu telefonda dijital anahtar yok. Önce dijital anahtarı kurun.');
}

/// Telefon anahtarının public key'ini veren fonksiyon (accountId, alias).
typedef PhonePublicKeyProvider = Future<String> Function(
  String accountId,
  String vin,
);

/// Telefon anahtarının sunucudaki BLE 0x21 sertifikasını döndürür.
///
/// Hata mesajları Türkçedir ve anahtar/sertifika değeri içermez. Sertifika
/// yoksa [StateError] fırlar; çağıran (Smart Access ekranı) mesajı kullanıcıya
/// gösterir. Sunucu/API hataları yukarı iletilir.
Future<Uint8List> loadBleAppCertificate({
  required String vin,
  required String accountId,
  required PhonePublicKeyProvider getPublicKey,
  required CertificateService certificateService,
}) async {
  final String phonePublicKey;
  try {
    // Native alias kalıcı telefon anahtarıdır; owner anahtarı VIN alias'ıdır.
    phonePublicKey = (await getPublicKey(
      accountId,
      'PhoneKey',
    )).trim().toLowerCase();
  } catch (_) {
    throw DigitalKeyMissingError();
  }
  if (phonePublicKey.isEmpty) {
    throw DigitalKeyMissingError();
  }

  final response = await certificateService.fetchCertificate(
    vin: vin,
    isOwner: true,
    phonePublicKey: phonePublicKey,
  );
  final raw = response.data?['certificateBase64'];
  if (raw is! String || raw.isEmpty) {
    throw DigitalKeyMissingError();
  }

  final Uint8List bytes;
  try {
    bytes = base64Decode(raw);
  } on FormatException {
    throw StateError('Sunucudan gelen dijital anahtar sertifikası okunamadı.');
  }
  // 0x21: 183 B owner kısa sertifikası + 64 B sunucu kuyruğu.
  if (bytes.length != 247) {
    throw StateError(
      'Sunucu sertifikası beklenen 247 bayt değil (${bytes.length} bayt).',
    );
  }
  return bytes;
}

/// `smart_access_ble_package` MethodChannel için Dart sarmalayıcısı.
///
/// Güvenlik notları:
/// * Private key native tarafta (Android Keystore / iOS Secure Enclave) üretilir ve
///   ORADA KALIR; hiçbir metot private key'i dışarı vermez (export YOK).
/// * Cihaz bütünlüğü / Play Integrity denetimleri atlatılmaz; native taraf hata
///   verirse bu sınıf bunu [SecureKeyException] olarak açıkça yukarı iletir.
///   Otomatik retry veya sessiz yedek yol yoktur.
/// * Bu araç kullanıcının kendi hesabı ve kendi aracı içindir.
///
/// Kanal metotları ve argümanları (native taraf: `SmartAccessKeyPlugin`):
///
/// | Metot                     | Argümanlar                         |
/// |---------------------------|------------------------------------|
/// | `signMsg`                 | `data`, `accountId`, `vin`             |
/// | `verifySignature`         | `data`, `signature`, `publicKey`   |
/// | `getPublicKey`            | `accountId`, `vin`                     |
/// | `generateKeystore`        | `accountId`, `vin`                     |
/// | `deletePrivateKey`        | `accountId`, `vin`                     |
/// | `isBondedDevice`          | `deviceName`                       |
/// | `setPreferredPhySettings` | `deviceName`                       |
library;

import 'dart:async';

import 'package:flutter/services.dart';

import '../core/app_config.dart';
import 'secure_key_models.dart';

/// Native güvenli anahtar köprüsü.
class SecureKeyChannel {
  /// [channel] yalnızca test için verilir; verilmezse sözleşmedeki
  /// `smart_access_ble_package` kanalı kullanılır.
  SecureKeyChannel({
    MethodChannel? channel,
    this.callTimeout = const Duration(seconds: 30),
  }) : _channel = channel ?? const MethodChannel(SecureKeyContract.channel);

  final MethodChannel _channel;

  /// Native çağrı üst sınırı. Native taraf yanıt vermezse (ör. donanım anahtar
  /// servisi takılırsa) ekran sessizce beklemek yerine zaman aşımı hatası alır.
  final Duration callTimeout;

  static final RegExp _signatureHex = RegExp(r'^[0-9a-f]{128}$');
  static final RegExp _publicKeyHex = RegExp(r'^04[0-9a-f]{128}$');

  /// [data]'yı HAM BAYT olarak imzalar (SHA256withECDSA, P-256).
  ///
  /// Dönüş: 64 baytlık ham `r||s` imzasının **128 karakterlik küçük harf hex**
  /// dizesi (DER değil).
  ///
  /// ÖNEMLİ: Dönen değer hex METNİDİR. Çağıran, BLE'ye yazmadan önce bunu
  /// hex-decode ederek 64 bayta çevirmelidir (bkz. [decodeHex]); 128 karakterlik
  /// metni olduğu gibi yazmak yanlıştır.
  Future<String> signMsg(Uint8List data, String accountId, String vin) async {
    _requireNonEmpty('accountId', accountId);
    _requireNonEmpty('vin', vin);
    final result = await _invoke('signMsg', <String, Object?>{
      'data': data,
      'accountId': accountId,
      'vin': vin,
    });
    if (result is! String || !_signatureHex.hasMatch(result)) {
      throw const SecureKeyException(
        code: SecureKeyErrorCodes.invalidResponse,
        message: 'İmza beklenen biçimde değil (128 karakter küçük harf hex bekleniyordu).',
      );
    }
    return result;
  }

  /// [sig64] (ham `r||s`, 64 bayt) imzasını [pub64] (ham `X||Y`, 64 bayt; `0x04`
  /// öneki YOK) ile [data] üzerinde doğrular.
  ///
  /// Native taraf public key'in başına `0x04` ekler. [getPublicKey] 130 karakterlik
  /// hex döndürdüğünden, doğrulamaya vermeden önce hex-decode edip baştaki `0x04`
  /// baytını atmak gerekir.
  Future<bool> verifySignature(
    Uint8List data,
    Uint8List sig64,
    Uint8List pub64,
  ) async {
    if (sig64.length != SecureKeyContract.rawSignatureLength) {
      throw SecureKeyException(
        code: SecureKeyErrorCodes.invalidArgument,
        message:
            'İmza ham r||s olarak ${SecureKeyContract.rawSignatureLength} bayt '
            'olmalı (verilen: ${sig64.length}).',
      );
    }
    if (pub64.length != SecureKeyContract.uncompressedPublicKeyLength - 1) {
      throw SecureKeyException(
        code: SecureKeyErrorCodes.invalidArgument,
        message:
            'Public key ham X||Y olarak '
            '${SecureKeyContract.uncompressedPublicKeyLength - 1} bayt olmalı, '
            '0x04 öneki olmadan (verilen: ${pub64.length}).',
      );
    }
    final result = await _invoke('verifySignature', <String, Object?>{
      'data': data,
      'signature': sig64,
      'publicKey': pub64,
    });
    return _asBool('verifySignature', result);
  }

  /// Telefon public key'i: `04||X||Y` noktasının **130 karakterlik küçük harf hex**
  /// dizesi. Anahtar yoksa [SecureKeyErrorCodes.keyNotFound] ile hata verir.
  Future<String> getPublicKey(String accountId, String vin) async {
    _requireNonEmpty('accountId', accountId);
    _requireNonEmpty('vin', vin);
    final result = await _invoke('getPublicKey', <String, Object?>{
      'accountId': accountId,
      'vin': vin,
    });
    if (result is! String || !_publicKeyHex.hasMatch(result)) {
      throw const SecureKeyException(
        code: SecureKeyErrorCodes.invalidResponse,
        message: 'Public key beklenen biçimde değil (04 ile başlayan 130 karakter hex bekleniyordu).',
      );
    }
    return result;
  }

  /// `opento66_key_<accountId>_<vin>` takma adıyla yeni P-256 anahtar çifti üretir.
  ///
  /// Aynı takma ad varsa sessizce üzerine yazılmaz ([SecureKeyErrorCodes.keyExists]).
  /// Yeni anahtar, aynı araçtaki diğer telefon anahtarlarını geçersiz kılabilir;
  /// bu yüzden çağıran önce kullanıcıdan açık onay almalıdır.
  Future<bool> generateKeystore(String accountId, String vin) async {
    _requireNonEmpty('accountId', accountId);
    _requireNonEmpty('vin', vin);
    final result = await _invoke('generateKeystore', <String, Object?>{
      'accountId': accountId,
      'vin': vin,
    });
    return _asBool('generateKeystore', result);
  }

  /// Anahtarı kalıcı olarak siler. Silindiyse `true`, zaten yoksa `false`.
  /// Bu işlem geri alınamaz; çağıran kullanıcıdan açık onay almalıdır.
  Future<bool> deletePrivateKey(String accountId, String vin) async {
    _requireNonEmpty('accountId', accountId);
    _requireNonEmpty('vin', vin);
    final result = await _invoke('deletePrivateKey', <String, Object?>{
      'accountId': accountId,
      'vin': vin,
    });
    return _asBool('deletePrivateKey', result);
  }

  /// [deviceName] adlı cihaz işletim sisteminde eşleşmiş (bonded) mi?
  ///
  /// Yalnızca Android'de gerçek anlam taşır. iOS'ta CoreBluetooth'ta "bonded
  /// cihaz listesi" kavramı yoktur; iOS native tarafı kapıyı kapatmamak için
  /// `true` döner ve bu GERÇEK eşleşme durumunu göstermez.
  Future<bool> isBondedDevice(String deviceName) async {
    _requireNonEmpty('deviceName', deviceName);
    final result = await _invoke('isBondedDevice', <String, Object?>{
      'deviceName': deviceName,
    });
    return _asBool('isBondedDevice', result);
  }

  /// Bonded cihaz için 2M PHY tercihini ayarlar (yalnızca Android).
  ///
  /// iOS'ta CoreBluetooth PHY seçimine izin vermez; iOS native tarafı `false`
  /// ("uygulanmadı") döner. Bu bir hata değildir.
  Future<bool> setPreferredPhySettings(String deviceName) async {
    _requireNonEmpty('deviceName', deviceName);
    final result = await _invoke('setPreferredPhySettings', <String, Object?>{
      'deviceName': deviceName,
    });
    return _asBool('setPreferredPhySettings', result);
  }

  /// [signMsg]'in döndürdüğü 128 karakterlik hex dizesini 64 baytlık ham imzaya
  /// çevirir (BLE'ye yazılacak biçim). Public key hex'i için de kullanılabilir.
  ///
  /// Geçersiz hex için [SecureKeyException] fırlatır.
  static Uint8List decodeHex(String hex) {
    if (hex.length.isOdd || !RegExp(r'^[0-9a-fA-F]*$').hasMatch(hex)) {
      throw const SecureKeyException(
        code: SecureKeyErrorCodes.invalidArgument,
        message: 'Geçersiz hex dizesi.',
      );
    }
    final out = Uint8List(hex.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }

  // ---------------------------------------------------------------------------

  Future<Object?> _invoke(String method, Map<String, Object?> args) async {
    try {
      return await _channel
          .invokeMethod<Object?>(method, args)
          .timeout(callTimeout);
    } on TimeoutException {
      throw SecureKeyException(
        code: SecureKeyErrorCodes.timeout,
        message:
            'Telefonun güvenli anahtar servisi ${callTimeout.inSeconds} sn '
            'içinde yanıt vermedi ($method). Uygulamayı kapatıp yeniden açın; '
            'sorun sürerse bu cihazın anahtar deposu desteklenmiyor olabilir.',
      );
    } on PlatformException catch (e) {
      throw SecureKeyException(
        code: e.code,
        message: _messageFor(e),
        details: e.details,
      );
    } on MissingPluginException {
      throw const SecureKeyException(
        code: SecureKeyErrorCodes.pluginMissing,
        message:
            'Güvenli anahtar eklentisi bu platformda kayıtlı değil. '
            'Native plugin (SmartAccessKeyPlugin) kaydedilmemiş olabilir.',
      );
    }
  }

  static bool _asBool(String method, Object? value) {
    if (value is bool) return value;
    throw SecureKeyException(
      code: SecureKeyErrorCodes.invalidResponse,
      message: '$method native yanıtı beklenmeyen tipte (bool bekleniyordu).',
    );
  }

  static void _requireNonEmpty(String name, String value) {
    if (value.isEmpty) {
      throw SecureKeyException(
        code: SecureKeyErrorCodes.invalidArgument,
        message: "'$name' boş olamaz.",
      );
    }
  }

  /// Bilinen native kodlar için Türkçe kullanıcı mesajı; bilinmeyenlerde native
  /// mesajı (yoksa kod) olduğu gibi gösterir.
  static String _messageFor(PlatformException e) {
    switch (e.code) {
      case SecureKeyErrorCodes.keyNotFound:
        return 'Bu araç için cihazda kayıtlı anahtar bulunamadı.';
      case SecureKeyErrorCodes.keyExists:
        return 'Bu araç için anahtar zaten var. Yeni anahtar üretmeden önce '
            'mevcut anahtarı açıkça silmelisiniz.';
      case SecureKeyErrorCodes.secureEnclaveUnavailable:
        return 'Bu cihazda Secure Enclave kullanılamıyor; yazılım tabanlı '
            'yedek anahtar kullanılmaz.';
      case SecureKeyErrorCodes.permissionDenied:
        return 'Gerekli işletim sistemi izni verilmemiş.'
            '${_suffix(e.message)}';
      case SecureKeyErrorCodes.unsupported:
        return 'Bu işlem bu cihazda/sürümde desteklenmiyor.${_suffix(e.message)}';
      case SecureKeyErrorCodes.deviceNotFound:
        return 'Cihaz bulunamadı.${_suffix(e.message)}';
      case SecureKeyErrorCodes.timeout:
        return 'İşlem zaman aşımına uğradı.';
      default:
        return e.message ?? 'Güvenli anahtar işlemi başarısız (${e.code}).';
    }
  }

  static String _suffix(String? nativeMessage) =>
      (nativeMessage == null || nativeMessage.isEmpty)
      ? ''
      : ' ($nativeMessage)';
}

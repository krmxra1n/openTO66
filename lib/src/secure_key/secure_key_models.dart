/// Güvenli anahtar (ECDSA P-256) köprüsü için hata modeli.
///
/// Bu katman kullanıcının KENDİ aracı ve KENDİ hesabı içindir. Hata durumları
/// kullanıcıya açıkça gösterilir; cihaz bütünlüğü / Play Integrity denetimlerini
/// atlatmaya veya hataları sessizce yutmaya yönelik hiçbir dal yoktur.
library;

/// Native taraftan (Android Kotlin / iOS Swift) gelebilen hata kodları.
///
/// Native kod `FlutterError.code` / `result.error(code, ...)` olarak bu
/// değerlerden birini gönderir; Dart tarafı bunları [SecureKeyException]'a çevirir.
abstract final class SecureKeyErrorCodes {
  /// Çağrıdaki argüman eksik/boş/yanlış uzunlukta.
  static const String invalidArgument = 'invalid_argument';

  /// `opento66_key_<accountId>_<vin>` takma adıyla kayıtlı anahtar yok.
  static const String keyNotFound = 'key_not_found';

  /// Aynı takma adla anahtar zaten var. Sessizce ÜZERİNE YAZILMAZ; çağıran
  /// önce [deletePrivateKey] ile açıkça silmelidir (diğer telefonlardaki
  /// anahtarları geçersiz kılabilecek bir işlemdir).
  static const String keyExists = 'key_exists';

  /// DER ↔ ham r||s dönüşümü başarısız (imza biçimi bozuk).
  static const String invalidSignatureEncoding = 'invalid_signature_encoding';

  /// Public key eğri üzerinde değil / okunamadı.
  static const String invalidPublicKey = 'invalid_public_key';

  /// Keystore / Keychain / Secure Enclave işlemi başarısız.
  static const String keystoreError = 'keystore_error';

  /// Secure Enclave bu cihazda yok (ör. iOS simülatörü). Yazılım tabanlı
  /// yedek anahtara DÜŞÜLMEZ.
  static const String secureEnclaveUnavailable = 'secure_enclave_unavailable';

  /// İşletim sistemi izni verilmemiş (ör. Android BLUETOOTH_CONNECT).
  static const String permissionDenied = 'permission_denied';

  /// Bu platform / sürüm işlemi desteklemiyor.
  static const String unsupported = 'unsupported';

  /// İsimle aranan cihaz bulunamadı.
  static const String deviceNotFound = 'device_not_found';

  /// İşlem zaman aşımına uğradı.
  static const String timeout = 'timeout';

  // --- Yalnızca Dart tarafında üretilen kodlar ---

  /// Native plugin kayıtlı değil (MissingPluginException).
  static const String pluginMissing = 'plugin_missing';

  /// Native taraf beklenmeyen tipte / biçimde değer döndürdü.
  static const String invalidResponse = 'invalid_response';
}

/// Güvenli anahtar işlemlerinde fırlatılan hata.
///
/// [message] kullanıcıya gösterilebilir Türkçe metindir; [code] makine tarafından
/// okunur ([SecureKeyErrorCodes]); [details] native taraftan gelen ham ayrıntıdır
/// (log için — anahtar materyali ASLA içermez).
class SecureKeyException implements Exception {
  const SecureKeyException({
    required this.code,
    required this.message,
    this.details,
  });

  /// Hata kodu ([SecureKeyErrorCodes] sabitlerinden biri veya native özgün kod).
  final String code;

  /// Kullanıcıya gösterilebilir Türkçe açıklama.
  final String message;

  /// Native taraftan gelen ek ayrıntı (opsiyonel).
  final Object? details;

  @override
  String toString() => 'SecureKeyException($code): $message';
}

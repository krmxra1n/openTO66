import Flutter
import Foundation
import Security

/// `smart_access_ble_package` FlutterMethodChannel'ının iOS tarafı.
///
/// Güvenlik notları:
///  - Anahtar çifti Secure Enclave içinde üretilir; PRIVATE KEY EXPORT EDİLMEZ
///    (Secure Enclave anahtarları zaten dışarı çıkarılamaz; hiçbir metot private key
///    baytı döndürmez).
///  - Secure Enclave yoksa (ör. simülatör) YAZILIM TABANLI YEDEK ANAHTARA DÜŞÜLMEZ;
///    `secure_enclave_unavailable` hatası Dart tarafına açıkça iletilir.
///  - Cihaz bütünlüğü denetimleri atlatılmaz. Bu kod kullanıcının KENDİ hesabı ve
///    KENDİ aracı içindir.
///
/// Sözleşme (Android ile birebir aynı):
///  - Keychain tag: `opento66_key_<accountId>_<vin>`, EC P-256
///  - signMsg: ham baytı imzalar (ecdsaSignatureMessageX962SHA256) → DER → 64 bayt r||s
///    → 128 karakter küçük harf hex
///  - getPublicKey: 04||X||Y → 130 karakter küçük harf hex
///  - verifySignature: publicKey 64 bayt X||Y (0x04 burada eklenir), signature 64 bayt r||s
///
/// CoreBluetooth farkları:
///  - Android'deki "bonded cihaz listesi" CoreBluetooth'ta yoktur; iOS eşleştirmeyi
///    bağlantı sırasında kendisi yönetir. Bu yüzden `isBondedDevice` no-op'tur ve
///    kapıyı kapatmamak için `true` döner (GERÇEK eşleşme durumunu göstermez).
///  - CoreBluetooth'ta 2M PHY seçimi için API yoktur (sistem kendisi müzakere eder).
///    Bu yüzden `setPreferredPhySettings` no-op'tur ve "uygulanmadı" anlamında
///    `false` döner; bu bir hata değildir.
///
/// NOT: Bu dosya Windows geliştirme makinesinde DERLENEMEDİ. Xcode'da Runner hedefine
/// eklenmesi (project.pbxproj) ve Secure Enclave'li gerçek bir iPhone'da test edilmesi
/// gerekir.
public final class SmartAccessKeyPlugin: NSObject, FlutterPlugin {
  public static let channelName = "smart_access_ble_package"

  private let queue = DispatchQueue(label: "dev.opento66.secure_key", qos: .userInitiated)

  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: registrar.messenger())
    let instance = SmartAccessKeyPlugin()
    registrar.addMethodCallDelegate(instance, channel: channel)
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "signMsg", "verifySignature", "getPublicKey", "generateKeystore", "deletePrivateKey":
      queue.async {
        do {
          let value = try self.dispatch(call)
          DispatchQueue.main.async { result(value) }
        } catch let error as KeyBridgeError {
          DispatchQueue.main.async {
            result(FlutterError(code: error.code, message: error.message, details: nil))
          }
        } catch {
          // Hata yutulmaz; kullanıcıya açık gösterilir.
          DispatchQueue.main.async {
            result(FlutterError(code: "keystore_error", message: error.localizedDescription, details: nil))
          }
        }
      }
    case "isBondedDevice":
      // iOS'ta bonded kavramı yok (bkz. sınıf yorumu): no-op, true.
      result(true)
    case "setPreferredPhySettings":
      // CoreBluetooth'ta PHY seçimi yok (bkz. sınıf yorumu): no-op, false = uygulanmadı.
      result(false)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - Yönlendirme (arka plan kuyruğunda)

  private func dispatch(_ call: FlutterMethodCall) throws -> Any {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "signMsg":
      return try signMsg(
        data: try requireBytes(args, "data"),
        tag: try tag(args))
    case "verifySignature":
      return try verifySignature(
        data: try requireBytes(args, "data"),
        signature: try requireBytes(args, "signature"),
        publicKey: try requireBytes(args, "publicKey"))
    case "getPublicKey":
      return try getPublicKey(tag: try tag(args))
    case "generateKeystore":
      return try generateKeystore(tag: try tag(args))
    case "deletePrivateKey":
      return try deletePrivateKey(tag: try tag(args))
    default:
      throw KeyBridgeError("unsupported", "Bilinmeyen metot: \(call.method)")
    }
  }

  // MARK: - Secure Enclave / Keychain işlemleri

  /// Yeni P-256 anahtar çifti üretir (Secure Enclave). Var olan anahtarın ÜZERİNE YAZMAZ.
  private func generateKeystore(tag: Data) throws -> Bool {
    if (try? loadPrivateKey(tag: tag)) != nil {
      throw KeyBridgeError("key_exists", "Bu etiket için anahtar zaten var; önce açıkça silinmeli.")
    }

    var accessError: Unmanaged<CFError>?
    // Ekran kilitliyken de (ilk açılıştan sonra) imzalanabilsin diye AfterFirstUnlock;
    // yalnızca bu cihaza bağlı, yedeğe/iCloud'a çıkmaz. Biyometrik/parola şartı yok.
    guard let access = SecAccessControlCreateWithFlags(
      kCFAllocatorDefault,
      kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
      .privateKeyUsage,
      &accessError)
    else {
      throw KeyBridgeError("keystore_error", describe(accessError, fallback: "Erişim denetimi oluşturulamadı."))
    }

    let attributes: [String: Any] = [
      kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
      kSecAttrKeySizeInBits as String: 256,
      kSecAttrTokenID as String: kSecAttrTokenIDSecureEnclave,
      kSecPrivateKeyAttrs as String: [
        kSecAttrIsPermanent as String: true,
        kSecAttrApplicationTag as String: tag,
        kSecAttrAccessControl as String: access,
      ] as [String: Any],
    ]

    var error: Unmanaged<CFError>?
    guard SecKeyCreateRandomKey(attributes as CFDictionary, &error) != nil else {
      let cfError = error?.takeRetainedValue()
      let nsError = cfError.map { $0 as Error as NSError }
      // Simülatör / Secure Enclave'siz cihaz: yazılım anahtarına DÜŞÜLMEZ.
      if nsError?.code == Int(errSecUnimplemented) || nsError?.code == Int(errSecNotAvailable) {
        throw KeyBridgeError(
          "secure_enclave_unavailable",
          "Bu cihazda Secure Enclave kullanılamıyor (\(nsError?.localizedDescription ?? "bilinmiyor")).")
      }
      throw KeyBridgeError(
        "keystore_error", nsError?.localizedDescription ?? "Anahtar üretilemedi.")
    }
    return true
  }

  private func deletePrivateKey(tag: Data) throws -> Bool {
    let status = SecItemDelete(privateKeyQuery(tag: tag) as CFDictionary)
    switch status {
    case errSecSuccess: return true
    case errSecItemNotFound: return false
    default:
      throw KeyBridgeError("keystore_error", "Anahtar silinemedi (OSStatus \(status)).")
    }
  }

  private func signMsg(data: Data, tag: Data) throws -> String {
    let privateKey = try loadPrivateKey(tag: tag)
    var error: Unmanaged<CFError>?
    guard let der = SecKeyCreateSignature(
      privateKey, .ecdsaSignatureMessageX962SHA256, data as CFData, &error) as Data?
    else {
      throw KeyBridgeError("keystore_error", describe(error, fallback: "İmzalama başarısız."))
    }
    return EcdsaCodec.toHex(try EcdsaCodec.derToRaw(der))
  }

  private func getPublicKey(tag: Data) throws -> String {
    let privateKey = try loadPrivateKey(tag: tag)
    guard let publicKey = SecKeyCopyPublicKey(privateKey) else {
      throw KeyBridgeError("keystore_error", "Public key alınamadı.")
    }
    var error: Unmanaged<CFError>?
    guard let external = SecKeyCopyExternalRepresentation(publicKey, &error) as Data? else {
      throw KeyBridgeError("keystore_error", describe(error, fallback: "Public key okunamadı."))
    }
    // EC için X9.63 biçimi: 04 || X(32) || Y(32).
    guard external.count == 65, external.first == 0x04 else {
      throw KeyBridgeError("invalid_public_key", "Beklenmeyen public key biçimi.")
    }
    return EcdsaCodec.toHex(external)
  }

  private func verifySignature(data: Data, signature: Data, publicKey: Data) throws -> Bool {
    guard signature.count == EcdsaCodec.rawSignatureLength else {
      throw KeyBridgeError("invalid_argument", "İmza 64 bayt ham r||s olmalı (verilen: \(signature.count)).")
    }
    guard publicKey.count == EcdsaCodec.rawPublicKeyLength else {
      throw KeyBridgeError("invalid_argument", "Public key 64 bayt ham X||Y olmalı (verilen: \(publicKey.count)).")
    }
    // Sözleşme: native taraf 0x04 önekini ekler.
    var uncompressed = Data([0x04])
    uncompressed.append(publicKey)

    let attributes: [String: Any] = [
      kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
      kSecAttrKeyClass as String: kSecAttrKeyClassPublic,
      kSecAttrKeySizeInBits as String: 256,
    ]
    var keyError: Unmanaged<CFError>?
    guard let key = SecKeyCreateWithData(uncompressed as CFData, attributes as CFDictionary, &keyError) else {
      throw KeyBridgeError("invalid_public_key", describe(keyError, fallback: "Public key geçersiz."))
    }
    let der = try EcdsaCodec.rawToDer(signature)
    var verifyError: Unmanaged<CFError>?
    let ok = SecKeyVerifySignature(
      key, .ecdsaSignatureMessageX962SHA256, data as CFData, der as CFData, &verifyError)
    // Doğrulama başarısızlığı hata değil, `false` sonucudur.
    verifyError?.release()
    return ok
  }

  // MARK: - Yardımcılar

  private func privateKeyQuery(tag: Data) -> [String: Any] {
    [
      kSecClass as String: kSecClassKey,
      kSecAttrApplicationTag as String: tag,
      kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
      kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
    ]
  }

  private func loadPrivateKey(tag: Data) throws -> SecKey {
    var query = privateKeyQuery(tag: tag)
    query[kSecReturnRef as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecItemNotFound {
      throw KeyBridgeError("key_not_found", "Anahtar bulunamadı.")
    }
    guard status == errSecSuccess, let item = item else {
      throw KeyBridgeError("keystore_error", "Anahtar okunamadı (OSStatus \(status)).")
    }
    return item as! SecKey  // swiftlint:disable:this force_cast
  }

  private func tag(_ args: [String: Any]) throws -> Data {
    let accountId = try requireString(args, "accountId")
    let vin = try requireString(args, "vin")
    return Data("opento66_key_\(accountId)_\(vin)".utf8)
  }

  private func requireString(_ args: [String: Any], _ key: String) throws -> String {
    guard let value = args[key] as? String, !value.isEmpty else {
      throw KeyBridgeError("invalid_argument", "'\(key)' boş olamaz.")
    }
    return value
  }

  private func requireBytes(_ args: [String: Any], _ key: String) throws -> Data {
    guard let typed = args[key] as? FlutterStandardTypedData else {
      throw KeyBridgeError("invalid_argument", "'\(key)' bayt dizisi olmalı.")
    }
    return typed.data
  }

  private func describe(_ error: Unmanaged<CFError>?, fallback: String) -> String {
    guard let cfError = error?.takeRetainedValue() else { return fallback }
    return (cfError as Error).localizedDescription
  }
}

/// Dart tarafına `FlutterError(code:message:)` olarak giden, kodlu hata.
struct KeyBridgeError: Error {
  let code: String
  let message: String
  init(_ code: String, _ message: String) {
    self.code = code
    self.message = message
  }
}

/// ECDSA imza (DER ↔ ham r||s) ve hex yardımcıları.
enum EcdsaCodec {
  static let coordinateLength = 32
  static let rawSignatureLength = 64
  static let rawPublicKeyLength = 64

  static func toHex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
  }

  /// İşaretli INTEGER baytlarını (baştaki 0x00 olabilir) tam 32 bayta çevirir.
  static func fixedLength(_ value: [UInt8]) throws -> [UInt8] {
    var start = 0
    while start < value.count - 1 && value[start] == 0 { start += 1 }
    let trimmed = Array(value[start...])
    guard trimmed.count <= coordinateLength else {
      throw KeyBridgeError("invalid_signature_encoding", "INTEGER 32 bayttan uzun.")
    }
    return [UInt8](repeating: 0, count: coordinateLength - trimmed.count) + trimmed
  }

  /// ASN.1 DER `SEQUENCE { INTEGER r, INTEGER s }` → 64 bayt r||s.
  static func derToRaw(_ der: Data) throws -> Data {
    let b = [UInt8](der)
    guard b.count > 6, b[0] == 0x30 else {
      throw KeyBridgeError("invalid_signature_encoding", "DER imza SEQUENCE ile başlamalı.")
    }
    let (seqLen, afterSeqLen) = try readLength(b, 1)
    guard afterSeqLen + seqLen == b.count else {
      throw KeyBridgeError("invalid_signature_encoding", "DER SEQUENCE uzunluğu tutarsız.")
    }
    let (r, afterR) = try readInteger(b, afterSeqLen)
    let (s, afterS) = try readInteger(b, afterR)
    guard afterS == b.count else {
      throw KeyBridgeError("invalid_signature_encoding", "DER imzada fazladan bayt var.")
    }
    return Data(r + s)
  }

  /// 64 bayt r||s → ASN.1 DER `SEQUENCE { INTEGER r, INTEGER s }`.
  static func rawToDer(_ raw: Data) throws -> Data {
    guard raw.count == rawSignatureLength else {
      throw KeyBridgeError("invalid_argument", "Ham imza 64 bayt olmalı.")
    }
    let bytes = [UInt8](raw)
    let r = derInteger(Array(bytes[0..<coordinateLength]))
    let s = derInteger(Array(bytes[coordinateLength..<rawSignatureLength]))
    let body = r + s  // en fazla 70 bayt → kısa biçim uzunluk yeterli
    return Data([0x30, UInt8(body.count)] + body)
  }

  private static func derInteger(_ fixed: [UInt8]) -> [UInt8] {
    var start = 0
    while start < fixed.count - 1 && fixed[start] == 0 { start += 1 }
    var content = Array(fixed[start...])
    if content[0] & 0x80 != 0 { content.insert(0x00, at: 0) }
    return [0x02, UInt8(content.count)] + content
  }

  private static func readLength(_ b: [UInt8], _ pos: Int) throws -> (Int, Int) {
    guard pos < b.count else {
      throw KeyBridgeError("invalid_signature_encoding", "DER uzunluk alanı eksik.")
    }
    let first = Int(b[pos])
    if first < 0x80 { return (first, pos + 1) }
    let count = first & 0x7f
    guard (1...2).contains(count), pos + 1 + count <= b.count else {
      throw KeyBridgeError("invalid_signature_encoding", "Desteklenmeyen DER uzunluk biçimi.")
    }
    var len = 0
    for i in 0..<count { len = (len << 8) | Int(b[pos + 1 + i]) }
    return (len, pos + 1 + count)
  }

  private static func readInteger(_ b: [UInt8], _ pos: Int) throws -> ([UInt8], Int) {
    guard pos < b.count, b[pos] == 0x02 else {
      throw KeyBridgeError("invalid_signature_encoding", "DER INTEGER bekleniyordu.")
    }
    let (len, start) = try readLength(b, pos + 1)
    guard len > 0, start + len <= b.count else {
      throw KeyBridgeError("invalid_signature_encoding", "DER INTEGER uzunluğu geçersiz.")
    }
    return (try fixedLength(Array(b[start..<(start + len)])), start + len)
  }
}

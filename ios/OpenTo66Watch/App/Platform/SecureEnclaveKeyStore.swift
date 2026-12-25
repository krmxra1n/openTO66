import Foundation
import Security
import OpenTo66WatchCore

/// Saatin P-256 kimliği. Private key Secure Enclave'de üretilir ve dışarı
/// çıkarılamaz; Keychain yalnızca ona başvuru tutar.
///
/// Simülatörde donanım anahtarı yerine yazılım anahtarı kullanılır; bu yol
/// cihaz derlemesine girmez.
actor SecureEnclaveKeyStore: WatchKeyStore {
    private let tag: Data

    init(tag: Data = KeychainScope.keyTag) { self.tag = tag }

    func hasKey() throws -> Bool { try loadPrivateKey() != nil }

    func ensureKey() throws -> WatchKeyIdentity {
        // Yalnızca "bulunamadı" durumunda üretilir; geçici bir Keychain hatası
        // var olan kimliğin yerine yenisini koymaz.
        let privateKey = try loadPrivateKey() ?? generatePrivateKey()
        var error: Unmanaged<CFError>?
        guard let publicKey = SecKeyCopyPublicKey(privateKey),
              let external = SecKeyCopyExternalRepresentation(publicKey, &error) as Data?,
              let hex = WatchWireValidation.normalizePublicKeyHex(Hex.encode(Bytes(external)))
        else {
            error?.release()
            throw KeychainError(status: errSecDecode)
        }
        return WatchKeyIdentity(publicKeyHex: hex)
    }

    func deleteKey() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError(status: status)
        }
    }

    /// `SHA256withECDSA`: Security DER üretir, araç protokolü 64 bayt ham `r‖s` ister.
    func sign(_ data: Bytes) throws -> Bytes {
        guard let key = try loadPrivateKey() else { throw KeychainError(status: errSecItemNotFound) }
        var error: Unmanaged<CFError>?
        guard let der = SecKeyCreateSignature(
            key, .ecdsaSignatureMessageX962SHA256, Data(data) as CFData, &error
        ) as Data? else {
            error?.release()
            throw KeychainError(status: errSecInternalComponent)
        }
        return try EcdsaP256.derToRaw(Bytes(der))
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassKey,
            kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrApplicationTag as String: tag,
        ]
    }

    private func loadPrivateKey() throws -> SecKey? {
        var query = baseQuery
        query[kSecReturnRef as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let item, CFGetTypeID(item) == SecKeyGetTypeID() else {
            throw KeychainError(status: status)
        }
        return (item as! SecKey) // swiftlint:disable:this force_cast
    }

    private func generatePrivateKey() throws -> SecKey {
        var privateAttributes: [String: Any] = [
            kSecAttrIsPermanent as String: true,
            kSecAttrApplicationTag as String: tag,
        ]
        var attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String: 256,
        ]
        var error: Unmanaged<CFError>?
        #if targetEnvironment(simulator)
        privateAttributes[kSecAttrAccessible as String] = KeychainScope.accessibility
        #else
        guard let access = SecAccessControlCreateWithFlags(
            kCFAllocatorDefault, KeychainScope.accessibility, .privateKeyUsage, &error
        ) else {
            error?.release()
            throw KeychainError(status: errSecParam)
        }
        privateAttributes[kSecAttrAccessControl as String] = access
        attributes[kSecAttrTokenID as String] = kSecAttrTokenIDSecureEnclave
        #endif
        attributes[kSecPrivateKeyAttrs as String] = privateAttributes

        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            error?.release()
            throw KeychainError(status: errSecInternalComponent)
        }
        return key
    }
}

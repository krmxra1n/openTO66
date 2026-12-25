/// Saatin P-256 kimliğinin yalnızca public kısmı.
public struct WatchKeyIdentity: Sendable, Equatable, CustomStringConvertible {
    public let publicKeyHex: String
    public init(publicKeyHex: String) { self.publicKeyHex = publicKeyHex }
    public var description: String { "WatchKeyIdentity(redacted)" }
}

/// `data` baytlarını SHA-256/ECDSA-P256 ile imzalar; 64 bayt ham `r‖s` döner.
public protocol WatchSigner: Sendable {
    func sign(_ data: Bytes) async throws -> Bytes
}

/// Saat private key'ine erişim sınırı. Private key Secure Enclave'den çıkmaz.
public protocol WatchKeyStore: WatchSigner {
    func hasKey() async throws -> Bool
    /// Anahtar yoksa üretir. Dönen hex her zaman `04 || X || Y` biçimindedir.
    func ensureKey() async throws -> WatchKeyIdentity
    func deleteKey() async throws
}

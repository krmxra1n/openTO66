import Foundation
import Security

/// İçeriksiz Keychain hatası: yalnızca durum kodu taşır.
struct KeychainError: Error {
    let status: OSStatus
}

enum KeychainScope {
    static let service = "dev.opento66.watch"
    static let keyTag = Data("dev.opento66.watch.p256.v1".utf8)

    /// Yalnızca bu saatte kalır; yedeğe ve iCloud Anahtar Zinciri'ne çıkmaz.
    /// Telefon arka planda bağlam yolladığında da yazılabilsin diye ilk kilit
    /// açılışından sonra erişilebilirdir (telefondaki anahtar politikasıyla aynı).
    static let accessibility = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
}

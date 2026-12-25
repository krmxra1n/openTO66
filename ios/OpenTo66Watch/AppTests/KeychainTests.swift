import XCTest
import OpenTo66WatchCore
@testable import OpenTo66Watch

/// Apple Keychain/Security yolunu saat simülatöründe çalıştırır. Simülatörde
/// yazılım anahtarı kullanılır; Secure Enclave ancak gerçek saatte sınanır.
final class KeychainTests: XCTestCase {
    func testKeyIsStableSignsRawSignaturesAndCanBeDeleted() async throws {
        let store = SecureEnclaveKeyStore(tag: Data("test.\(UUID().uuidString)".utf8))
        let before = try await store.hasKey()
        XCTAssertFalse(before)

        let identity = try await store.ensureKey()
        let again = try await store.ensureKey()
        XCTAssertEqual(identity, again)
        let publicKey = try XCTUnwrap(Hex.decode(identity.publicKeyHex))
        XCTAssertTrue(EcdsaP256.isValidPublicKey(publicKey))

        // DER uzunluğu imzadan imzaya değişir; dönüşüm her seferinde 64 bayt vermeli.
        for i in 0..<20 {
            let data = Bytes("challenge-\(i)".utf8)
            let signature = try await store.sign(data)
            XCTAssertEqual(signature.count, 64)
            XCTAssertTrue(EcdsaP256.verify(data: data, signature: signature, publicKey: publicKey))
        }

        try await store.deleteKey()
        let after = try await store.hasKey()
        XCTAssertFalse(after)
        do {
            _ = try await store.sign([1])
            XCTFail("Silinen anahtarla imza atılmamalı")
        } catch {}
    }

    func testStateBlobIsWrittenReplacedAndCleared() async throws {
        let store = KeychainBlobStore(account: "test.\(UUID().uuidString)")
        let empty = try await store.read()
        XCTAssertNil(empty)
        for value in [Data("ilk".utf8), Data(repeating: 7, count: 8_000)] {
            try await store.write(value)
            let read = try await store.read()
            XCTAssertEqual(read, value)
        }
        try await store.clear()
        try await store.clear()
        let cleared = try await store.read()
        XCTAssertNil(cleared)
    }
}

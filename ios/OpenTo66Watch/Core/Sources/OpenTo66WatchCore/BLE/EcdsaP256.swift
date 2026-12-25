import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// P-256 / SHA-256 ECDSA yardımcıları.
///
/// Araç protokolü 64 bayt ham `r‖s` kullanır; Security framework
/// (`SecKeyCreateSignature`) ASN.1 DER üretir. Private key bu türe hiç gelmez.
public enum EcdsaP256 {
    public static let rawSignatureLength = 64
    public static let uncompressedPublicKeyLength = 65
    static let certificateKeyOffset = 54
    private static let coordinateLength = 32

    public enum FormatError: Error, Equatable { case rawLength, der, integerTooLarge }

    /// 65 bayt `04‖X‖Y` veya 64 bayt `X‖Y`; nokta eğri üzerinde olmalıdır.
    public static func isValidPublicKey(_ publicKey: Bytes) -> Bool { key(publicKey) != nil }

    public static func verify(data: Bytes, signature: Bytes, publicKey: Bytes) -> Bool {
        guard signature.count == rawSignatureLength,
              let key = key(publicKey),
              let parsed = try? P256.Signing.ECDSASignature(rawRepresentation: signature)
        else { return false }
        return key.isValidSignature(parsed, for: Data(data))
    }

    /// 247 baytlık sertifikanın 54–118 aralığındaki public key'i.
    public static func certificatePublicKey(_ certificate: Bytes) -> Bytes? {
        guard certificate.count == WatchWireValidation.certificateByteLength else { return nil }
        let end = certificateKeyOffset + uncompressedPublicKeyLength
        let candidate = Bytes(certificate[certificateKeyOffset..<end])
        return candidate[0] == 0x04 && isValidPublicKey(candidate) ? candidate : nil
    }

    /// Sertifika gövdesindeki public key saat public key'iyle aynı mı?
    ///
    /// Anahtarın olağan yeri offset 54'tür. Sunucu aynı anahtarı aynı
    /// 247 baytlık nesnenin farklı bir yerine gömmüşse (telefonun Dart tarafı
    /// bunu kabul eder) tam 65 baytlık sekanstan da eşleşme kabul edilir.
    /// Sertifika başka bir anahtara aitse eşleşme olmaz.
    public static func certificateMatchesPublicKey(_ certificate: Bytes, publicKeyHex: String) -> Bool {
        guard let hex = WatchWireValidation.normalizePublicKeyHex(publicKeyHex),
              let expected = Hex.decode(hex)
        else { return false }
        if let embedded = certificatePublicKey(certificate),
           constantTimeEquals(embedded, expected) {
            return true
        }
        guard certificate.count == WatchWireValidation.certificateByteLength,
              expected.count == uncompressedPublicKeyLength else {
            return false
        }
        for start in 0...(certificate.count - expected.count) {
            if certificate[start] == 0x04,
               certificate[start..<(start + expected.count)].elementsEqual(expected) {
                return true
            }
        }
        return false
    }

    /// 64 bayt `r‖s` → DER `SEQUENCE { INTEGER r, INTEGER s }`.
    public static func rawToDer(_ raw: Bytes) throws -> Bytes {
        guard raw.count == rawSignatureLength else { throw FormatError.rawLength }
        let body = derInteger(raw[..<coordinateLength]) + derInteger(raw[coordinateLength...])
        return [0x30, UInt8(body.count)] + body
    }

    /// DER → 64 bayt ham `r‖s`. Artık bayt, negatif veya 256 bitten büyük sayı reddedilir.
    public static func derToRaw(_ der: Bytes) throws -> Bytes {
        var reader = DerReader(der)
        guard try reader.header(tag: 0x30) == reader.remaining else { throw FormatError.der }
        let r = try reader.unsignedInteger(width: coordinateLength)
        let s = try reader.unsignedInteger(width: coordinateLength)
        guard reader.remaining == 0 else { throw FormatError.der }
        return r + s
    }

    private static func key(_ publicKey: Bytes) -> P256.Signing.PublicKey? {
        switch publicKey.count {
        case uncompressedPublicKeyLength where publicKey[0] == 0x04:
            return try? P256.Signing.PublicKey(x963Representation: publicKey)
        case uncompressedPublicKeyLength - 1:
            return try? P256.Signing.PublicKey(rawRepresentation: publicKey)
        default:
            return nil
        }
    }

    private static func derInteger(_ fixed: ArraySlice<UInt8>) -> Bytes {
        var content = Bytes(fixed.drop { $0 == 0 })
        if content.isEmpty { content = [0] }
        if content[0] & 0x80 != 0 { content.insert(0, at: 0) }
        return [0x02, UInt8(content.count)] + content
    }

    private struct DerReader {
        private let bytes: Bytes
        private var position = 0

        init(_ bytes: Bytes) { self.bytes = bytes }

        var remaining: Int { bytes.count - position }

        private mutating func next() throws -> UInt8 {
            guard position < bytes.count else { throw FormatError.der }
            defer { position += 1 }
            return bytes[position]
        }

        mutating func header(tag: UInt8) throws -> Int {
            guard try next() == tag else { throw FormatError.der }
            let first = try next()
            if first < 0x80 { return Int(first) }
            let count = Int(first & 0x7f)
            guard (1...2).contains(count) else { throw FormatError.der }
            var length = 0
            for _ in 0..<count { length = length << 8 | Int(try next()) }
            return length
        }

        mutating func unsignedInteger(width: Int) throws -> Bytes {
            let length = try header(tag: 0x02)
            guard length > 0, length <= remaining else { throw FormatError.der }
            let content = bytes[position..<position + length]
            position += length
            guard content.first! & 0x80 == 0 else { throw FormatError.der }
            let trimmed = Bytes(content.drop { $0 == 0 })
            guard trimmed.count <= width else { throw FormatError.integerTooLarge }
            return Bytes(repeating: 0, count: width - trimmed.count) + trimmed
        }
    }
}

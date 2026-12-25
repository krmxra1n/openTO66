import XCTest
@testable import OpenTo66WatchCore

final class BleCryptoProtocolTests: XCTestCase {
    // MARK: Çerçeveleme

    func testCapturedCertificateHeadersAndTwoBlocks() throws {
        let payload = (0..<247).map { UInt8($0 % 251) }
        let blocks = try HlcCodec.encode(command: BleMsg.userCertificateMsg, payload: payload)
        XCTAssertEqual(blocks.map(\.count), [247, 16])
        XCTAssertEqual(Hex.encode(Bytes(blocks[0][..<8])), "2101ef00f7000200")
        XCTAssertEqual(Hex.encode(Bytes(blocks[1][..<8])), "21020800f7000200")

        var outgoing = HlcReassembler(fromCar: false)
        XCTAssertNil(try outgoing.add(blocks[0]))
        XCTAssertEqual(try outgoing.add(blocks[1]), HlcMessage(command: 0x21, payload: payload))
        XCTAssertFalse(outgoing.inProgress)
    }

    func testIncomingHeaderIsAsymmetric() throws {
        let payload = (0..<90).map { UInt8($0) }
        let blocks = carHlc(0x26, payload, blockSize: 40)
        XCTAssertEqual(blocks.count, 3)
        XCTAssertEqual(Hex.encode(Bytes(blocks[2][..<8])), "26035a000a000300")
        var incoming = HlcReassembler()
        XCTAssertNil(try incoming.add(blocks[0]))
        XCTAssertNil(try incoming.add(blocks[1]))
        XCTAssertEqual(try incoming.add(blocks[2])?.payload, payload)
        // Giden sıralı çok bloklu paket gelen olarak kabul edilmez.
        XCTAssertThrowsError(try incoming.add(HlcCodec.encode(command: 0x21, payload: payload, mtu: 48)[0]))
    }

    func testReassemblerRejectsMissingRepeatedAndMixedBlocks() throws {
        let blocks = try HlcCodec.encode(command: 0x21, payload: Bytes(repeating: 1, count: 247))
        let other = try HlcCodec.encode(command: 0x22, payload: Bytes(repeating: 1, count: 247))
        var r = HlcReassembler(fromCar: false)
        XCTAssertThrowsError(try r.add(blocks[1]))
        XCTAssertNil(try r.add(blocks[0]))
        XCTAssertThrowsError(try r.add(blocks[0]))
        XCTAssertNil(try r.add(blocks[0]))
        XCTAssertThrowsError(try r.add(other[1]))
        XCTAssertFalse(r.inProgress)
        XCTAssertThrowsError(try r.add([0x21, 1, 0]))
        XCTAssertThrowsError(try r.add([0x21, 1, 5, 0, 5, 0, 1, 0, 9]))
    }

    func testHlcEncodeLimits() {
        XCTAssertThrowsError(try HlcCodec.encode(command: 0x13, payload: [1]))
        XCTAssertThrowsError(try HlcCodec.encode(command: 0x21, payload: []))
        XCTAssertThrowsError(try HlcCodec.encode(command: 0x21, payload: [1], mtu: 22))
        XCTAssertThrowsError(try HlcCodec.encode(command: 0x21, payload: Bytes(repeating: 0, count: 256 * 15), mtu: 23))
    }

    func testIlcCapturedVectors() throws {
        XCTAssertEqual(Hex.encode(try IlcCodec.encode(.request(0x13))), "1300000001000000")
        XCTAssertEqual(Hex.encode(try IlcCodec.encode(.complete(0x10, payloadLength: 65))), "1002410000000000")
        XCTAssertEqual(
            try IlcCodec.decode(XCTUnwrap(Hex.decode("1202520001000000"))),
            IlcMessage(command: 0x12, ackState: .packComplete, u16: 82, u32: 1)
        )
        for bad in ["12025200010000", "2102520001000000", "1203520001000000"] {
            XCTAssertThrowsError(try IlcCodec.decode(XCTUnwrap(Hex.decode(bad))))
        }
    }

    func testCommandTimeIsUtcAndStopDoesNotExist() throws {
        // 2026-01-15T10:30:04Z
        XCTAssertEqual(Hex.encode(try BleMessages.cmdTime(.doorClose, epochMs: 1_768_473_004_000)), "0107ea010f0a1e04")
        XCTAssertEqual(CarCommand.allCases.map(\.rawValue), [0x01, 0x02, 0x04, 0x05, 0x0e])
        XCTAssertNil(CarCommand(rawValue: 0x03))
    }

    func testDeviceNameAndPacketLimit() {
        // Ön ekin sonundaki boşluk reklamda düşebilir.
        XCTAssertTrue(BleGatt.matchesDeviceName("Example Car 1234", prefix: "Example Car "))
        XCTAssertTrue(BleGatt.matchesDeviceName("Example Car", prefix: "Example Car "))
        XCTAssertFalse(BleGatt.matchesDeviceName("Car 1234", prefix: "Example Car "))
        XCTAssertFalse(BleGatt.matchesDeviceName(nil, prefix: "Example Car "))
        XCTAssertEqual(BleGatt.packetLimit(requested: 247, maxWithResponse: 512, maxWithoutResponse: 244), 247)
        XCTAssertEqual(BleGatt.packetLimit(requested: 247, maxWithResponse: 182, maxWithoutResponse: 182), 182)
        XCTAssertEqual(BleGatt.packetLimit(requested: 247, maxWithResponse: 512, maxWithoutResponse: 20), 23)
    }

    // MARK: İmza ve sertifika

    func testRawSignaturesVerifyWith65And64ByteKeys() throws {
        let app = SyntheticKeyPair()
        let other = SyntheticKeyPair()
        let data = Bytes("synthetic-watch-command".utf8)
        let sig = try app.signRaw(data)
        XCTAssertEqual(sig.count, 64)
        XCTAssertTrue(EcdsaP256.verify(data: data, signature: sig, publicKey: app.publicKey65))
        XCTAssertTrue(EcdsaP256.verify(data: data, signature: sig, publicKey: Bytes(app.publicKey65[1...])))
        XCTAssertFalse(EcdsaP256.verify(data: data, signature: sig, publicKey: other.publicKey65))
        XCTAssertFalse(EcdsaP256.verify(data: data + [0], signature: sig, publicKey: app.publicKey65))
        XCTAssertFalse(EcdsaP256.verify(data: data, signature: Bytes(sig.dropLast()), publicKey: app.publicKey65))
        XCTAssertFalse(EcdsaP256.isValidPublicKey(Bytes(repeating: 0, count: 65)))
        // 04 ile başlasa da eğri üzerinde olmayan nokta geçersizdir.
        XCTAssertFalse(EcdsaP256.isValidPublicKey([0x04] + Bytes(repeating: 0xab, count: 64)))
    }

    func testDerConversionPadsShortAndHighBitIntegers() throws {
        let raw = Bytes(repeating: 0, count: 31) + [0x7f] + [0x80] + Bytes(repeating: 1, count: 31)
        let der = try EcdsaP256.rawToDer(raw)
        XCTAssertEqual(Bytes(der[..<9]), [0x30, 38, 0x02, 1, 0x7f, 0x02, 33, 0x00, 0x80])
        XCTAssertEqual(try EcdsaP256.derToRaw(der), raw)
        for _ in 0..<200 {
            let random = (0..<64).map { _ in UInt8.random(in: .min ... .max) }
            XCTAssertEqual(try EcdsaP256.derToRaw(EcdsaP256.rawToDer(random)), random)
        }
    }

    func testDerConversionRejectsMalformedInput() throws {
        let der = try EcdsaP256.rawToDer(Bytes(repeating: 0x11, count: 64))
        let tooLarge: Bytes = [0x30, 38, 0x02, 33] + Bytes(repeating: 1, count: 33) + [0x02, 1, 1]
        let bad: [Bytes] = [
            [], [0x30], der + [0], Bytes(der.dropLast()), [0x31] + der.dropFirst(),
            [0x30, 6, 0x02, 1, 0x80, 0x02, 1, 1], [0x30, 5, 0x02, 0, 0x02, 1, 1], tooLarge,
        ]
        for input in bad { XCTAssertThrowsError(try EcdsaP256.derToRaw(input), Hex.encode(input)) }
        XCTAssertThrowsError(try EcdsaP256.rawToDer(Bytes(repeating: 1, count: 63)))
    }

    func testCertificateBindsKeyAtOffset54() {
        let app = SyntheticKeyPair()
        let cert = syntheticCertificate(app.publicKey65)
        XCTAssertEqual(EcdsaP256.certificatePublicKey(cert), app.publicKey65)
        XCTAssertTrue(EcdsaP256.certificateMatchesPublicKey(cert, publicKeyHex: app.publicKeyHex.uppercased()))
        XCTAssertFalse(EcdsaP256.certificateMatchesPublicKey(cert, publicKeyHex: SyntheticKeyPair().publicKeyHex))
        XCTAssertFalse(EcdsaP256.certificateMatchesPublicKey(Bytes(cert.dropLast()), publicKeyHex: app.publicKeyHex))
        // Aynı 65 baytlık anahtar 247 baytlık nesnenin başka offsetinde de
        // bulunuyorsa kabul edilir; yanlış uzunluk yine reddedilir.
        XCTAssertTrue(EcdsaP256.certificateMatchesPublicKey([0] + cert.dropLast(), publicKeyHex: app.publicKeyHex))
    }

    func testCertificateKeyAtDifferentOffsetIsMatchedByExactKeyBytes() {
        let app = SyntheticKeyPair()
        let other = SyntheticKeyPair()
        var cert = Bytes((0..<247).map { UInt8($0 % 251) })
        cert.replaceSubrange(54..<119, with: Bytes(repeating: 0, count: 65))
        cert.replaceSubrange(100..<165, with: app.publicKey65)
        XCTAssertNil(EcdsaP256.certificatePublicKey(cert))
        XCTAssertTrue(EcdsaP256.certificateMatchesPublicKey(cert, publicKeyHex: app.publicKeyHex))
        XCTAssertFalse(EcdsaP256.certificateMatchesPublicKey(cert, publicKeyHex: other.publicKeyHex))
    }

    // MARK: CarStatus

    func testVerifierRequiresSamSignatureAndIncreasingCounter() throws {
        let sam = SyntheticKeyPair()
        var verifier = try CarStatusVerifier(samPublicKey: sam.publicKey65)
        let payload = try carStatusPayload(sam, counter: 5)
        let status = try CarStatus(bytes: startableStatus)
        XCTAssertEqual(verifier.verify(payload), .accepted(status, counter: 5))
        XCTAssertEqual(verifier.verify(payload), .rejected(.counterNotIncreasing))
        XCTAssertEqual(verifier.verify(try carStatusPayload(sam, counter: 4)), .rejected(.counterNotIncreasing))
        // Geçersiz imzalı yüksek sayaç, sayacı ilerletmemeli.
        XCTAssertEqual(
            verifier.verify(try carStatusPayload(SyntheticKeyPair(), counter: 99)), .rejected(.invalidSignature)
        )
        var tampered = try carStatusPayload(sam, counter: 7)
        tampered[0] ^= 1
        XCTAssertEqual(verifier.verify(tampered), .rejected(.invalidSignature))
        XCTAssertEqual(verifier.verify(Bytes(payload.dropLast())), .rejected(.malformed))
        XCTAssertEqual(verifier.verify(try carStatusPayload(sam, counter: 6)), .accepted(status, counter: 6))
        // 48 bitlik sayaç little-endian okunur.
        let high: Int64 = 0x0102_0304_0506
        XCTAssertEqual(verifier.verify(try carStatusPayload(sam, counter: high)), .accepted(status, counter: high))
        XCTAssertThrowsError(try CarStatusVerifier(samPublicKey: Bytes(repeating: 0, count: 65)))
    }
}

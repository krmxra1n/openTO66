import XCTest
@testable import OpenTo66WatchCore

final class WatchProtocolTests: XCTestCase {
    func testTypeCodesAndNamesMatchSharedContract() {
        XCTAssertEqual(WatchMessageType.allCases.map(\.code), Array(0...11))
        XCTAssertEqual(WatchMessageType.allCases.map(\.wireName), [
            "initialContext", "signOutContext", "jwt", "watchPublishPubKey", "refreshDeviceInfo",
            "watchCertShared", "deleteCarData", "action1", "action2", "action3", "action4",
            "climate",
        ])
        XCTAssertEqual(WatchMessageType.allCases.filter(\.isUnverifiedAction).map(\.code), [7, 8, 9, 10])
    }

    func testNumericAndNamedTypesParse() {
        XCTAssertEqual(WatchMessageType.fromWire(.int(3)), .watchPublishPubKey)
        XCTAssertEqual(WatchMessageType.fromWire(.double(3)), .watchPublishPubKey)
        XCTAssertEqual(WatchMessageType.fromWire(.string("watchPublishPubKey")), .watchPublishPubKey)
        XCTAssertEqual(
            WatchMessageType.fromWire(.string("WatchCommunicationType.refreshDeviceInfo")), .refreshDeviceInfo
        )
        for bad: WireValue? in [.int(12), .int(-1), .double(3.5), .double(.nan), .string("unknown"), .bool(true), nil] {
            XCTAssertNil(WatchMessageType.fromWire(bad))
        }
    }

    func testNativeDictionaryRoundTripsAndNeverPrintsSecrets() throws {
        let native: [String: Any] = [
            "type": 0, "accountId": "user-123",
            "jwtData": ["accessToken": "secret-access"], "vehicleData": ["batteryPercent": 79, "isCharging": true],
            "bluetooth": bluetoothMap(),
        ]
        let parsed = try XCTUnwrap(WireMessage.tryParse(native))
        XCTAssertEqual(parsed.type, .initialContext)
        XCTAssertEqual(WireMessage.tryParse(parsed.toWireDictionary()), parsed)
        XCTAssertEqual(CarBluetooth.fromWire(parsed.bluetooth), testBluetooth)
        XCTAssertEqual(parsed.vehicleData, .map(["batteryPercent": .int(79), "isCharging": .bool(true)]))

        var dumped = ""
        dump(parsed, to: &dumped)
        for text in ["\(parsed)", String(reflecting: parsed), dumped, "\(String(describing: parsed.jwtData))"] {
            XCTAssertFalse(text.contains("secret"), text)
            XCTAssertFalse(text.contains("user-123"), text)
        }
    }

    func testOutgoingDictionaryOmitsAbsentFieldsAndIsPropertyList() throws {
        let map = WireMessage(type: .watchPublishPubKey, pubKey: testPublicKey).toWireDictionary()
        XCTAssertEqual(Set(map.keys), ["type", "pubKey"])
        XCTAssertEqual(map["type"] as? Int, 3)
        XCTAssertTrue(PropertyListSerialization.propertyList(map, isValidFor: .binary))
        XCTAssertEqual(Set(WireMessage(type: .refreshDeviceInfo).toWireDictionary().keys), ["type"])
        let info = WireValue.map(["issuedAtMs": .int(1), "expiresAtMs": .int(2)])
        let sent = WireMessage(type: .refreshDeviceInfo, keyInfo: info)
        XCTAssertEqual(WireMessage.tryParse(sent.toWireDictionary()), sent)
        // Anahtarı olmayan saat bunu boş alanla bildirir; alan düşmez.
        let empty = WireMessage(type: .refreshDeviceInfo, keyInfo: .map([:]))
        XCTAssertEqual(WireMessage.tryParse(empty.toWireDictionary()), empty)
    }

    func testNullsAreDroppedAndMalformedInputIsRejected() {
        let withNull = WireMessage.tryParse(["type": 2, "jwtData": NSNull(), "accountId": "  "] as [String: Any])
        XCTAssertEqual(withNull, WireMessage(type: .jwt))
        XCTAssertEqual(WireMessage.tryParse(["messageType": "jwt"]), WireMessage(type: .jwt))
        XCTAssertNil(WireMessage.tryParse(["type": 99]))
        XCTAssertNil(WireMessage.tryParse("not a map"))
        XCTAssertNil(WireMessage.tryParse(nil))
        XCTAssertNil(WireValue.map(["a": .null]).propertyList.flatMap { ($0 as? [String: Any])?["a"] })
    }

    func testPublicKeyHexValidation() {
        let key = "04" + String(repeating: "ab", count: 64)
        XCTAssertEqual(WatchWireValidation.normalizePublicKeyHex(" \(key.uppercased()) "), key)
        for bad in ["02" + key.dropFirst(2), String(key.dropLast(2)), "04" + String(repeating: "zz", count: 64)] {
            XCTAssertNil(WatchWireValidation.normalizePublicKeyHex(bad))
        }
        XCTAssertNil(WatchWireValidation.normalizePublicKeyHex(nil))
    }

    func testCertificateMustBeExactly247Bytes() {
        func b64(_ n: Int) -> String { Data(repeating: 7, count: n).base64EncodedString() }
        XCTAssertEqual(WatchWireValidation.decodeCertificateBase64(b64(247))?.count, 247)
        for bad in [b64(246), b64(248), "not-base64!!", ""] {
            XCTAssertFalse(WatchWireValidation.isValidCertificateBase64(bad))
        }
        XCTAssertFalse(WatchWireValidation.isValidCertificateBase64(nil))
    }

    func testCertificateBase64AcceptsWrappedOrUrlSafeForm() throws {
        let original = Bytes((0..<247).map { UInt8($0 % 251) })
        let plain = Data(original).base64EncodedString()
        let wrapped = plain.enumerated().map { index, character in
            index > 0 && index % 52 == 0 ? "\n\(character)" : "\(character)"
        }.joined()
        XCTAssertEqual(WatchWireValidation.decodeCertificateBase64(wrapped), original)
        let urlSafe = plain.replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        XCTAssertEqual(WatchWireValidation.decodeCertificateBase64(urlSafe), original)
    }
}

import Foundation

/// Telefonla konuşulan mesaj türleri (sözleşme: `docs/SAAT.md`). Sayısal değerler
/// telefon tarafındaki `WatchMessageType` ile aynıdır. 7–10 ayrılmış numaralardır,
/// araç komutuna çevrilmez.
public enum WatchMessageType: Int, CaseIterable, Sendable {
    case initialContext = 0
    case signOutContext = 1
    case jwt = 2
    case watchPublishPubKey = 3
    case refreshDeviceInfo = 4
    case watchCertShared = 5
    case deleteCarData = 6
    case action1 = 7
    case action2 = 8
    case action3 = 9
    case action4 = 10
    case climate = 11

    public var code: Int { rawValue }
    public var wireName: String { String(describing: self) }

    public var isUnverifiedAction: Bool {
        switch self {
        case .action1, .action2, .action3, .action4: return true
        default: return false
        }
    }

    public static func fromWire(_ raw: WireValue?) -> WatchMessageType? {
        switch raw {
        case .int(let i):
            return Int(exactly: i).flatMap(WatchMessageType.init(rawValue:))
        case .double(let d):
            return Int(exactly: d).flatMap(WatchMessageType.init(rawValue:))
        case .string(let s):
            let prefix = "WatchCommunicationType."
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            let bare = trimmed.hasPrefix(prefix) ? String(trimmed.dropFirst(prefix.count)) : trimmed
            return allCases.first { $0.wireName == bare }
        default:
            return nil
        }
    }
}

/// WatchConnectivity zarfı. Bilinmeyen alanlar bilinçli olarak modele alınmaz;
/// metin gösterimi oturum, anahtar veya sertifika değeri içermez.
public struct WireMessage: Sendable, Equatable {
    public var type: WatchMessageType
    public var pubKey: String?
    public var jwtData: WireValue?
    public var vehicleData: WireValue?
    public var certificateBase64: String?
    public var accountId: String?
    public var climate: WireValue?
    public var bluetooth: WireValue?
    /// Telefona: anahtarın geçerlilik tarihleri; anahtar yoksa boş.
    public var keyInfo: WireValue?

    public init(
        type: WatchMessageType,
        pubKey: String? = nil,
        jwtData: WireValue? = nil,
        vehicleData: WireValue? = nil,
        certificateBase64: String? = nil,
        accountId: String? = nil,
        climate: WireValue? = nil,
        bluetooth: WireValue? = nil,
        keyInfo: WireValue? = nil
    ) {
        self.type = type
        self.pubKey = pubKey
        self.jwtData = jwtData
        self.vehicleData = vehicleData
        self.certificateBase64 = certificateBase64
        self.accountId = accountId
        self.climate = climate
        self.bluetooth = bluetooth
        self.keyInfo = keyInfo
    }

    /// `WCSession.sendMessage` için yalnızca property-list türleri içeren sözlük.
    public func toWireDictionary() -> [String: Any] {
        var m: [String: Any] = ["type": type.code]
        if let pubKey { m["pubKey"] = pubKey }
        if let jwtData = jwtData?.propertyList { m["jwtData"] = jwtData }
        if let vehicleData = vehicleData?.propertyList { m["vehicleData"] = vehicleData }
        if let certificateBase64 { m["certificateBase64"] = certificateBase64 }
        if let accountId { m["accountId"] = accountId }
        if let climate = climate?.propertyList { m["climate"] = climate }
        if let bluetooth = bluetooth?.propertyList { m["bluetooth"] = bluetooth }
        if let keyInfo = keyInfo?.propertyList { m["keyInfo"] = keyInfo }
        return m
    }

    public static func tryParse(_ raw: Any?) -> WireMessage? {
        guard case .map(let m) = WireValue(native: raw) else { return nil }
        let typeValue = m["type"].flatMap { $0 == .null ? nil : $0 } ?? m["messageType"]
        guard let type = WatchMessageType.fromWire(typeValue) else { return nil }
        return WireMessage(
            type: type,
            pubKey: text(m["pubKey"]),
            jwtData: present(m["jwtData"]),
            vehicleData: present(m["vehicleData"]),
            certificateBase64: text(m["certificateBase64"]),
            accountId: text(m["accountId"]),
            climate: present(m["climate"]),
            bluetooth: present(m["bluetooth"]),
            keyInfo: present(m["keyInfo"])
        )
    }

    private static func present(_ v: WireValue?) -> WireValue? { v == .null ? nil : v }

    private static func text(_ v: WireValue?) -> String? {
        guard let s = v?.string, !s.isBlank else { return nil }
        return s
    }
}

extension WireMessage: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { "WireMessage(\(type.wireName))" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: ["type": type.wireName]) }
}

/// Telefon tarafı `WatchMessage.certificateBase64` sözleşmesiyle ortak kurallar.
public enum WatchWireValidation {
    public static let certificateByteLength = 247

    /// 65 baytlık `04 || X || Y` anahtarını küçük harfli 130 hex'e normalize eder.
    public static func normalizePublicKeyHex(_ raw: String?) -> String? {
        guard let s = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              s.utf8.count == 130, s.hasPrefix("04"), Hex.decode(s) != nil
        else { return nil }
        return s
    }

    /// Sertifikayı çözer; tam 247 bayt değilse nil döner.
    public static func decodeCertificateBase64(_ raw: String?) -> Bytes? {
        guard let input = raw?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        // Bazı sunucu/JSON üreticileri base64'ü satır sonlarıyla veya URL-safe
        // alfabeyle döndürebilir. Dart çözücüsü bunları tolere ettiği için
        // telefon başarılı sanabilir; Foundation'ın katı çözücüsü ise reddeder.
        var s = input.filter { !$0.isWhitespace }
        s = s.replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = s.count % 4
        guard remainder != 1 else { return nil }
        if remainder > 0 { s += String(repeating: "=", count: 4 - remainder) }
        guard let data = Data(base64Encoded: s), data.count == certificateByteLength else { return nil }
        return Bytes(data)
    }

    public static func isValidCertificateBase64(_ raw: String?) -> Bool {
        decodeCertificateBase64(raw) != nil
    }
}

extension String {
    var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Kırpılmış, en çok `limit` karakter; boşsa nil.
    func normalized(limit: Int) -> String? {
        let s = String(trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
        return s.isEmpty ? nil : s
    }
}

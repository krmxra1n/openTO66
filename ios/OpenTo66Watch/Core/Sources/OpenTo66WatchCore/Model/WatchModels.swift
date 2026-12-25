import Foundation

/// Telefondan gelen `jwtData` alanının yalnızca bilinen parçaları. UI durumuna konmaz.
public struct WatchTokens: Codable, Sendable, Equatable {
    public var accessToken: String?
    public var refreshToken: String?
    public var expiresAtMs: Int64?
    public var tokenType: String?

    public init(accessToken: String?, refreshToken: String?, expiresAtMs: Int64?, tokenType: String?) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAtMs = expiresAtMs
        self.tokenType = tokenType
    }

    public var hasAccessToken: Bool { !(accessToken ?? "").isBlank }

    public static func fromWire(_ raw: WireValue?) -> WatchTokens? {
        guard let map = raw?.map,
              let access = map["accessToken"]?.string, !access.isBlank
        else { return nil }
        let refresh = map["refreshToken"]?.string
        let type = (map["tokenType"]?.string).map { String($0.prefix(64)) }
        return WatchTokens(
            accessToken: access,
            refreshToken: (refresh ?? "").isBlank ? nil : refresh,
            expiresAtMs: (map["expiresAtMs"]?.finiteDouble).flatMap { Int64(exactly: $0.rounded(.towardZero)) },
            tokenType: (type ?? "").isBlank ? nil : type
        )
    }
}

extension WatchTokens: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { "WatchTokens(redacted)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: []) }
}

public struct WatchQuantity: Codable, Sendable, Equatable {
    public var value: Double?
    public var unit: String?

    public init(value: Double?, unit: String?) {
        self.value = value
        self.unit = unit
    }

    static func fromWire(_ raw: WireValue?) -> WatchQuantity? {
        guard let map = raw?.map else { return nil }
        let value = map["value"]?.finiteDouble
        let unit = map["unit"]?.string?.normalized(limit: 16)
        if value == nil && unit == nil { return nil }
        return WatchQuantity(value: value, unit: unit)
    }
}

public struct WatchTire: Codable, Sendable, Equatable {
    public var pressure: WatchQuantity?
    public var temperature: WatchQuantity?

    static func fromWire(_ raw: WireValue?) -> WatchTire? {
        guard let map = raw?.map else { return nil }
        let p = WatchQuantity.fromWire(map["pressure"])
        let t = WatchQuantity.fromWire(map["temperature"])
        return p == nil && t == nil ? nil : WatchTire(pressure: p, temperature: t)
    }
}

/// Klima durumu. Komutu telefon buluta gönderir; saat yalnızca uzaktan kumandadır.
public struct WatchClimate: Codable, Sendable, Equatable {
    /// Aracın kabul ettiği hedef sıcaklıklar (telefondaki sınırlarla aynı).
    public static let targets = 16...30

    /// Araç durumu bildirmediyse `nil`.
    public var isOn: Bool?
    public var targetC: Int
    /// İstek gönderildi, araç henüz uygulamadı.
    public var isPending: Bool

    public init(isOn: Bool?, targetC: Int, isPending: Bool = false) {
        self.isOn = isOn
        self.targetC = min(Self.targets.upperBound, max(Self.targets.lowerBound, targetC))
        self.isPending = isPending
    }

    static func fromWire(_ raw: WireValue?) -> WatchClimate? {
        guard let map = raw?.map, let target = map["target"]?.finiteDouble else { return nil }
        // Önce sınırla: aşırı büyük bir değer Int dönüşümünü çökertmesin.
        let bounded = min(Double(targets.upperBound), max(Double(targets.lowerBound), target))
        return WatchClimate(
            isOn: map["on"]?.bool, targetC: Int(bounded.rounded()), isPending: map["pending"]?.bool ?? false
        )
    }

    static func request(on: Bool, targetC: Int) -> WireValue {
        WireValue(native: ["on": on, "target": targetC])
    }
}

/// Telefondaki `buildWatchVehicleData` çıktısının salt-okunur kopyası.
/// Bilinmeyen alanlar (gelecekte eklenebilecek VIN/konum dahil) alınmaz.
public struct WatchVehicleData: Codable, Sendable, Equatable {
    public var batteryPercent: Int?
    public var range: WatchQuantity?
    public var batteryEnergyKwh: Double?
    public var isCharging: Bool?
    public var chargeMode: String?
    public var driveMode: String?
    public var lowVoltagePercent: Int?
    public var outsideTemp: WatchQuantity?
    public var insideTemp: WatchQuantity?
    public var odometer: WatchQuantity?
    public var lastSyncAt: String?
    public var fetchedAt: String?
    public var tires: [String: WatchTire] = [:]
    /// Telefonda seçili araç görünümü, ör. `suv_lacivert`.
    public var look: String?
    public var climate: WatchClimate?

    private static let tireKeys: Set<String> = ["frontLeft", "frontRight", "rearLeft", "rearRight"]

    public var isEmpty: Bool { self == WatchVehicleData() }

    public init() {}

    public static func fromWire(_ raw: WireValue?) -> WatchVehicleData? {
        guard let map = raw?.map else { return nil }
        func percent(_ key: String) -> Int? {
            // Önce sınırla: aşırı büyük bir değer Int dönüşümünü çökertmesin.
            (map[key]?.finiteDouble).map { Int(min(100, max(0, $0)).rounded()) }
        }
        var v = WatchVehicleData()
        v.batteryPercent = percent("batteryPercent")
        v.range = .fromWire(map["range"])
        v.batteryEnergyKwh = (map["batteryEnergyKwh"]?.finiteDouble).flatMap { $0 >= 0 ? $0 : nil }
        v.isCharging = map["isCharging"]?.bool
        v.chargeMode = map["chargeMode"]?.string?.normalized(limit: 64)
        v.driveMode = map["driveMode"]?.string?.normalized(limit: 64)
        v.lowVoltagePercent = percent("lowVoltagePercent")
        v.outsideTemp = .fromWire(map["outsideTemp"])
        v.insideTemp = .fromWire(map["insideTemp"])
        v.odometer = .fromWire(map["odometer"])
        v.lastSyncAt = map["lastSyncAt"]?.string?.normalized(limit: 128)
        v.fetchedAt = map["fetchedAt"]?.string?.normalized(limit: 128)
        v.look = map["look"]?.string?.normalized(limit: 32)
        v.climate = .fromWire(map["climate"])
        for (key, value) in map["tires"]?.map ?? [:] where tireKeys.contains(key) {
            v.tires[key] = WatchTire.fromWire(value)
        }
        return v.isEmpty ? nil : v
    }
}

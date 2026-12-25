import Foundation

/// Saat kadranında görünen son araç bilgisi. Kimlik, konum ve oturum içermez.
public struct FaceSnapshot: Codable, Equatable, Sendable {
    /// Bu süreden eski veri soluk gösterilir ve "şarjda" denmez (telefondaki
    /// widget'larla aynı kural).
    public static let staleAfter: TimeInterval = 2 * 60 * 60

    public var batteryPercent: Int
    /// Hazır yazı: "294 km".
    public var range: String?
    public var isCharging: Bool
    public var updatedAt: Date

    public init(batteryPercent: Int, range: String?, isCharging: Bool, updatedAt: Date) {
        self.batteryPercent = batteryPercent
        self.range = range
        self.isCharging = isCharging
        self.updatedAt = updatedAt
    }

    /// Bataryası bilinmeyen araç için kadranda gösterilecek bir şey yoktur.
    public init?(_ vehicle: WatchVehicleData, updatedAt: Date) {
        guard let percent = vehicle.batteryPercent else { return nil }
        self.init(
            batteryPercent: min(max(percent, 0), 100),
            range: WatchTexts.quantity(vehicle.range),
            isCharging: vehicle.isCharging == true,
            updatedAt: updatedAt
        )
    }

    public func isStale(at date: Date) -> Bool { date.timeIntervalSince(updatedAt) > Self.staleAfter }
    public func showsCharging(at date: Date) -> Bool { isCharging && !isStale(at: date) }
}

/// Uygulamanın yazdığı, kadranın okuduğu ortak alan.
///
/// İmzalayan araç ortak alana izin vermediyse kadran veriyi göremez; o zaman
/// yalnızca araç simgesini gösterir ve uygulamayı açmaya devam eder.
public struct FaceStore {
    static let key = "kadran.v1"

    private let defaults: UserDefaults?

    public init(defaults: UserDefaults? = UserDefaults(suiteName: SharedGroup.identifier)) {
        self.defaults = defaults
    }

    public func load() -> FaceSnapshot? {
        guard let data = defaults?.data(forKey: Self.key) else { return nil }
        return try? JSONDecoder().decode(FaceSnapshot.self, from: data)
    }

    /// Yazar; kadranın yeniden çizilmesi gerekiyorsa `true` döner. Yalnızca
    /// saati değişen aynı bilgi, bilgi eskimeden önce yeniden çizdirmez.
    @discardableResult
    public func save(_ snapshot: FaceSnapshot?) -> Bool {
        let old = load()
        guard let snapshot else {
            defaults?.removeObject(forKey: Self.key)
            return old != nil
        }
        guard snapshot != old, let data = try? JSONEncoder().encode(snapshot) else { return false }
        defaults?.set(data, forKey: Self.key)
        guard let old else { return true }
        return old.batteryPercent != snapshot.batteryPercent
            || old.range != snapshot.range
            || old.isCharging != snapshot.isCharging
            || snapshot.updatedAt.timeIntervalSince(old.updatedAt) >= 15 * 60
    }
}

/// Kadrandan açılışta gidilecek yer.
public enum FaceLink: String, Sendable {
    case home, key

    public var url: URL { URL(string: "opento66-saat://\(rawValue)")! }

    public init?(_ url: URL) {
        guard url.scheme == "opento66-saat", let host = url.host else { return nil }
        self.init(rawValue: host)
    }
}

/// `Widget.kind` adları (docs/WIDGETLAR.md).
public enum FaceKind {
    public static let battery = "OpenTo66FaceBattery"
    public static let key = "OpenTo66FaceKey"
}

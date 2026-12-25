import Foundation

/// Şifreli blob deposu; saatte Keychain ile uygulanır.
public protocol SecureBlobStore: Sendable {
    func read() async throws -> Data?
    func write(_ value: Data) async throws
    func clear() async throws
}

public struct PersistedWatchState: Codable, Sendable, Equatable {
    public var accountId: String?
    public var tokens: WatchTokens?
    public var vehicle: WatchVehicleData?
    public var certificateBase64: String?
    public var certificatePublicKeyHex: String?
    public var samPublicKeyHex: String?
    public var car: RememberedCar?
    /// Telefondaki API dosyasından; oturumla birlikte silinir.
    public var bluetooth: CarBluetooth?

    /// Yenilenen sertifika araçta bir kez çalışana kadar yedekte tutulan eskisi.
    var previousCertificateBase64: String?
    /// Araçta çalışmayan yenisi: telefon yine yollasa da kullanılmaz.
    var rejectedCertificateBase64: String?
    var renewalAskedAtMs: Int64?

    public init(
        accountId: String? = nil,
        tokens: WatchTokens? = nil,
        vehicle: WatchVehicleData? = nil,
        certificateBase64: String? = nil,
        certificatePublicKeyHex: String? = nil,
        samPublicKeyHex: String? = nil,
        car: RememberedCar? = nil,
        bluetooth: CarBluetooth? = nil
    ) {
        self.accountId = accountId
        self.tokens = tokens
        self.vehicle = vehicle
        self.certificateBase64 = certificateBase64
        self.certificatePublicKeyHex = certificatePublicKeyHex
        self.samPublicKeyHex = samPublicKeyHex
        self.car = car
        self.bluetooth = bluetooth
    }

    public var hasSession: Bool {
        !(accountId ?? "").isBlank || tokens?.hasAccessToken == true
    }

    var hasCertificateData: Bool { certificateBase64 != nil || certificatePublicKeyHex != nil }

    mutating func removeCertificate() {
        certificateBase64 = nil
        certificatePublicKeyHex = nil
        previousCertificateBase64 = nil
        rejectedCertificateBase64 = nil
        renewalAskedAtMs = nil
    }
}

extension PersistedWatchState: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { "PersistedWatchState(redacted)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: []) }
}

/// Şifreli blob ile tipli saat durumu arasındaki tek JSON sınırı.
public struct WatchStateStore: Sendable {
    private let blobs: any SecureBlobStore

    public init(blobs: any SecureBlobStore) { self.blobs = blobs }

    /// Bozuk JSON "durum yok" sayılır; depolama hatası fırlatılır.
    public func load() async throws -> PersistedWatchState? {
        guard let data = try await blobs.read() else { return nil }
        return try? JSONDecoder().decode(PersistedWatchState.self, from: data)
    }

    public func save(_ value: PersistedWatchState) async throws {
        try await blobs.write(try JSONEncoder().encode(value))
    }

    public func clear() async throws { try await blobs.clear() }
}

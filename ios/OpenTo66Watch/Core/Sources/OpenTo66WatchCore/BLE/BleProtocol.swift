import Foundation

/// Protokolün sabit ölçüleri. Aracın adı ve GATT kimlikleri kodda yoktur: `CarBluetooth`.
public enum BleGatt {
    public static let attMtu = 247
    public static let hlcHeaderLength = 8
    /// Bunun altındaki MTU ile el sıkışma başlatılmaz (referans: MIN_MTU + 9).
    public static let minimumUsableMtu = HlcCodec.minMtu + 9

    /// Reklam adı ön eki; sondaki boşluk reklamda düşebildiği için iki yan da kırpılır.
    public static func matchesDeviceName(_ name: String?, prefix: String) -> Bool {
        guard let name else { return false }
        return name.trimmingTrailingSpaces().hasPrefix(prefix.trimmingTrailingSpaces())
    }

    /// `expected` biliniyorsa yalnızca o araç kabul edilir.
    static func isSameCar(_ name: String, as expected: String?) -> Bool {
        expected.map { $0.trimmingTrailingSpaces() == name.trimmingTrailingSpaces() } ?? true
    }

    /// CoreBluetooth'ta MTU isteği yoktur; ATT MTU sistemce belirlenir.
    ///
    /// HLc paketi (8 + 239 = 247 bayt) ATT MTU-3 sınırını aşabilir; cevaplı
    /// yazmada CoreBluetooth bunu Prepare/Execute (uzun yazma) ile böler.
    /// Araç bu blok boyutunu bekler. Bu yüzden paket sınırı cevaplı yazma
    /// sınırından alınır; bağlantının gerçek ATT MTU'su (`withoutResponse + 3`)
    /// kullanılamayacak kadar küçükse o değer dönülür ve controller bağlantıyı
    /// reddeder.
    public static func packetLimit(requested: Int, maxWithResponse: Int, maxWithoutResponse: Int) -> Int {
        let attMtu = maxWithoutResponse + 3
        if attMtu < minimumUsableMtu { return attMtu }
        return min(requested, maxWithResponse)
    }
}

/// Aracın Bluetooth adı ön eki ve GATT kimlikleri. Telefon bunları kullanıcının API
/// dosyasından okuyup oturumla birlikte yollar (`bluetooth` alanı).
public struct CarBluetooth: Codable, Sendable, Equatable {
    public let namePrefix: String
    public let service: String
    public let command: String
    public let status: String

    public init(namePrefix: String, service: String, command: String, status: String) {
        self.namePrefix = namePrefix
        self.service = service
        self.command = command
        self.status = status
    }

    public func characteristic(_ type: SmartAccessChar) -> String {
        switch type {
        case .command: return command
        case .status: return status
        }
    }

    /// Bir alan eksik veya bozuksa nil: yarım bilgiyle radyo açılmaz ve geçersiz
    /// bir kimlik CoreBluetooth'a hiç verilmez.
    public static func fromWire(_ raw: WireValue?) -> CarBluetooth? {
        guard let map = raw?.map else { return nil }
        func text(_ key: String) -> String? {
            guard let value = map[key]?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                  (1...64).contains(value.count)
            else { return nil }
            return value
        }
        func id(_ key: String) -> String? { text(key).flatMap { UUID(uuidString: $0)?.uuidString.lowercased() } }
        guard let namePrefix = text("namePrefix"),
              let service = id("service"), let command = id("command"), let status = id("status")
        else { return nil }
        return CarBluetooth(namePrefix: namePrefix, service: service, command: command, status: status)
    }
}

private extension String {
    func trimmingTrailingSpaces() -> String {
        var s = Substring(self)
        while s.last?.isWhitespace == true { s.removeLast() }
        return String(s)
    }
}

/// Araç BLE protokolü mesaj kimlikleri.
public enum BleMsg {
    public static let requestUserCertificate: UInt8 = 0x10
    public static let requestSignedChallenge: UInt8 = 0x11
    public static let requestAppUserCmd: UInt8 = 0x12
    public static let requestPermissionCmd: UInt8 = 0x13
    public static let requestSamAppStatus: UInt8 = 0x14

    public static let userCertificateMsg: UInt8 = 0x21
    public static let signedChallengeMsg: UInt8 = 0x22
    public static let appUserCmdMsg: UInt8 = 0x23
    public static let samAppStatusMsg: UInt8 = 0x26
    public static let randChallengeMsg: UInt8 = 0x27

    public static func isIlc(_ id: UInt8) -> Bool { (0x10...0x1f).contains(id) }
    public static func isHlc(_ id: UInt8) -> Bool { (0x21...0x2f).contains(id) }
}

/// Belgelenmiş araç komutları. STOP KOMUTU YOKTUR.
public enum CarCommand: UInt8, CaseIterable, Sendable, Identifiable {
    case doorClose = 0x01
    case doorOpen = 0x02
    case trunkOpen = 0x04
    case trunkClose = 0x05
    case carStart = 0x0e

    public var id: UInt8 { rawValue }

    public var displayName: String {
        switch self {
        case .doorClose: return "Kilitle"
        case .doorOpen: return "Kilidi aç"
        case .trunkOpen: return "Bagajı aç"
        case .trunkClose: return "Bagajı kapat"
        case .carStart: return "Aracı çalıştır"
        }
    }
}

public enum CommandRejection: Sendable, Equatable {
    case featureFlagDisabled
    case notApproved
    case unsupportedCommand
    case notReady
    case busy
    case staleStatus
    case engineNotStartable
    case unsafeCondition
}

public struct BleProtocolError: Error, Equatable, Sendable, LocalizedError {
    public enum Kind: Equatable, Sendable {
        case hlc, ilc, message, handshake, transport, pairing, commandFailed, counter
        case commandRejected(CommandRejection)
    }

    public let kind: Kind
    public let message: String
    public let retryable: Bool

    public var errorDescription: String? { message }

    static func hlc(_ m: String) -> Self { .init(kind: .hlc, message: m, retryable: false) }
    static func ilc(_ m: String) -> Self { .init(kind: .ilc, message: m, retryable: false) }
    static func message(_ m: String) -> Self { .init(kind: .message, message: m, retryable: false) }
    static func handshake(_ m: String, retryable: Bool = false) -> Self {
        .init(kind: .handshake, message: m, retryable: retryable)
    }
    static func commandFailed(_ m: String) -> Self { .init(kind: .commandFailed, message: m, retryable: false) }
    static func rejected(_ r: CommandRejection, _ m: String) -> Self {
        .init(kind: .commandRejected(r), message: m, retryable: false)
    }
    public static func transport(_ m: String, retryable: Bool = true) -> Self {
        .init(kind: .transport, message: m, retryable: retryable)
    }

    /// Araç bu saatin eşleşme kaydını silmiş. Saatteki eşleşme de kaldırılmadan
    /// yeniden denemek sonucu değiştirmez.
    public static let pairingLost = Self(
        kind: .pairing, message: "Araç bu saatin eşleşmesini silmiş.", retryable: false
    )
    /// Abonelik yanıtsız kaldı: sistem eşleştirme kodunu soruyor olabilir.
    public static let pairingPending = Self(
        kind: .pairing, message: "Eşleştirme kodu bekleniyor olabilir.", retryable: true
    )
}

public enum SmartAccessState: Sendable, Equatable, CaseIterable {
    case idle, scanning, connecting, discovering, negotiatingMtu, subscribing
    case handshaking, ready, commandInFlight, disconnected, failed

    /// Yeni bağlantı başlatılabilen durumlar.
    public var isInactive: Bool { self == .idle || self == .disconnected || self == .failed }
}

public struct SmartAccessTimeouts: Sendable {
    public var scanMs = 15_000
    public var connectMs = 15_000
    public var subscribeMs = 5_000
    public var handshakeMs = 20_000
    /// İlk eşleştirmede kullanıcının 6 haneli kodu girmesi için.
    public var pairingMs = 45_000
    public var commandChallengeMs = 5_000
    public var commandAckMs = 5_000
    public var maxStatusAgeMs: Int64 = 15_000

    public init() {}
}

/// Son bağlanılan araç: CoreBluetooth kimliği ve reklam adı. Tarama başka bir
/// aracı seçmesin diye saklanır.
public struct RememberedCar: Codable, Sendable, Equatable, CustomStringConvertible {
    public var deviceId: String
    public var name: String?

    public init(deviceId: String, name: String?) {
        self.deviceId = deviceId
        self.name = name
    }

    public var description: String { "RememberedCar(redacted)" }
}

/// Bağlantı isteğinin aracı ne kadar bekleyeceği.
public enum LinkWait: Sendable, Equatable {
    case standard
    case milliseconds(Int)
    /// Araç menzile girene kadar açık kalır (uygulama arka plandayken).
    case untilInRange
}

/// Her komut çağrısında ayrıca oluşturulur; saklanmaz.
public struct CommandApproval: Sendable, Equatable {
    public let userConfirmed: Bool
    public let safeConditionConfirmed: Bool

    public init(userConfirmed: Bool, safeConditionConfirmed: Bool) {
        self.userConfirmed = userConfirmed
        self.safeConditionConfirmed = safeConditionConfirmed
    }

    public var isComplete: Bool { userConfirmed && safeConditionConfirmed }
}

public struct CommandResult: Sendable, Equatable {
    public let command: CarCommand
    public let completedAtMs: Int64
}

public struct VerifiedCarStatus: Sendable, Equatable {
    public let status: CarStatus
    public let counter: Int64
    public let receivedAtMs: Int64

    public init(status: CarStatus, counter: Int64, receivedAtMs: Int64) {
        self.status = status
        self.counter = counter
        self.receivedAtMs = receivedAtMs
    }

    /// Saat geri alınmışsa yaş bilinemez; negatif değer de bayat sayılır.
    public func isFresh(nowMs: Int64, maxAgeMs: Int64) -> Bool {
        (0...maxAgeMs).contains(nowMs - receivedAtMs)
    }
}

public enum SmartAccessEventType: Sendable, Equatable {
    case info, warning, protocolError, samKeyLearned, carAuthenticated, statusRejected, commandWritten
}

public struct SmartAccessEvent: Sendable, Equatable {
    public let type: SmartAccessEventType
    public let message: String
    public let atMs: Int64
}

public enum SmartAccessChar: Sendable, Hashable, CaseIterable { case command, status }

public enum BleLinkState: Sendable, Equatable { case disconnected, connecting, connected }

public struct BleScanResult: Sendable, Equatable, CustomStringConvertible {
    public let deviceId: String
    public let name: String
    public let rssi: Int

    public init(deviceId: String, name: String, rssi: Int) {
        self.deviceId = deviceId
        self.name = name
        self.rssi = rssi
    }

    public var description: String { "BleScanResult(rssi=\(rssi))" }
}

/// Native BLE taşıması. Yalnızca cevaplı yazma ve bildirim kullanılır; hiçbir
/// yazma otomatik tekrarlanmaz.
public protocol BleTransport: Sendable {
    var linkState: StateBox<BleLinkState> { get }

    func scan(devicePrefix: String) -> AsyncThrowingStream<BleScanResult, Error>
    /// `timeoutMs` nil ise araç menzile girene kadar beklenir.
    func connect(deviceId: String, timeoutMs: Int?) async throws
    func discoverServices(_ car: CarBluetooth) async throws
    /// Kullanılabilir HLc paket sınırını döndürür (iOS'ta pazarlık yoktur).
    func requestMtu(_ mtu: Int) async throws -> Int
    func subscribe(_ characteristic: SmartAccessChar, timeoutMs: Int) async throws -> AsyncStream<Bytes>
    /// Abone olunmuş karakteristiğin bildirimini durdurur veya sürdürür; akış aynı kalır.
    func setNotifying(_ characteristic: SmartAccessChar, _ enabled: Bool) async throws
    func writeRequest(_ characteristic: SmartAccessChar, _ value: Bytes) async throws
    func disconnect() async
}

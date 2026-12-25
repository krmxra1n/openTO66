/// 15 baytlık CarStatus.
///
/// Kilit, bagaj ve sağ ön cam gerçek araçta doğrulandı. Kapılar ve diğer camlar
/// adlarına göre yorumlanır.
public struct CarStatus: Sendable, Equatable, CustomStringConvertible {
    public static let length = BleMessageSizes.carStatus
    public let raw: Bytes

    public init(bytes: Bytes) throws {
        guard bytes.count == Self.length else { throw BleProtocolError.message("CarStatus 15 bayt olmalı.") }
        raw = bytes
    }

    public var canStart: UInt8 { raw[0] }
    public var isInRange: UInt8 { raw[1] }
    public var vehLockState: UInt8 { raw[2] }
    public var ajarDriver: UInt8 { raw[3] }
    public var ajarCoDriver: UInt8 { raw[4] }
    public var ajarRearLeft: UInt8 { raw[5] }
    public var ajarRearRight: UInt8 { raw[6] }
    public var ajarTrunkLid: UInt8 { raw[7] }
    public var windowFrontLeft: UInt8 { raw[8] }
    public var windowFrontRight: UInt8 { raw[9] }
    public var windowRearLeft: UInt8 { raw[10] }
    public var windowRearRight: UInt8 { raw[11] }
    public var canETGOpen: UInt8 { raw[12] }
    public var canWindowOpenClose: UInt8 { raw[13] }
    public var vehStat: UInt8 { raw[14] }

    /// 1 kilitli, 2 açık; bilinmeyen değer `nil`.
    public var isLocked: Bool? {
        switch vehLockState {
        case 1: return true
        case 2: return false
        default: return nil
        }
    }

    public var isTrunkOpen: Bool { ajarTrunkLid != 0 }
    public var hasOpenDoor: Bool { [ajarDriver, ajarCoDriver, ajarRearLeft, ajarRearRight].contains { $0 != 0 } }
    /// Cam baytı 0 kapalı, 200 tam açıktır.
    public var hasOpenWindow: Bool {
        [windowFrontLeft, windowFrontRight, windowRearLeft, windowRearRight].contains { $0 != 0 }
    }

    public var description: String { "CarStatus(len=15)" }
}

public enum CarStatusRejection: String, Sendable, Equatable {
    case malformed = "Malformed"
    case invalidSignature = "InvalidSignature"
    case counterNotIncreasing = "CounterNotIncreasing"
}

public enum CarStatusVerdict: Sendable, Equatable {
    case accepted(CarStatus, counter: Int64)
    case rejected(CarStatusRejection)
}

/// Yalnızca kesin artan sayaçları kabul eder.
public struct CounterGuard: Sendable {
    public private(set) var lastAccepted: Int64?

    public init(initial: Int64? = nil) { lastAccepted = initial }

    public func isFresh(_ counter: Int64) -> Bool { lastAccepted.map { counter > $0 } ?? true }

    public mutating func commit(_ counter: Int64) throws {
        guard isFresh(counter) else {
            throw BleProtocolError(kind: .counter, message: "Sayaç artmıyor.", retryable: false)
        }
        lastAccepted = counter
    }
}

public struct CarStatusVerifier: Sendable {
    private let samKey: Bytes
    private var counters: CounterGuard

    public init(samPublicKey: Bytes, counters: CounterGuard = CounterGuard()) throws {
        guard EcdsaP256.isValidPublicKey(samPublicKey) else {
            throw BleProtocolError.message("SAM public key P-256 eğrisi üzerinde değil.")
        }
        samKey = samPublicKey
        self.counters = counters
    }

    public mutating func verify(_ payload: Bytes) -> CarStatusVerdict {
        guard let msg = try? BleMessages.parseCarStatus(payload) else { return .rejected(.malformed) }
        guard EcdsaP256.verify(data: msg.signedData, signature: msg.signature, publicKey: samKey) else {
            return .rejected(.invalidSignature)
        }
        guard (try? counters.commit(msg.counter)) != nil else { return .rejected(.counterNotIncreasing) }
        return .accepted(msg.status, counter: msg.counter)
    }
}

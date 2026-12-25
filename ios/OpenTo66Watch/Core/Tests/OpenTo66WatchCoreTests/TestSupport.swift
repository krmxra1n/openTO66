import Foundation
import XCTest
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
@testable import OpenTo66WatchCore

/// Secure Enclave yerine geçen yazılım anahtarı. İmza, saatteki yolla aynı
/// biçimde önce DER üretip ham `r‖s`'ye çevrilir.
struct SyntheticKeyPair: WatchSigner {
    private let key = P256.Signing.PrivateKey()

    var publicKey65: Bytes { Bytes(key.publicKey.x963Representation) }
    var publicKeyHex: String { Hex.encode(publicKey65) }

    func signRaw(_ data: Bytes) throws -> Bytes {
        try EcdsaP256.derToRaw(Bytes(key.signature(for: Data(data)).derRepresentation))
    }

    func sign(_ data: Bytes) async throws -> Bytes { try signRaw(data) }
}

let testIdentity = SyntheticKeyPair()
let testPublicKey = testIdentity.publicKeyHex

func syntheticCertificate(_ publicKey65: Bytes) -> Bytes {
    var cert = (0..<247).map { UInt8($0 % 251) }
    cert.replaceSubrange(54..<119, with: publicKey65)
    return cert
}

func certificateBase64(_ publicKey65: Bytes = testIdentity.publicKey65) -> String {
    Data(syntheticCertificate(publicKey65)).base64EncodedString()
}

func counterLe6(_ counter: Int64) -> Bytes { (0..<6).map { UInt8((counter >> (8 * Int64($0))) & 0xff) } }

let startableStatus: Bytes = [1] + Bytes(repeating: 0, count: 14)

func carStatusPayload(_ sam: SyntheticKeyPair, counter: Int64, status: Bytes = startableStatus) throws -> Bytes {
    let signed = status + counterLe6(counter)
    return signed + (try sam.signRaw(signed))
}

func carSignedChallengePayload(_ sam: SyntheticKeyPair, challenge: Bytes, counter: Int64) throws -> Bytes {
    let signed = challenge + counterLe6(counter)
    return signed + (try sam.signRaw(signed))
}

/// Araçtan gelen HLc blokları: başlıkta totalLen ve dataLen yer değiştirir.
func carHlc(_ command: UInt8, _ payload: Bytes, blockSize: Int = 239) -> [Bytes] {
    let total = (payload.count + blockSize - 1) / blockSize
    return (0..<total).map { i in
        let chunk = Bytes(payload[(i * blockSize)..<min((i + 1) * blockSize, payload.count)])
        return [command, UInt8(i + 1)] + le16(payload.count) + le16(chunk.count) + le16(total) + chunk
    }
}

final class Box<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.locked { stored } }
        set { lock.locked { stored = newValue } }
    }
    func update(_ body: (inout Value) -> Void) { lock.locked { body(&stored) } }
}

func tokenMap(access: String = "test-access-token", refresh: String = "test-refresh-token") -> [String: Any] {
    ["accessToken": access, "refreshToken": refresh, "expiresAtMs": 1_900_000_000_000, "tokenType": "Bearer"]
}

func vehicleMap(_ batteryPercent: Int = 79) -> [String: Any] {
    [
        "batteryPercent": batteryPercent,
        "range": ["value": 412.5, "unit": "km"] as [String: Any],
        "batteryEnergyKwh": 61.2,
        "isCharging": false,
        "driveMode": "Konfor",
        "lowVoltagePercent": 87,
        "outsideTemp": ["value": 12.0, "unit": "°C"] as [String: Any],
        "tires": [
            "frontLeft": [
                "pressure": ["value": 2.4, "unit": "bar"] as [String: Any],
                "temperature": ["value": 21.0, "unit": "°C"] as [String: Any],
            ]
        ],
        "fetchedAt": "2026-12-23T16:00:00.000Z",
    ]
}

/// `docs/api-ornek.json` içindeki uydurma araç.
let testBluetooth = CarBluetooth(
    namePrefix: "Example Car",
    service: "00000000-0000-4000-8000-000000000001",
    command: "00000000-0000-4000-8000-000000000002",
    status: "00000000-0000-4000-8000-000000000003"
)

func bluetoothMap() -> [String: Any] {
    [
        "namePrefix": testBluetooth.namePrefix, "service": testBluetooth.service,
        "command": testBluetooth.command, "status": testBluetooth.status,
    ]
}

func initialContext(
    access: String = "test-access-token",
    batteryPercent: Int = 79,
    certificateBase64: String? = nil
) -> WireMessage {
    var map: [String: Any] = [
        "type": 0, "accountId": "user-123", "jwtData": tokenMap(access: access), "vehicleData": vehicleMap(batteryPercent),
        "bluetooth": bluetoothMap(),
    ]
    if let certificateBase64 { map["certificateBase64"] = certificateBase64 }
    return WireMessage.tryParse(map)!
}

func certificateMessage(_ cert: String = certificateBase64()) -> WireMessage {
    WireMessage(type: .watchCertShared, certificateBase64: cert)
}

struct TestFailure: Error {}

actor InMemoryBlobStore: SecureBlobStore {
    private(set) var value: Data?
    private let failWrites: Bool

    init(_ value: Data? = nil, failWrites: Bool = false) {
        self.value = value
        self.failWrites = failWrites
    }

    func read() -> Data? { value }
    func write(_ value: Data) throws {
        if failWrites { throw TestFailure() }
        self.value = value
    }
    func clear() { value = nil }
}

actor FakeWatchKeyStore: WatchKeyStore {
    private(set) var present: Bool
    private(set) var generated = 0
    private let fail: Bool

    init(present: Bool = false, fail: Bool = false) {
        self.present = present
        self.fail = fail
    }

    func hasKey() throws -> Bool {
        if fail { throw TestFailure() }
        return present
    }

    func ensureKey() throws -> WatchKeyIdentity {
        if fail { throw TestFailure() }
        if !present {
            present = true
            generated += 1
        }
        return WatchKeyIdentity(publicKeyHex: testPublicKey)
    }

    func deleteKey() { present = false }
    func sign(_ data: Bytes) async throws -> Bytes { try testIdentity.signRaw(data) }
}

final class FakeWatchLink: WatchLink, @unchecked Sendable {
    let messages: AsyncStream<WireMessage>
    let applicationContext = StateBox<WireMessage?>(nil)
    let connection: StateBox<WatchLinkStatus>
    private let sink: AsyncStream<WireMessage>.Continuation

    let sent = Box<[WireMessage]>([])
    let sendFails = Box(false)
    /// Doluysa gönderim, telefon yanıt verene kadar sonuçlanmaz.
    let sendGate = Box<Deferred<Void>?>(nil)
    let startCalls = Box(0)
    let stopCalls = Box(0)

    init(_ status: WatchLinkStatus = .connected) {
        connection = StateBox(status)
        (messages, sink) = AsyncStream.makeStream(of: WireMessage.self)
    }

    var publicKeyRequests: [WireMessage] { sent.value.filter { $0.type == .watchPublishPubKey } }

    func emit(_ message: WireMessage) { sink.yield(message) }
    func start() async throws { startCalls.update { $0 += 1 } }
    func stop() async { stopCalls.update { $0 += 1 } }
    func refreshConnection() async throws {}
    func send(_ message: WireMessage) async throws {
        if let gate = sendGate.value { try await gate.value() }
        if sendFails.value { throw WatchLinkError("test_send_failed") }
        sent.update { $0.append(message) }
    }
}

struct FakeBleWrite: Sendable, Equatable {
    let characteristic: SmartAccessChar
    let bytes: Bytes
}

final class FakeBleTransport: BleTransport, @unchecked Sendable {
    let linkState = StateBox(BleLinkState.disconnected)
    let writes = Box<[FakeBleWrite]>([])
    let onWrite = Box<(@Sendable (SmartAccessChar, Bytes) throws -> Void)?>(nil)
    let mtu = Box(BleGatt.attMtu)
    let scanResults = Box<[BleScanResult]>([])
    let connectedIds = Box<[String]>([])
    let discovered = Box<[CarBluetooth]>([])
    let connectTimeouts = Box<[Int?]>([])
    let connectFailures = Box(0)
    let connectError = Box<BleProtocolError?>(nil)
    /// `false` iken bağlantı isteği araç menzile girene veya süre dolana kadar bekler.
    let isInRange = Box(true)
    let scanCalls = Box(0)
    let disconnectCalls = Box(0)
    let onSubscribe = Box<(@Sendable (SmartAccessChar) throws -> Void)?>(nil)
    let paused = Box<Set<SmartAccessChar>>([])
    /// Araç durum yolluyor mu? Teslim anında bakılır; yoldaki mesaj da düşer.
    let sendsStatus = Box(true)
    /// Bildirim açma/kapama istekleri, sırasıyla.
    let notifyChanges = Box<[Bool]>([])
    private let sinks = Box<[SmartAccessChar: AsyncStream<Bytes>.Continuation]>([:])
    let subscriptionOrder = Box<[SmartAccessChar]>([])
    let subscribeTimeouts = Box<[Int]>([])

    func notify(_ characteristic: SmartAccessChar, _ packets: Bytes...) {
        guard !paused.value.contains(characteristic), characteristic == .command || sendsStatus.value else { return }
        for packet in packets { sinks.value[characteristic]?.yield(packet) }
    }

    func notify(_ characteristic: SmartAccessChar, blocks: [Bytes]) {
        for block in blocks { notify(characteristic, block) }
    }

    func scan(devicePrefix: String) -> AsyncThrowingStream<BleScanResult, Error> {
        scanCalls.update { $0 += 1 }
        let results = scanResults.value.filter { BleGatt.matchesDeviceName($0.name, prefix: devicePrefix) }
        return AsyncThrowingStream { continuation in
            // Sonuç yoksa tarama açık kalır (gerçek radyo gibi).
            for result in results { continuation.yield(result) }
        }
    }

    func connect(deviceId: String, timeoutMs: Int?) async throws {
        connectedIds.update { $0.append(deviceId) }
        connectTimeouts.update { $0.append(timeoutMs) }
        let started = Date()
        while !isInRange.value {
            if let timeoutMs, Date().timeIntervalSince(started) * 1_000 > Double(timeoutMs) {
                throw BleProtocolError.transport("test_out_of_range")
            }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        if let error = connectError.value { throw error }
        if connectFailures.value > 0 {
            connectFailures.update { $0 -= 1 }
            throw BleProtocolError.transport("test_connect_failed")
        }
        paused.value = []
        linkState.set(.connected)
    }

    func discoverServices(_ car: CarBluetooth) async throws { discovered.update { $0.append(car) } }
    func requestMtu(_ requested: Int) async throws -> Int { mtu.value }

    func subscribe(_ characteristic: SmartAccessChar, timeoutMs: Int) async throws -> AsyncStream<Bytes> {
        subscriptionOrder.update { $0.append(characteristic) }
        subscribeTimeouts.update { $0.append(timeoutMs) }
        let (stream, sink) = AsyncStream.makeStream(of: Bytes.self)
        sinks.update { $0[characteristic] = sink }
        try onSubscribe.value?(characteristic)
        return stream
    }

    func setNotifying(_ characteristic: SmartAccessChar, _ enabled: Bool) async throws {
        guard linkState.value == .connected else { throw BleProtocolError.transport("test_not_connected") }
        notifyChanges.update { $0.append(enabled) }
        paused.update { if enabled { $0.remove(characteristic) } else { $0.insert(characteristic) } }
    }

    func writeRequest(_ characteristic: SmartAccessChar, _ value: Bytes) async throws {
        guard linkState.value == .connected else { throw BleProtocolError.transport("test_not_connected") }
        writes.update { $0.append(FakeBleWrite(characteristic: characteristic, bytes: value)) }
        try onWrite.value?(characteristic, value)
    }

    func disconnect() async {
        disconnectCalls.update { $0 += 1 }
        linkState.set(.disconnected)
    }
}

/// Koşul sağlanana kadar bekler; süre yalnızca hata durumunda dolar.
func eventually(
    _ what: String, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line,
    _ condition: () async -> Bool
) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() { return }
        try await Task.sleep(nanoseconds: 2_000_000)
    }
    XCTFail("Beklenen durum oluşmadı: \(what)", file: file, line: line)
    throw TestFailure()
}

/// Olmaması gereken bir şeyin gerçekleşmesine fırsat tanır.
func settle() async throws { try await Task.sleep(nanoseconds: 60_000_000) }

func assertBleError(
    _ kind: BleProtocolError.Kind, file: StaticString = #filePath, line: UInt = #line,
    _ body: () async throws -> Void
) async {
    do {
        try await body()
        XCTFail("Hata bekleniyordu: \(kind)", file: file, line: line)
    } catch let error as BleProtocolError {
        XCTAssertEqual(error.kind, kind, file: file, line: line)
    } catch {
        XCTFail("Beklenmeyen hata türü: \(error)", file: file, line: line)
    }
}

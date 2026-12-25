#if DEBUG
import CryptoKit
import Foundation
import OpenTo66WatchCore

/// Yalnızca DEBUG: simülatörde Bluetooth olmadığı için aracın yerine geçer. Gerçek
/// araçtaki sırayla el sıkışır, 0,8 saniyede bir imzalı durum yollar ve komutu
/// yaklaşık 1 saniye sonra uygular.
final class DemoCar: BleTransport, @unchecked Sendable {
    let linkState = StateBox(BleLinkState.disconnected)

    private let sam = P256.Signing.PrivateKey()
    private let lock = NSLock()
    private var sinks: [SmartAccessChar: AsyncStream<Bytes>.Continuation] = [:]
    private var sendsStatus = false
    private var counter: Int64 = 0
    /// Kilitli, kapıları ve bagajı kapalı araç.
    private var status = Bytes([1, 1, 1]) + Bytes(repeating: 0, count: 9) + Bytes([1, 1, 3])
    private var watchChallenge = Bytes()
    private var heartbeat: Task<Void, Never>?

    func scan(devicePrefix: String) -> AsyncThrowingStream<BleScanResult, Error> {
        AsyncThrowingStream { $0.yield(BleScanResult(deviceId: "demo", name: devicePrefix + "DEMO", rssi: -50)) }
    }

    func connect(deviceId: String, timeoutMs: Int?) async throws {
        try await Task.sleep(for: .milliseconds(700))
        linkState.set(.connected)
    }

    func discoverServices(_ car: CarBluetooth) async throws {}
    func requestMtu(_ mtu: Int) async throws -> Int { mtu }

    func subscribe(_ characteristic: SmartAccessChar, timeoutMs: Int) async throws -> AsyncStream<Bytes> {
        let (stream, sink) = AsyncStream.makeStream(of: Bytes.self)
        lock.withLock {
            sinks[characteristic] = sink
            if characteristic == .status { sendsStatus = true }
        }
        if characteristic == .status { answer(.request(BleMsg.requestUserCertificate)) }
        return stream
    }

    func setNotifying(_ characteristic: SmartAccessChar, _ enabled: Bool) async throws {
        lock.withLock { sendsStatus = enabled }
    }

    func disconnect() async {
        lock.withLock { heartbeat?.cancel() }
        linkState.set(.disconnected)
    }

    func writeRequest(_ characteristic: SmartAccessChar, _ value: Bytes) async throws {
        guard characteristic == .command, let id = value.first else { return }
        if BleMsg.isIlc(id) {
            try receive(IlcCodec.decode(value))
        } else {
            receive(id, block: Int(value[1]), of: Int(value[6]) | Int(value[7]) << 8, Bytes(value.dropFirst(8)))
        }
    }

    private func receive(_ message: IlcMessage) {
        switch (message.command, message.ackState) {
        case (BleMsg.requestUserCertificate, .firstPackWaiting):
            send(BleMsg.userCertificateMsg, Bytes(sam.publicKey.x963Representation))
        case (BleMsg.requestUserCertificate, .packComplete):
            send(BleMsg.randChallengeMsg, Bytes(1...10))
            answer(.request(BleMsg.requestSignedChallenge))
        case (BleMsg.requestSignedChallenge, .firstPackWaiting):
            send(BleMsg.signedChallengeMsg, signed(lock.withLock { watchChallenge }))
        case (BleMsg.requestSignedChallenge, .packComplete):
            startHeartbeat()
        case (BleMsg.requestPermissionCmd, _):
            send(BleMsg.randChallengeMsg, Bytes(11...20))
        default:
            break
        }
    }

    private func receive(_ command: UInt8, block: Int, of total: Int, _ data: Bytes) {
        let state = block == total ? IlcAckState.packComplete : .prePackReceived
        switch command {
        case BleMsg.userCertificateMsg:
            answer(IlcMessage(command: BleMsg.requestUserCertificate, ackState: state, u16: UInt16(data.count), u32: 0))
        case BleMsg.signedChallengeMsg:
            answer(IlcMessage(command: BleMsg.requestSignedChallenge, ackState: state, u16: UInt16(data.count), u32: 0))
        case BleMsg.randChallengeMsg:
            lock.withLock { watchChallenge = data }
        case BleMsg.appUserCmdMsg:
            answer(IlcMessage(command: BleMsg.requestAppUserCmd, ackState: .packComplete, u16: UInt16(data.count), u32: 1))
            Task {
                try? await Task.sleep(for: .seconds(1))
                apply(data[0])
            }
        default:
            break
        }
    }

    private func apply(_ command: UInt8) {
        lock.withLock {
            switch CarCommand(rawValue: command) {
            case .doorClose: status[2] = 1
            case .doorOpen: status[2] = 2
            case .trunkOpen: status[7] = 1
            case .trunkClose: status[7] = 0
            case .carStart, nil: break
            }
        }
    }

    private func startHeartbeat() {
        let task = Task {
            while !Task.isCancelled, linkState.value == .connected {
                if lock.withLock({ sendsStatus }) {
                    send(BleMsg.samAppStatusMsg, signed(lock.withLock { status }), on: .status)
                }
                try? await Task.sleep(for: .milliseconds(800))
            }
        }
        lock.withLock {
            heartbeat?.cancel()
            heartbeat = task
        }
    }

    /// Veri + artan 6 baytlık sayaç + SAM imzası.
    private func signed(_ data: Bytes) -> Bytes {
        let next: Int64 = lock.withLock {
            counter += 1
            return counter
        }
        let body = data + (0..<6).map { UInt8((next >> (8 * Int64($0))) & 0xff) }
        return body + Bytes((try? sam.signature(for: Data(body)))?.rawRepresentation ?? Data())
    }

    private func answer(_ message: IlcMessage) {
        guard let bytes = try? IlcCodec.encode(message) else { return }
        _ = lock.withLock { sinks[.command] }?.yield(bytes)
    }

    /// Araçtan gelen başlıkta toplam uzunluk, blok uzunluğundan önce yazılır.
    private func send(_ command: UInt8, _ payload: Bytes, on characteristic: SmartAccessChar = .command) {
        let size = [UInt8(payload.count & 0xff), UInt8(payload.count >> 8)]
        _ = lock.withLock { sinks[characteristic] }?.yield([command, 1] + size + size + [1, 0] + payload)
    }
}
#endif

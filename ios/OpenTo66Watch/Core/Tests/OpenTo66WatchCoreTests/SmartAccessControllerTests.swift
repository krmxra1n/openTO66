import XCTest
@testable import OpenTo66WatchCore

/// Kayıttan çıkarılan sırayı uygulayan sahte araç.
final class SimulatedCar: @unchecked Sendable {
    let fake = FakeBleTransport()
    let watch = SyntheticKeyPair()
    var sam: SyntheticKeyPair
    let counter = Box<Int64>(1)
    let status = Box(startableStatus)
    let tamperSignature = Box(false)
    let answersCommands = Box(true)
    let commandAck = Box(IlcMessage(command: 0x12, ackState: .packComplete, u16: 82, u32: 1))
    let signsChallenge = Box(true)
    let blockSize = Box(239)
    let carChallenge = (0..<10).map { UInt8(0x30 + $0) }
    let commandChallenge = (0..<10).map { UInt8(0x70 + $0) }
    private let watchChallenge = Box<Bytes?>(nil)

    init(sam: SyntheticKeyPair = SyntheticKeyPair()) {
        self.sam = sam
        fake.onWrite.value = { [weak self] ch, bytes in try self?.handle(ch, bytes) }
    }

    func requestCertificate() throws { fake.notify(.command, try IlcCodec.encode(.request(0x10))) }

    func sendStatus(signedBy key: SyntheticKeyPair? = nil) throws {
        fake.notify(.status, blocks: carHlc(
            0x26, try carStatusPayload(key ?? sam, counter: counter.value, status: status.value), blockSize: blockSize.value
        ))
    }

    private func ilc(_ command: UInt8, _ state: IlcAckState, _ u16: UInt16) throws {
        fake.notify(.command, try IlcCodec.encode(IlcMessage(command: command, ackState: state, u16: u16, u32: 0)))
    }

    private func handle(_ ch: SmartAccessChar, _ b: Bytes) throws {
        guard ch == .command else { return }
        switch (b[0], b.count == 8 ? b[1] : nil) {
        case (0x21, _):
            let isLast = Int(b[1]) == readLe16(b, 6)
            try ilc(0x10, isLast ? .packComplete : .prePackReceived, UInt16(b.count - 8))
        case (0x10, 0):
            fake.notify(.command, blocks: carHlc(0x21, sam.publicKey65, blockSize: blockSize.value))
        case (0x10, 2):
            fake.notify(.command, blocks: carHlc(0x27, carChallenge))
            fake.notify(.command, try IlcCodec.encode(.request(0x11)))
        case (0x22, _):
            let isLast = Int(b[1]) == readLe16(b, 6)
            try ilc(0x11, isLast ? .packComplete : .prePackReceived, 74)
        case (0x27, _):
            watchChallenge.value = Bytes(b[8..<18])
        case (0x11, 0):
            guard signsChallenge.value, let own = watchChallenge.value else {
                return try sendStatus()
            }
            var payload = try carSignedChallengePayload(sam, challenge: own, counter: counter.value)
            if tamperSignature.value { payload[79] ^= 1 }
            fake.notify(.command, blocks: carHlc(0x22, payload, blockSize: blockSize.value))
        case (0x11, 2) where readLe16(b, 2) == 80:
            try sendStatus()
        case (0x13, 0) where answersCommands.value:
            fake.notify(.command, blocks: carHlc(0x27, commandChallenge))
        case (0x23, _):
            fake.notify(.command, try IlcCodec.encode(commandAck.value))
        default:
            break
        }
    }
}

final class SmartAccessControllerTests: XCTestCase {
    private let approved = CommandApproval(userConfirmed: true, safeConditionConfirmed: true)
    private let now = Box<Int64>(1_768_473_004_000)

    private func makeController(
        _ car: SimulatedCar,
        certificate: Bytes?? = nil,
        bluetooth: CarBluetooth? = testBluetooth,
        pin: Bytes? = nil,
        learned: Box<[Bytes]> = Box([]),
        signer: (any WatchSigner)? = nil,
        handshakeMs: Int = 3_000,
        commandMs: Int = 3_000,
        scanMs: Int = 3_000
    ) -> SmartAccessController {
        var timeouts = SmartAccessTimeouts()
        timeouts.handshakeMs = handshakeMs
        timeouts.commandChallengeMs = commandMs
        timeouts.commandAckMs = commandMs
        timeouts.scanMs = scanMs
        let cert = certificate ?? syntheticCertificate(car.watch.publicKey65)
        let now = self.now
        let controller = SmartAccessController(
            transport: car.fake,
            signer: signer ?? car.watch,
            certificateProvider: { cert },
            bluetoothProvider: { bluetooth },
            samPublicKeyProvider: { pin },
            onSamPublicKeyLearned: { key in learned.update { $0.append(key) } },
            timeouts: timeouts,
            clock: { now.value }
        )
        addTeardownBlock { await controller.close() }
        return controller
    }

    /// Bağlantıyı başlatır, el sıkışma aşamasında aracı konuşturur.
    private func handshake(_ controller: SmartAccessController, _ car: SimulatedCar) async throws {
        async let connected: Void = controller.connect(deviceId: "synthetic-device")
        try await eventually("el sıkışma") { controller.state.value == .handshaking }
        try car.requestCertificate()
        try await connected
    }

    private func ready(_ car: SimulatedCar, commandMs: Int = 3_000) async throws -> SmartAccessController {
        let controller = makeController(car, commandMs: commandMs)
        try await handshake(controller, car)
        XCTAssertEqual(controller.state.value, .ready)
        return controller
    }

    // MARK: El sıkışma

    func testHandshakeFollowsExpectedSequence() async throws {
        let car = SimulatedCar()
        let learned = Box<[Bytes]>([])
        let controller = makeController(car, learned: learned)
        try await handshake(controller, car)

        XCTAssertEqual(controller.state.value, .ready)
        XCTAssertEqual(controller.status.value?.counter, 1)
        let authenticated = await controller.carAuthenticated
        XCTAssertTrue(authenticated)
        XCTAssertEqual(learned.value, [car.sam.publicKey65])
        XCTAssertEqual(car.fake.subscriptionOrder.value, [.command, .status])

        let writes = car.fake.writes.value
        XCTAssertEqual(writes.map { $0.bytes[0] }, [0x21, 0x21, 0x10, 0x10, 0x22, 0x27, 0x11, 0x11, 0x14])
        XCTAssertEqual(writes.map(\.characteristic), Array(repeating: .command, count: 8) + [.status])
        XCTAssertEqual(Hex.encode(Bytes(writes[0].bytes[..<8])), "2101ef00f7000200")
        XCTAssertEqual(writes[0].bytes[8...] + writes[1].bytes[8...], syntheticCertificate(car.watch.publicKey65)[...])
        XCTAssertEqual(Hex.encode(writes[3].bytes), "1002410000000000")
        XCTAssertEqual(Hex.encode(writes[6].bytes), "1100000000000000")
        XCTAssertEqual(Hex.encode(writes[8].bytes), "1402550000000000")

        let answer = writes[4].bytes
        XCTAssertEqual(answer.count, 82)
        XCTAssertEqual(Bytes(answer[8..<18]), car.carChallenge)
        XCTAssertTrue(EcdsaP256.verify(
            data: car.carChallenge, signature: Bytes(answer[18...]), publicKey: car.watch.publicKey65
        ))
    }

    func testSmallMtuSplitsBlocksBothWays() async throws {
        let car = SimulatedCar()
        car.fake.mtu.value = 60
        car.blockSize.value = 40
        let controller = try await ready(car)
        XCTAssertTrue(car.fake.writes.value.allSatisfy { $0.bytes.count <= 60 })
        XCTAssertEqual(car.fake.writes.value.filter { $0.bytes[0] == 0x21 }.count, 5)
        _ = try await controller.sendCommand(CarCommand.doorClose.rawValue, approval: approved)
    }

    func testTooSmallMtuFails() async throws {
        let car = SimulatedCar()
        car.fake.mtu.value = 31
        let controller = makeController(car)
        await assertBleError(.transport) { try await controller.connect(deviceId: "x") }
        XCTAssertEqual(controller.state.value, .failed)
        XCTAssertTrue(car.fake.writes.value.isEmpty)
    }

    func testTamperedCarSignatureFailsClosed() async throws {
        let car = SimulatedCar()
        car.tamperSignature.value = true
        let controller = makeController(car)
        await assertBleError(.handshake) { try await self.handshake(controller, car) }
        XCTAssertEqual(controller.state.value, .failed)
        let authenticated = await controller.carAuthenticated
        XCTAssertFalse(authenticated)
        XCTAssertEqual(car.fake.linkState.value, .disconnected)
        XCTAssertFalse(car.fake.writes.value.contains { $0.bytes[0] == 0x11 && $0.bytes[1] == 2 })
    }

    func testPinnedSamKeyMismatchIsRejected() async throws {
        let car = SimulatedCar()
        let learned = Box<[Bytes]>([])
        let controller = makeController(car, pin: SyntheticKeyPair().publicKey65, learned: learned)
        await assertBleError(.handshake) { try await self.handshake(controller, car) }
        XCTAssertEqual(controller.state.value, .failed)
        XCTAssertTrue(learned.value.isEmpty)
    }

    func testMatchingPinIsNotRelearned() async throws {
        let car = SimulatedCar()
        let learned = Box<[Bytes]>([])
        let controller = makeController(car, pin: car.sam.publicKey65, learned: learned)
        try await handshake(controller, car)
        XCTAssertEqual(controller.state.value, .ready)
        XCTAssertTrue(learned.value.isEmpty)
    }

    func testStatusAloneIsNotEnoughWithoutCarAuthentication() async throws {
        let car = SimulatedCar()
        car.signsChallenge.value = false
        let controller = makeController(car, pin: car.sam.publicKey65, handshakeMs: 200)
        await assertBleError(.handshake) { try await self.handshake(controller, car) }
        XCTAssertNotNil(controller.status.value, "İmzalı durum kabul edildi ama bağlantı hazır sayılmadı")
        XCTAssertEqual(controller.state.value, .failed)
    }

    func testRejectedStatusGetsNoAckAndDoesNotReplaceState() async throws {
        let car = SimulatedCar()
        let controller = try await ready(car)
        let acks = { car.fake.writes.value.filter { $0.bytes[0] == 0x14 }.count }
        XCTAssertEqual(acks(), 1)

        try car.sendStatus() // aynı sayaç: yeniden oynatma
        try await eventually("tekrar reddi") { controller.lastEvent.value?.message.contains("CounterNotIncreasing") == true }
        car.counter.value = 5
        try car.sendStatus(signedBy: SyntheticKeyPair())
        try await eventually("imza reddi") { controller.lastEvent.value?.message.contains("InvalidSignature") == true }
        XCTAssertEqual(acks(), 1)
        XCTAssertEqual(controller.status.value?.counter, 1)

        try car.sendStatus()
        try await eventually("yeni durum") { controller.status.value?.counter == 5 && acks() == 2 }
    }

    func testHandshakeTimeoutIsRetryable() async throws {
        let controller = makeController(SimulatedCar(), handshakeMs: 50)
        do {
            try await controller.connect(deviceId: "x")
            XCTFail("Zaman aşımı bekleniyordu")
        } catch let error as BleProtocolError {
            XCTAssertEqual(error.kind, .handshake)
            XCTAssertTrue(error.retryable)
        }
        XCTAssertEqual(controller.state.value, .failed)
    }

    func testMissingOrMalformedCertificateNeverOpensRadio() async throws {
        for certificate: Bytes? in [nil, Bytes(repeating: 0, count: 246)] {
            let car = SimulatedCar()
            let controller = makeController(car, certificate: .some(certificate))
            await assertBleError(.handshake) { try await controller.connect(deviceId: "x") }
            XCTAssertTrue(car.fake.connectedIds.value.isEmpty)
            XCTAssertEqual(controller.state.value, .failed)
        }
    }

    func testRadioStaysClosedWithoutTheCarsBluetoothIdentity() async throws {
        let car = SimulatedCar()
        let controller = makeController(car, bluetooth: nil)
        do {
            try await controller.connect(deviceId: "x")
            XCTFail("Bağlanmamalıydı")
        } catch let error as BleProtocolError {
            // El sıkışma hatası sayılsaydı yenilenen sertifika boşuna geri alınırdı.
            XCTAssertEqual(error.kind, .transport)
            XCTAssertFalse(error.retryable)
        }
        XCTAssertEqual(car.fake.scanCalls.value, 0)
        XCTAssertTrue(car.fake.connectedIds.value.isEmpty)
        XCTAssertEqual(controller.state.value, .failed)
    }

    // MARK: Tarama ve kopma

    func testScanPicksDeviceAndTimesOutWhenAbsent() async throws {
        let car = SimulatedCar()
        car.fake.scanResults.value = [
            BleScanResult(deviceId: "lamp", name: "Lamba", rssi: -30),
            BleScanResult(deviceId: "car-1", name: "Example Car 1", rssi: -50),
        ]
        let controller = makeController(car)
        async let connected: Void = controller.connect()
        try await eventually("el sıkışma") { controller.state.value == .handshaking }
        try car.requestCertificate()
        try await connected
        XCTAssertEqual(car.fake.connectedIds.value, ["car-1"])
        let connectedCar = await controller.connectedCar
        XCTAssertEqual(connectedCar, RememberedCar(deviceId: "car-1", name: "Example Car 1"))
        XCTAssertEqual(car.fake.discovered.value, [testBluetooth])

        // Araç hatırlanıyorsa taramada görülen başka bir araç kabul edilmez.
        let other = makeController(car, scanMs: 50)
        await assertBleError(.transport) { try await other.connect(name: "Example Car 2") }
        XCTAssertEqual(car.fake.connectedIds.value, ["car-1"])

        let empty = makeController(SimulatedCar(), scanMs: 50)
        await assertBleError(.transport) { try await empty.connect() }
    }

    func testDisconnectDuringScanNeverConnects() async throws {
        let car = SimulatedCar()
        let controller = makeController(car)
        let attempt = Task { try await controller.connect() }
        try await eventually("tarama") { controller.state.value == .scanning }
        await controller.disconnect()
        let result = await attempt.result
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(controller.state.value, .disconnected)
        XCTAssertTrue(car.fake.connectedIds.value.isEmpty)
    }

    func testLinkLossDropsReadinessAndReconnectWorks() async throws {
        let car = SimulatedCar()
        let controller = try await ready(car)
        car.fake.linkState.set(.disconnected)
        try await eventually("kopma") { controller.state.value == .disconnected }
        let count = car.fake.writes.value.count
        await assertBleError(.commandRejected(.notReady)) {
            _ = try await controller.sendCommand(0x01, approval: self.approved)
        }
        XCTAssertEqual(car.fake.writes.value.count, count)

        car.counter.value = 2
        try await handshake(controller, car)
        XCTAssertEqual(controller.state.value, .ready)
        XCTAssertEqual(controller.status.value?.counter, 2)
    }

    func testForgetCarAllowsDifferentSamKey() async throws {
        let car = SimulatedCar()
        let controller = try await ready(car)
        await controller.forgetCar()
        let hasKey = await controller.hasSamPublicKey
        XCTAssertFalse(hasKey)
        XCTAssertNil(controller.status.value)
        XCTAssertEqual(controller.state.value, .disconnected)

        car.sam = SyntheticKeyPair()
        try await handshake(controller, car) // sayaç da yeni anahtarla baştan başlar
        XCTAssertEqual(controller.state.value, .ready)
        XCTAssertEqual(controller.status.value?.counter, 1)
    }

    // MARK: Komutlar

    func testApprovedCommandIsSignedOverCarChallenge() async throws {
        let car = SimulatedCar()
        let controller = try await ready(car)
        for command in CarCommand.allCases {
            let mark = car.fake.writes.value.count
            let result = try await controller.sendCommand(command.rawValue, approval: approved)
            XCTAssertEqual(result.command, command)
            XCTAssertEqual(controller.state.value, .ready)
            let writes = car.fake.writes.value[mark...].map(\.bytes)
            XCTAssertEqual(writes.count, 2, "Komut yalnızca bir kez yazılır")
            XCTAssertEqual(Hex.encode(writes[0]), "1300000001000000")
            XCTAssertEqual(Hex.encode(Bytes(writes[1][..<8])), "2301520052000100")
            let payload = Bytes(writes[1][8...])
            XCTAssertEqual(Hex.encode([command.rawValue]) + "07ea010f0a1e04", Hex.encode(Bytes(payload[..<8])))
            XCTAssertEqual(Bytes(payload[8..<18]), car.commandChallenge)
            XCTAssertTrue(EcdsaP256.verify(
                data: Bytes(payload[..<18]), signature: Bytes(payload[18...]), publicKey: car.watch.publicKey65
            ))
        }
    }

    func testClosedGatesWriteNothing() async throws {
        let car = SimulatedCar()
        car.status.value = Bytes(repeating: 0, count: 15) // canStart == 0
        let controller = try await ready(car)
        let before = car.fake.writes.value.count
        let cases: [(UInt8, CommandApproval, CommandRejection)] = [
            (0x01, CommandApproval(userConfirmed: false, safeConditionConfirmed: true), .notApproved),
            (0x01, CommandApproval(userConfirmed: true, safeConditionConfirmed: false), .notApproved),
            (0x03, approved, .unsupportedCommand),
            (0x06, approved, .unsupportedCommand),
            (0x0e, approved, .engineNotStartable),
        ]
        for (command, approval, rejection) in cases {
            await assertBleError(.commandRejected(rejection)) {
                _ = try await controller.sendCommand(command, approval: approval)
            }
        }
        // Tam sınırda taze; 1 ms sonra bayat; geri alınmış saat de bayat.
        now.update { $0 += 15_000 }
        _ = try await controller.sendCommand(0x01, approval: approved)
        let afterFresh = car.fake.writes.value.count
        XCTAssertEqual(afterFresh, before + 2)
        for shift: Int64 in [1, -15_002] {
            now.update { $0 += shift }
            await assertBleError(.commandRejected(.staleStatus)) {
                _ = try await controller.sendCommand(0x02, approval: self.approved)
            }
        }
        XCTAssertEqual(car.fake.writes.value.count, afterFresh)
    }

    func testCommandBeforeConnectionIsRejected() async throws {
        let car = SimulatedCar()
        let controller = makeController(car)
        await assertBleError(.commandRejected(.notReady)) {
            _ = try await controller.sendCommand(0x01, approval: self.approved)
        }
        XCTAssertTrue(car.fake.writes.value.isEmpty)
    }

    func testMissingChallengeSendsNoCommandAndSecondCommandIsBusy() async throws {
        let car = SimulatedCar()
        car.answersCommands.value = false
        let controller = try await ready(car, commandMs: 300)
        let first = Task { try await controller.sendCommand(0x01, approval: self.approved) }
        try await eventually("komut yolda") { controller.state.value == .commandInFlight }
        await assertBleError(.commandRejected(.busy)) {
            _ = try await controller.sendCommand(0x02, approval: self.approved)
        }
        await assertBleError(.commandFailed) { _ = try await first.value }
        XCTAssertFalse(car.fake.writes.value.contains { $0.bytes[0] == 0x23 })
        XCTAssertEqual(controller.state.value, .ready)
    }

    func testUnexpectedAckIsUncertainAndNotRetried() async throws {
        let car = SimulatedCar()
        car.commandAck.value = IlcMessage(command: 0x12, ackState: .packComplete, u16: 81, u32: 1)
        let controller = try await ready(car)
        do {
            _ = try await controller.sendCommand(0x04, approval: approved)
            XCTFail("Belirsiz sonuç bekleniyordu")
        } catch let error as BleProtocolError {
            XCTAssertEqual(error.kind, .commandFailed)
            XCTAssertTrue(error.message.contains("BELİRSİZ"))
        }
        try await settle()
        XCTAssertEqual(car.fake.writes.value.filter { $0.bytes[0] == 0x23 }.count, 1)
    }

    func testLinkLossDuringCommandFailsWithoutRetry() async throws {
        let car = SimulatedCar()
        car.answersCommands.value = false
        let controller = try await ready(car)
        let command = Task { try await controller.sendCommand(0x01, approval: self.approved) }
        try await eventually("komut yolda") { controller.state.value == .commandInFlight }
        car.fake.linkState.set(.disconnected)
        await assertBleError(.commandFailed) { _ = try await command.value }
        XCTAssertEqual(controller.state.value, .disconnected)
        XCTAssertFalse(car.fake.writes.value.contains { $0.bytes[0] == 0x23 })
    }

    func testSigningFailureSendsNoCommand() async throws {
        struct FailingAfterHandshake: WatchSigner {
            let key: SyntheticKeyPair
            func sign(_ data: Bytes) async throws -> Bytes {
                guard data.count == 10 else { throw TestFailure() }
                return try key.signRaw(data)
            }
        }
        let car = SimulatedCar()
        let controller = makeController(car, signer: FailingAfterHandshake(key: car.watch))
        try await handshake(controller, car)
        await assertBleError(.commandFailed) {
            _ = try await controller.sendCommand(0x01, approval: self.approved)
        }
        XCTAssertFalse(car.fake.writes.value.contains { $0.bytes[0] == 0x23 })
    }
}

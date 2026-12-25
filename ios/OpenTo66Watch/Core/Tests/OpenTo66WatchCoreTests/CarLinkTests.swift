import XCTest
@testable import OpenTo66WatchCore

/// Gerçek araç gibi davranan ortam: abone olununca el sıkışmayı başlatır, bağlıyken
/// sürekli imzalı durum yollar ve komutu duruma yansıtır.
private final class Garage: @unchecked Sendable {
    let car = SimulatedCar()
    let remembered = Box<RememberedCar?>(nil)
    let controller: SmartAccessController
    let link: CarLink
    /// Araç komutları uyguluyor mu?
    let obeys = Box(true)
    var sendsStatus: Box<Bool> { car.fake.sendsStatus }
    /// Bağlantı denemelerinin sertifika için bildirilen sonucu.
    let reports = StateBox<[Bool]>([])
    private var heartbeat: Task<Void, Never>?

    init(remembered: RememberedCar? = nil, pin: Bytes? = nil, _ adjust: (inout CarLink.Timing) -> Void = { _ in }) {
        let car = self.car, box = self.remembered, obeys = self.obeys, reports = self.reports
        box.value = remembered
        car.fake.scanResults.value = [BleScanResult(deviceId: "car-1", name: "Example Car 1", rssi: -50)]
        car.fake.onSubscribe.value = { ch in if ch == .status { try car.requestCertificate() } }
        let answer = car.fake.onWrite.value!
        car.fake.onWrite.value = { ch, bytes in
            try answer(ch, bytes)
            guard bytes[0] == 0x23, obeys.value else { return }
            car.status.update { status in
                switch bytes[8] {
                case 0x01: status[2] = 1
                case 0x02: status[2] = 2
                case 0x04: status[7] = 1
                case 0x05: status[7] = 0
                default: break
                }
            }
        }
        var timeouts = SmartAccessTimeouts()
        timeouts.scanMs = 60
        timeouts.handshakeMs = 5_000
        timeouts.subscribeMs = 1_000
        timeouts.pairingMs = 5_000
        let certificate = syntheticCertificate(car.watch.publicKey65)
        controller = SmartAccessController(
            transport: car.fake, signer: car.watch, certificateProvider: { certificate },
            bluetoothProvider: { testBluetooth }, samPublicKeyProvider: { pin }, timeouts: timeouts
        )
        var timing = CarLink.Timing()
        // Başarılı yolun süreleri yavaş makinede de yetsin; dolması beklenen
        // süreleri ilgili test kısaltır.
        timing.sendWindowMs = 8_000
        timing.freshStatusMs = 2_000
        timing.resumeMs = 2_000
        timing.lockEffectMs = 3_000
        timing.trunkEffectMs = 3_000
        timing.knownCarMs = 60
        timing.retryMs = 5
        timing.pollMs = 2
        adjust(&timing)
        link = CarLink(
            car: controller, loadCar: { box.value }, saveCar: { box.value = $0 },
            reportCertificate: { worked in reports.update { $0.append(worked) } }, timing: timing
        )
        car.status.value = [1, 1, 1] + Bytes(repeating: 0, count: 9) + [1, 1, 3]
        heartbeat = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10_000_000)
                car.counter.update { $0 += 1 }
                if car.fake.linkState.value == .connected { try? car.sendStatus() }
            }
        }
    }

    func open() async {
        // Uygulamadaki sıra: önce ekran açılır, sonra sertifika okunup izin verilir.
        link.setForeground(true)
        await link.start()
        link.setAllowed(true)
    }

    func close() async {
        heartbeat?.cancel()
        await link.stop()
        await controller.close()
    }

    /// Araca yazılan komut baytları.
    var sentCommands: [UInt8] {
        car.fake.writes.value.filter { $0.characteristic == .command && $0.bytes[0] == 0x23 }.map { $0.bytes[8] }
    }

    var connects: Int { car.fake.connectedIds.value.count }
}

final class CarLinkTests: XCTestCase {
    private let known = RememberedCar(deviceId: "car-1", name: "Example Car 1")

    private func garage(
        remembered: RememberedCar? = nil, pin: Bytes? = nil, _ adjust: (inout CarLink.Timing) -> Void = { _ in }
    ) -> Garage {
        let garage = Garage(remembered: remembered, pin: pin, adjust)
        addTeardownBlock { await garage.close() }
        return garage
    }

    private func opened(_ g: Garage) async throws -> Garage {
        await g.open()
        try await eventually("hazır") { g.link.phase.value == .ready }
        return g
    }

    // MARK: Kendiliğinden bağlanma

    func testConnectsByItselfOnlyWhenAllowedAndOpen() async throws {
        let g = garage()
        await g.link.start()
        g.link.setForeground(true)
        try await settle()
        XCTAssertEqual(g.car.fake.scanCalls.value, 0)
        XCTAssertEqual(g.link.phase.value, .off)

        g.link.setAllowed(true)
        try await eventually("hazır") { g.link.phase.value == .ready }
        XCTAssertEqual(g.remembered.value, known)
        XCTAssertTrue(g.sentCommands.isEmpty, "Kendiliğinden komut gitmemeli")

        g.link.setAllowed(false)
        try await eventually("kapandı") { g.link.phase.value == .off }
        XCTAssertEqual(g.car.fake.linkState.value, .disconnected)
    }

    func testKnownCarSkipsScanAndUnknownCarIsRefused() async throws {
        let direct = try await opened(garage(remembered: known))
        XCTAssertEqual(direct.car.fake.scanCalls.value, 0)
        XCTAssertEqual(direct.car.fake.connectedIds.value, ["car-1"])

        // Yakında yalnızca komşunun aracı var.
        let g = garage(remembered: RememberedCar(deviceId: "mine", name: "Example Car 7"))
        g.car.fake.isInRange.value = false
        await g.open()
        try await eventually("uzakta") { g.link.phase.value == .away }
        try await eventually("tarandı") { g.car.fake.scanCalls.value > 1 }
        XCTAssertEqual(Set(g.car.fake.connectedIds.value), ["mine"])

        g.car.fake.isInRange.value = true
        try await eventually("hazır") { g.link.phase.value == .ready }
    }

    func testReconnectsAfterLinkLoss() async throws {
        let g = try await opened(garage())
        g.car.fake.linkState.set(.disconnected)
        try await eventually("yeniden bağlandı") { g.connects == 2 && g.link.phase.value == .ready }
        XCTAssertTrue(g.sentCommands.isEmpty)
    }

    func testWrongCarKeyStopsUntilUserTaps() async throws {
        let g = garage(remembered: known, pin: SyntheticKeyPair().publicKey65)
        await g.open()
        try await eventually("engellendi") { if case .blocked = g.link.phase.value { return true } else { return false } }
        let before = g.connects
        try await settle()
        XCTAssertEqual(g.connects, before, "Çözülmeyecek hatada döngüye girilmemeli")
        XCTAssertEqual(g.reports.value, [false])

        await assertBleError(.commandRejected(.notReady)) { _ = try await g.link.send(.doorOpen) }
        XCTAssertEqual(g.connects, before + 1, "Dokunuş yeniden denemeli")
        XCTAssertTrue(g.sentCommands.isEmpty)
    }

    // MARK: Eşleşme

    func testLostPairingStopsUntilTapAndThenWaitsForTheCode() async throws {
        let g = garage(remembered: known)
        g.car.fake.connectError.value = .pairingLost
        await g.open()
        try await eventually("eşleşme silinmiş") { g.link.phase.value == .unpaired }
        let before = g.connects
        try await settle()
        XCTAssertEqual(g.connects, before, "Elle düzeltilmeden döngüye girilmemeli")
        XCTAssertEqual(g.reports.value, [], "Sertifikanın suçu değil")
        await assertBleError(.commandRejected(.notReady)) { _ = try await g.link.send(.doorOpen) }
        XCTAssertTrue(g.sentCommands.isEmpty)

        // Aracı saatin Bluetooth ayarlarından unuttu ve yeniden denedi.
        g.car.fake.connectError.value = nil
        g.car.fake.subscribeTimeouts.value = []
        await g.link.retry()
        try await eventually("yeniden eşleşti") { g.link.phase.value == .ready }
        XCTAssertEqual(g.car.fake.subscribeTimeouts.value, [5_000, 5_000], "Kod yazılırken kesilmemeli")

        // Sonraki bağlantı yine kısa süreli ve taramasızdır.
        g.car.fake.subscribeTimeouts.value = []
        let scans = g.car.fake.scanCalls.value
        g.car.fake.linkState.set(.disconnected)
        try await eventually("geri geldi") { g.car.fake.subscribeTimeouts.value.count == 2 && g.link.phase.value == .ready }
        XCTAssertEqual(g.car.fake.subscribeTimeouts.value, [1_000, 1_000])
        XCTAssertEqual(g.car.fake.scanCalls.value, scans)
    }

    func testUnansweredSubscriptionGivesTimeForTheCodeNextTime() async throws {
        let g = garage(remembered: known)
        let failures = Box(1)
        let carReply = g.car.fake.onSubscribe.value
        g.car.fake.onSubscribe.value = { characteristic in
            guard failures.value == 0 else {
                failures.update { $0 -= 1 }
                throw BleProtocolError.pairingPending
            }
            try carReply?(characteristic)
        }
        await g.open()
        try await eventually("bağlandı") { g.link.phase.value == .ready }
        XCTAssertEqual(g.car.fake.subscribeTimeouts.value, [1_000, 5_000, 5_000])
    }

    func testLostPairingIsNotRetriedInBackground() async throws {
        let g = garage(remembered: known)
        g.car.fake.connectError.value = .pairingLost
        await g.open()
        try await eventually("eşleşme silinmiş") { g.link.phase.value == .unpaired }
        g.car.fake.connectError.value = nil
        let before = g.connects
        g.link.setForeground(false)
        try await settle()
        XCTAssertEqual(g.connects, before, "Kod penceresi uygulama kapalıyken açılmamalı")
        g.link.setForeground(true)
        try await eventually("önde yeniden bağlandı") { g.link.phase.value == .ready }
    }

    // MARK: Komut

    func testTapSendsOnceAndConfirmsFromSignedStatus() async throws {
        let g = try await opened(garage())
        let steps: [(CarCommand, (CarStatus) -> Bool)] = [
            (.doorOpen, { $0.isLocked == false }), (.doorClose, { $0.isLocked == true }),
            (.trunkOpen, { $0.isTrunkOpen }), (.trunkClose, { !$0.isTrunkOpen }),
        ]
        for (command, isDone) in steps {
            let outcome = try await g.link.send(command)
            XCTAssertEqual(outcome, .confirmed)
            XCTAssertTrue(try isDone(XCTUnwrap(g.controller.status.value).status))
        }
        let start = try await g.link.send(.carStart)
        XCTAssertEqual(start, .accepted, "Motor için duruma bakıp onay uydurulmaz")
        XCTAssertEqual(g.sentCommands, [0x02, 0x01, 0x04, 0x05, 0x0e])
    }

    func testIgnoredCommandIsNotReportedAsDone() async throws {
        let g = try await opened(garage { $0.lockEffectMs = 200 })
        g.obeys.value = false
        let outcome = try await g.link.send(.doorOpen)
        XCTAssertEqual(outcome, .accepted)
        XCTAssertEqual(g.sentCommands, [0x02], "Komut tekrarlanmamalı")
    }

    func testTapWhileConnectingWaitsThenSendsOnce() async throws {
        let g = garage(remembered: known)
        g.car.fake.isInRange.value = false
        await g.open()
        let tap = Task { try await g.link.send(.doorOpen) }
        try await settle() // İlk dokunuş sıraya girsin.
        await assertBleError(.commandRejected(.busy)) { _ = try await g.link.send(.doorClose) }
        XCTAssertTrue(g.sentCommands.isEmpty)
        g.car.fake.isInRange.value = true
        let outcome = try await tap.value
        XCTAssertEqual(outcome, .confirmed)
        XCTAssertEqual(g.sentCommands, [0x02])
    }

    func testLateTapIsDropped() async throws {
        let expired = garage(remembered: known) { $0.sendWindowMs = 80 }
        expired.car.fake.isInRange.value = false
        await expired.open()
        await assertBleError(.commandRejected(.notReady)) { _ = try await expired.link.send(.doorOpen) }

        let left = garage(remembered: known)
        left.car.fake.isInRange.value = false
        await left.open()
        let tap = Task { try await left.link.send(.doorOpen) }
        try await settle()
        left.link.setForeground(false)
        await assertBleError(.commandRejected(.notReady)) { _ = try await tap.value }

        let cancelled = garage(remembered: known)
        cancelled.car.fake.isInRange.value = false
        await cancelled.open()
        let closedPad = Task { try await cancelled.link.send(.doorOpen) }
        try await settle()
        closedPad.cancel()
        let result = await closedPad.result
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError) }

        // Araç sonradan menzile girse de vazgeçilen dokunuş gönderilmez.
        for g in [expired, left, cancelled] { g.car.fake.isInRange.value = true }
        try await eventually("bağlandı") { expired.link.phase.value == .ready && cancelled.link.phase.value == .ready }
        try await settle()
        for g in [expired, left, cancelled] { XCTAssertTrue(g.sentCommands.isEmpty) }
    }

    func testSilentSessionIsReplacedBeforeSending() async throws {
        let g = try await opened(garage { $0.freshStatusMs = 200; $0.resumeMs = 100 })
        g.sendsStatus.value = false
        try await Task.sleep(nanoseconds: 300_000_000)
        let tap = Task { try await g.link.send(.doorOpen) }
        try await eventually("yeniden bağlandı") { g.connects >= 2 }
        g.sendsStatus.value = true
        let outcome = try await tap.value
        XCTAssertEqual(outcome, .confirmed)
        XCTAssertEqual(g.sentCommands, [0x02])
    }

    // MARK: Arka plan

    func testBackgroundKeepsSessionSilentAndResumesInstantly() async throws {
        let g = try await opened(garage())
        g.link.setForeground(false)
        try await eventually("durum sustu") { g.car.fake.notifyChanges.value == [false] }
        XCTAssertEqual(g.controller.state.value, .ready)
        XCTAssertEqual(g.link.phase.value, .connecting, "Eski durum güncel gibi gösterilmemeli")
        await assertBleError(.commandRejected(.notReady)) { _ = try await g.link.send(.doorOpen) }

        g.link.setForeground(true)
        try await eventually("sürdü") { g.link.phase.value == .ready }
        XCTAssertEqual(g.car.fake.notifyChanges.value, [false, true])
        XCTAssertEqual(g.connects, 1, "Yaşayan oturum yeniden kurulmamalı")
        let outcome = try await g.link.send(.doorOpen)
        XCTAssertEqual(outcome, .confirmed)
    }

    func testDeadBackgroundSessionIsReplacedOnReturn() async throws {
        let g = try await opened(garage { $0.resumeMs = 100 })
        g.link.setForeground(false)
        try await eventually("durum sustu") { g.car.fake.notifyChanges.value == [false] }
        g.sendsStatus.value = false
        await g.link.settle() // Uygulama uyumadan önceki gibi: yoldaki son durum işlensin.
        g.link.setForeground(true)
        try await eventually("yeni oturum") { g.connects == 2 }
        g.sendsStatus.value = true
        try await eventually("hazır") { g.link.phase.value == .ready }
    }

    func testBackgroundWaitsForKnownCarAndGivesUpAtRangeEdge() async throws {
        let g = garage(remembered: known) { $0.backgroundConnects = 2 }
        g.car.fake.isInRange.value = false
        await g.link.start()
        g.link.setAllowed(true)
        try await eventually("bekliyor") { g.car.fake.connectTimeouts.value == [nil] }
        try await settle()
        XCTAssertEqual(g.car.fake.scanCalls.value, 0, "Arka planda taranmamalı")

        g.car.fake.isInRange.value = true
        try await eventually("hazır ve sessiz") {
            g.controller.state.value == .ready && g.car.fake.notifyChanges.value == [false]
        }
        g.car.fake.linkState.set(.disconnected)
        try await eventually("ikinci bağlantı") { g.car.fake.notifyChanges.value == [false, false] }
        g.car.fake.linkState.set(.disconnected)
        try await settle()
        XCTAssertEqual(g.connects, 2, "Menzil kenarında sınırsız yeniden bağlanmamalı")
        XCTAssertTrue(g.sentCommands.isEmpty)

        g.link.setForeground(true)
        try await eventually("önde yeniden bağlandı") { g.link.phase.value == .ready }
    }

    func testBackgroundLinkCanBeTurnedOff() async throws {
        let g = try await opened(garage())
        g.link.setStaysConnected(false)
        g.link.setForeground(false)
        try await eventually("bırakıldı") { g.car.fake.linkState.value == .disconnected && g.link.phase.value == .off }
        try await settle()
        XCTAssertEqual(g.connects, 1)
    }

    func testUnknownCarIsNotSoughtInBackground() async throws {
        let g = garage()
        await g.link.start()
        g.link.setAllowed(true)
        try await settle()
        XCTAssertEqual(g.connects, 0)
        XCTAssertEqual(g.car.fake.scanCalls.value, 0)
    }
}

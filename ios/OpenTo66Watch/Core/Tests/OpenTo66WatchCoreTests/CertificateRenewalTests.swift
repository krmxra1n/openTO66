import XCTest
@testable import OpenTo66WatchCore

/// Saat sertifikasının süresi dolmadan sessizce yenilenmesi.
final class CertificateRenewalTests: XCTestCase {
    private let day: Int64 = 24 * 60 * 60 * 1_000
    private let setupDay: Int64 = 1_796_128_200_000 // 01.12.2026 12:30 UTC

    private final class Rig {
        let now: StateBox<Int64>
        let link = FakeWatchLink(.connected)
        let store: WatchStateStore
        let controller: WatchController

        init(now: Int64, saved: PersistedWatchState) throws {
            let now = StateBox(now)
            self.now = now
            store = WatchStateStore(blobs: InMemoryBlobStore(try JSONEncoder().encode(saved), failWrites: false))
            controller = WatchController(
                link: link, keys: FakeWatchKeyStore(present: true), store: store, clock: { now.value }
            )
        }

        var ui: WatchUiState { controller.state.value }
        var requests: Int { link.publicKeyRequests.count }
        func saved() async throws -> PersistedWatchState { try await XCTUnwrapAsync(await store.load()) }

        /// Telefonla bağlantı kesilip gelir; saat her seferinde ihtiyacına bakar.
        func reconnect() async throws {
            link.connection.set(.disconnected)
            try await eventually("koptu") { self.ui.link == .disconnected }
            link.connection.set(.connected)
            try await eventually("geldi") { self.ui.link == .connected }
            try await settle()
        }
    }

    private func certificate(issuedAt ms: Int64) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        func bytes(_ date: Date) -> Bytes {
            let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            return [c.minute!, c.hour!, c.day!, c.month!, c.year! & 0xff, c.year! >> 8].map(UInt8.init)
        }
        let issued = Date(timeIntervalSince1970: Double(ms) / 1_000)
        var cert = Bytes(Data(base64Encoded: certificateBase64())!)
        cert.replaceSubrange(34..<40, with: bytes(issued))
        cert.replaceSubrange(40..<46, with: bytes(calendar.date(byAdding: .year, value: 1, to: issued)!))
        return Data(cert).base64EncodedString()
    }

    private func start(daysAfterSetup days: Int64) async throws -> (Rig, original: String) {
        let original = certificate(issuedAt: setupDay)
        let rig = try Rig(now: setupDay + days * day, saved: PersistedWatchState(
            accountId: "user-123", certificateBase64: original, certificatePublicKeyHex: testPublicKey
        ))
        await rig.controller.start()
        addTeardownBlock { await rig.controller.stop() }
        try await eventually("hazır") { rig.ui.certificateStatus == .available && rig.ui.link == .connected }
        try await settle()
        return (rig, original)
    }

    /// Süresi yaklaşan sertifikanın yenisi telefondan gelmiş saat.
    private func startRenewed() async throws -> (Rig, original: String, renewed: String) {
        let (rig, original) = try await start(daysAfterSetup: 100)
        let renewed = certificate(issuedAt: rig.now.value)
        rig.link.emit(certificateMessage(renewed))
        try await eventuallyAsync("yenisi saklandı") { try await rig.saved().certificateBase64 == renewed }
        return (rig, original, renewed)
    }

    func testDatesMatchOfficialRecord() throws {
        var cert = Bytes(repeating: 0, count: 247)
        // 15.01.2026 10:30 → 15.01.2027 10:30 (dakika, saat, gün, ay, yıl).
        cert.replaceSubrange(34..<46, with: [30, 10, 15, 1, 0xea, 0x07, 30, 10, 15, 1, 0xeb, 0x07])
        let dates = try XCTUnwrap(CertificateDates(cert))
        XCTAssertEqual(dates.issuedAt.timeIntervalSince1970, 1_768_473_000)
        XCTAssertEqual(dates.expiresAt.timeIntervalSince(dates.issuedAt), 365 * 24 * 60 * 60)
        XCTAssertFalse(dates.needsRenewal(at: dates.issuedAt.addingTimeInterval(90 * 86_400)))
        XCTAssertTrue(dates.needsRenewal(at: dates.issuedAt.addingTimeInterval(92 * 86_400)))

        cert[36] = 31; cert[37] = 2
        XCTAssertNil(CertificateDates(cert), "31 Şubat")
        XCTAssertNil(CertificateDates(Bytes(repeating: 0, count: 247)))
        XCTAssertNil(CertificateDates([1, 2, 3]))
    }

    func testFreshCertificateIsLeftAlone() async throws {
        let (rig, _) = try await start(daysAfterSetup: 60)
        try await rig.reconnect()
        XCTAssertEqual(rig.requests, 0)
    }

    func testAgeingCertificateIsReplacedWithoutDisturbingTheUser() async throws {
        let (rig, original) = try await start(daysAfterSetup: 100)
        XCTAssertEqual(rig.requests, 1)
        XCTAssertEqual(rig.ui.certificateStatus, .available, "anahtar bu sırada da kullanılır")
        let noticeId = rig.ui.noticeId

        let renewed = certificate(issuedAt: rig.now.value)
        rig.link.emit(certificateMessage(renewed))
        try await eventuallyAsync("saklandı") { try await rig.saved().certificateBase64 == renewed }
        let backup = try await rig.saved().previousCertificateBase64
        XCTAssertEqual(backup, original)
        XCTAssertEqual(rig.ui.noticeId, noticeId, "sessizce yenilenir")

        // Araçta çalışınca yedek atılır; bir daha istenmez.
        _ = await rig.controller.activeCertificate()
        await rig.controller.reportCertificate(worked: true)
        let after = try await rig.saved()
        XCTAssertEqual(after.certificateBase64, renewed)
        XCTAssertNil(after.previousCertificateBase64)
        try await rig.reconnect()
        XCTAssertEqual(rig.requests, 1)
    }

    func testUnansweredRequestIsRepeatedNextDay() async throws {
        let (rig, original) = try await start(daysAfterSetup: 100)
        try await rig.reconnect()
        XCTAssertEqual(rig.requests, 1)
        rig.now.set(rig.now.value + day)
        try await rig.reconnect()
        XCTAssertEqual(rig.requests, 2)
        let kept = try await rig.saved().certificateBase64
        XCTAssertEqual(kept, original)
    }

    func testCertificateThatFailsInTheCarIsRolledBack() async throws {
        let (rig, original, renewed) = try await startRenewed()
        _ = await rig.controller.activeCertificate()
        await rig.controller.reportCertificate(worked: false)
        var saved = try await rig.saved()
        XCTAssertEqual(saved.certificateBase64, original)
        XCTAssertNil(saved.previousCertificateBase64)

        // Telefon aynısını yine yollarsa kullanılmaz.
        rig.link.emit(certificateMessage(renewed))
        try await settle()
        saved = try await rig.saved()
        XCTAssertEqual(saved.certificateBase64, original)

        rig.now.set(rig.now.value + 29 * day)
        try await rig.reconnect()
        XCTAssertEqual(rig.requests, 1)
        rig.now.set(rig.now.value + 2 * day)
        try await rig.reconnect()
        XCTAssertEqual(rig.requests, 2, "bir ay sonra yeniden denenir")
    }

    func testConnectionMadeWithTheOldCertificateDoesNotJudgeTheNewOne() async throws {
        let (rig, original) = try await start(daysAfterSetup: 100)
        _ = await rig.controller.activeCertificate()
        let renewed = certificate(issuedAt: rig.now.value)
        rig.link.emit(certificateMessage(renewed))
        try await eventuallyAsync("saklandı") { try await rig.saved().certificateBase64 == renewed }
        for worked in [true, false] {
            await rig.controller.reportCertificate(worked: worked)
            let saved = try await rig.saved()
            XCTAssertEqual(saved.certificateBase64, renewed)
            XCTAssertEqual(saved.previousCertificateBase64, original)
        }
    }

    func testExpiredCertificateIsAskedForHourlyAndIsNoBackup() async throws {
        let (rig, _) = try await start(daysAfterSetup: 400)
        XCTAssertEqual(rig.requests, 1)
        rig.now.set(rig.now.value + 2 * 60 * 60 * 1_000)
        try await rig.reconnect()
        XCTAssertEqual(rig.requests, 2)

        let renewed = certificate(issuedAt: rig.now.value)
        rig.link.emit(certificateMessage(renewed))
        try await eventuallyAsync("saklandı") { try await rig.saved().certificateBase64 == renewed }
        let backup = try await rig.saved().previousCertificateBase64
        XCTAssertNil(backup)
    }

    func testOldQueuedContextDoesNotUndoTheRenewal() async throws {
        let (rig, original, renewed) = try await startRenewed()
        _ = await rig.controller.activeCertificate()
        await rig.controller.reportCertificate(worked: true)
        rig.link.emit(certificateMessage(original))
        try await settle()
        let saved = try await rig.saved()
        XCTAssertEqual(saved.certificateBase64, renewed)
    }

    func testValidityIsReportedOncePerLaunchEvenIfDataIsFresh() async throws {
        let (rig, _) = try await start(daysAfterSetup: 5)
        func reports() -> Int { rig.link.sent.value.filter { $0.type == .refreshDeviceInfo }.count }
        XCTAssertEqual(reports(), 1)
        rig.link.emit(WireMessage(type: .initialContext, accountId: "user-123"))
        try await eventually("yanıt geldi") { !rig.ui.refreshing }
        try await rig.reconnect()
        XCTAssertEqual(reports(), 1, "Her bağlanışta telefonu yormasın")
        XCTAssertEqual(rig.requests, 0, "Geçerli anahtar yeniden istenmez")
    }

    func testValidityIsShownAndReportedWithoutTheCertificate() async throws {
        let (rig, _) = try await start(daysAfterSetup: 5)
        let end = setupDay + 365 * day
        XCTAssertEqual(rig.ui.certificateExpiresAtMs, end)
        XCTAssertEqual(WatchTexts.day(end, in: TimeZone(secondsFromGMT: 0)!), "1 Ara 2027")

        await rig.controller.requestRefresh()
        XCTAssertEqual(rig.link.sent.value.last, WireMessage(
            type: .refreshDeviceInfo,
            keyInfo: .map(["issuedAtMs": .int(setupDay), "expiresAtMs": .int(end)])
        ))
    }
}

private func XCTUnwrapAsync<T>(_ value: T?) async throws -> T { try XCTUnwrap(value) }

/// `eventually`, saklanan durumu okumak için bekleyebilen hâliyle.
private func eventuallyAsync(
    _ what: String, line: UInt = #line, _ check: () async throws -> Bool
) async throws {
    for _ in 0..<500 {
        if try await check() { return }
        try await Task.sleep(nanoseconds: 10_000_000)
    }
    XCTFail("Olmadı: \(what)", line: line)
}

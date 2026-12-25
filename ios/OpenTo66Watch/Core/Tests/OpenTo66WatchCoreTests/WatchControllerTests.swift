import XCTest
@testable import OpenTo66WatchCore

final class WatchControllerTests: XCTestCase {
    private struct Rig {
        let link: FakeWatchLink
        let keys: FakeWatchKeyStore
        let store: WatchStateStore
        let controller: WatchController

        var ui: WatchUiState { controller.state.value }
        func saved() async -> PersistedWatchState? { try? await store.load() }
        func until(_ what: String, line: UInt = #line, _ check: (WatchUiState) -> Bool) async throws {
            try await eventually(what, line: line) { check(ui) }
        }
    }

    private func startRig(
        link status: WatchLinkStatus = .connected,
        keys: FakeWatchKeyStore = FakeWatchKeyStore(),
        saved: PersistedWatchState? = nil,
        failWrites: Bool = false,
        refreshTimeoutMs: Int = 15_000,
        certificateTimeoutMs: Int = 120_000,
        climateTimeoutMs: Int = 20_000
    ) async throws -> Rig {
        let blob = try saved.map { try JSONEncoder().encode($0) }
        let store = WatchStateStore(blobs: InMemoryBlobStore(blob, failWrites: failWrites))
        let link = FakeWatchLink(status)
        let controller = WatchController(
            link: link, keys: keys, store: store,
            clock: { 1_700_000_000_000 }, refreshTimeoutMs: refreshTimeoutMs,
            certificateTimeoutMs: certificateTimeoutMs, climateTimeoutMs: climateTimeoutMs
        )
        await controller.start()
        try await eventually("taşıma başladı") { link.startCalls.value == 1 }
        addTeardownBlock { await controller.stop() }
        return Rig(link: link, keys: keys, store: store, controller: controller)
    }

    private func startWithCertificate() async throws -> Rig {
        let rig = try await startRig()
        rig.link.emit(initialContext())
        rig.link.emit(certificateMessage())
        try await rig.until("sertifika hazır") { $0.certificateStatus == .available }
        return rig
    }

    private func session(cert: String? = nil, certKey: String? = nil) -> PersistedWatchState {
        PersistedWatchState(
            accountId: "user-123",
            tokens: WatchTokens(accessToken: "old", refreshToken: "old", expiresAtMs: 1, tokenType: "Bearer"),
            vehicle: .fromWire(WireValue(native: vehicleMap(51))),
            certificateBase64: cert, certificatePublicKeyHex: certKey
        )
    }

    func testSessionlessWatchGeneratesKeyButDoesNotPublishIt() async throws {
        let rig = try await startRig()
        try await rig.until("anahtar hazır") { $0.keyReady && $0.link == .connected }
        try await settle()
        XCTAssertFalse(rig.ui.hasSession)
        XCTAssertEqual(rig.ui.certificateStatus, .none)
        XCTAssertTrue(rig.link.sent.value.isEmpty)
        let generated = await rig.keys.generated
        XCTAssertEqual(generated, 1)
    }

    func testInitialContextPersistsSessionAndAnnouncesKeyOnce() async throws {
        let rig = try await startRig()
        rig.link.applicationContext.set(initialContext())
        try await rig.until("sertifika isteniyor") { $0.hasSession && $0.certificateStatus == .requesting }
        try await eventually("anahtar ilanı") { rig.link.publicKeyRequests.count == 1 }
        XCTAssertEqual(rig.ui.vehicle?.batteryPercent, 79)
        XCTAssertEqual(rig.ui.lastUpdatedAtMs, 1_700_000_000_000)
        XCTAssertEqual(rig.ui.notice, .sessionUpdated)
        XCTAssertEqual(rig.link.publicKeyRequests.first?.pubKey, testPublicKey)
        let saved = await rig.saved()
        XCTAssertEqual(saved?.tokens?.accessToken, "test-access-token")
        XCTAssertEqual(saved?.accountId, "user-123")
        XCTAssertFalse(String(reflecting: rig.ui).contains("test-access-token"))
    }

    func testValidCertificateIsStoredAndNotReannounced() async throws {
        let rig = try await startWithCertificate()
        XCTAssertEqual(rig.ui.notice, .certificateAvailable)
        let saved = await rig.saved()
        XCTAssertEqual(saved?.certificateBase64, certificateBase64())
        XCTAssertEqual(saved?.certificatePublicKeyHex, testPublicKey)
        let active = await rig.controller.activeCertificate()
        XCTAssertEqual(active, syntheticCertificate(testIdentity.publicKey65))
        await rig.controller.retryCertificate()
        XCTAssertEqual(rig.link.publicKeyRequests.count, 1)
        XCTAssertFalse(String(reflecting: rig.ui).contains(certificateBase64()))
    }

    func testInvalidCertificateDoesNotEraseValidOne() async throws {
        let rig = try await startWithCertificate()
        for bad in ["AA==", certificateBase64(SyntheticKeyPair().publicKey65)] {
            let before = rig.ui.noticeId
            rig.link.emit(certificateMessage(bad))
            try await rig.until("reddedildi") { $0.notice == .certificateRejected && $0.noticeId > before }
            XCTAssertEqual(rig.ui.certificateStatus, .available)
            let saved = await rig.saved()
            XCTAssertEqual(saved?.certificateBase64, certificateBase64())
        }
    }

    func testSameCertificateRepeatedDoesNotRepeatNotice() async throws {
        let rig = try await startWithCertificate()
        let before = rig.ui.noticeId
        let saved = await rig.saved()
        rig.link.emit(certificateMessage())
        try await settle()
        XCTAssertEqual(rig.ui.certificateStatus, .available)
        XCTAssertEqual(rig.ui.noticeId, before)
        let savedAgain = await rig.saved()
        XCTAssertEqual(savedAgain?.certificateBase64, saved?.certificateBase64)
    }

    func testInitialContextCanCarryCertificateAlongsideSession() async throws {
        let rig = try await startRig()
        rig.link.emit(initialContext(certificateBase64: certificateBase64()))
        try await rig.until("context ile sertifika") { $0.certificateStatus == .available }
        let saved = await rig.saved()
        XCTAssertEqual(saved?.tokens?.accessToken, "test-access-token")
        XCTAssertEqual(saved?.certificateBase64, certificateBase64())
        XCTAssertTrue(rig.link.publicKeyRequests.isEmpty)
    }

    func testCertificateForAnotherKeyIsRejected() async throws {
        let rig = try await startRig()
        rig.link.emit(initialContext())
        rig.link.emit(certificateMessage(certificateBase64(SyntheticKeyPair().publicKey65)))
        try await rig.until("reddedildi") { $0.notice == .certificateRejected }
        XCTAssertEqual(rig.ui.certificateStatus, .failed)
        let saved = await rig.saved()
        XCTAssertNil(saved?.certificateBase64)
        let active = await rig.controller.activeCertificate()
        XCTAssertNil(active)
        XCTAssertEqual(rig.link.publicKeyRequests.count, 1)
    }

    func testJwtUpdatesOnlyCredentials() async throws {
        let rig = try await startWithCertificate()
        rig.link.emit(WireMessage(
            type: .jwt, jwtData: WireValue(native: tokenMap(access: "new-access", refresh: "new-refresh")),
            accountId: "user-456"
        ))
        try await eventually("jwt yazıldı") { await rig.saved()?.tokens?.accessToken == "new-access" }
        let saved = await rig.saved()
        XCTAssertEqual(saved?.tokens?.refreshToken, "new-refresh")
        XCTAssertEqual(saved?.accountId, "user-456")
        XCTAssertEqual(saved?.vehicle?.batteryPercent, 79)
        XCTAssertEqual(rig.ui.certificateStatus, .available)
    }

    func testSignOutWipesEverythingButKeepsHardwareKey() async throws {
        let rig = try await startWithCertificate()
        await rig.controller.recordSamPublicKey(SyntheticKeyPair().publicKey65)
        let pinned = await rig.controller.samPublicKeyForBle()
        XCTAssertNotNil(pinned)
        rig.link.applicationContext.set(WireMessage(type: .signOutContext))
        try await rig.until("oturum kapandı") { $0.notice == .signedOut }
        XCTAssertFalse(rig.ui.hasSession)
        XCTAssertNil(rig.ui.vehicle)
        XCTAssertNil(rig.ui.lastUpdatedAtMs)
        XCTAssertEqual(rig.ui.certificateStatus, .none)
        let saved = await rig.saved()
        XCTAssertNil(saved)
        let pinAfter = await rig.controller.samPublicKeyForBle()
        XCTAssertNil(pinAfter)
        let keyPresent = await rig.keys.present
        XCTAssertTrue(keyPresent)
        XCTAssertEqual(rig.link.publicKeyRequests.count, 1)
    }

    func testActionsAreUnsupportedAndDeleteClears() async throws {
        let rig = try await startRig()
        for action in WatchMessageType.allCases.filter(\.isUnverifiedAction) {
            let before = rig.ui.noticeId
            rig.link.emit(WireMessage(type: action))
            try await rig.until("desteklenmiyor") { $0.notice == .unsupportedMessage && $0.noticeId > before }
        }
        XCTAssertTrue(rig.link.sent.value.isEmpty)
        rig.link.emit(initialContext())
        try await eventually("anahtar ilanı") { rig.link.sent.value.count == 1 }
        rig.link.emit(WireMessage(type: .deleteCarData))
        try await rig.until("silindi") { $0.notice == .dataDeleted }
        XCTAssertFalse(rig.ui.hasSession)
        XCTAssertEqual(rig.link.sent.value.count, 1)
    }

    func testWatchWithoutKeyTellsThePhone() async throws {
        let rig = try await startRig()
        rig.link.emit(initialContext())
        try await rig.until("oturum") { $0.hasSession }
        await rig.controller.requestRefresh()
        XCTAssertEqual(rig.link.sent.value.last, WireMessage(type: .refreshDeviceInfo, keyInfo: .map([:])))
        XCTAssertNil(rig.ui.certificateExpiresAtMs)
        XCTAssertNil(WatchTexts.day(nil))
    }

    func testSlowPhoneDoesNotDelayTheCarConnection() async throws {
        let rig = try await startWithCertificate()
        let gate = Deferred<Void>()
        rig.link.sendGate.value = gate
        let request = Task { await rig.controller.requestRefresh() }
        try await rig.until("istek yolda") { $0.refreshing }

        // Araca bağlanırken okunanlar telefonun yanıtını beklemez.
        let read = Box(false)
        let reader = Task {
            let certificate = await rig.controller.activeCertificate()
            _ = await rig.controller.rememberedCar()
            read.value = certificate != nil
        }
        try await eventually("sertifika okundu") { read.value }

        gate.succeed(())
        await request.value
        await reader.value
        XCTAssertEqual(rig.link.sent.value.last?.type, .refreshDeviceInfo)
    }

    // MARK: Klima

    private func climateMessage(_ map: [String: Any]) -> WireMessage {
        WireMessage.tryParse(["type": 11, "climate": map] as [String: Any])!
    }

    func testClimateRequestGoesOnceAndFollowsPhoneAnswer() async throws {
        let rig = try await startRig()
        rig.link.emit(initialContext())
        try await rig.until("oturum") { $0.hasSession }

        await rig.controller.requestClimate(on: true, targetC: 45)
        let sent = rig.link.sent.value.filter { $0.type == .climate }
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent.first?.climate?.map?["on"]?.bool, true)
        XCTAssertEqual(sent.first?.climate?.map?["target"]?.finiteDouble, 30, "Hedef araç sınırında tutulur")
        XCTAssertEqual(rig.ui.climate, WatchClimate(isOn: true, targetC: 30, isPending: true))

        rig.link.emit(climateMessage(["on": true, "pending": true, "target": 22]))
        try await rig.until("telefon iletti") { $0.climate == WatchClimate(isOn: true, targetC: 22, isPending: true) }
        rig.link.emit(climateMessage(["on": true, "target": 22]))
        try await rig.until("araç uyguladı") { $0.climate == WatchClimate(isOn: true, targetC: 22) }
        XCTAssertFalse(rig.ui.climateFailed)
        let saved = await rig.saved()
        XCTAssertEqual(saved?.vehicle?.climate, WatchClimate(isOn: true, targetC: 22))
    }

    func testClimateFailureKeepsLastKnownState() async throws {
        let rig = try await startRig(climateTimeoutMs: 40)
        rig.link.emit(initialContext())
        rig.link.emit(climateMessage(["on": false, "target": 21]))
        try await rig.until("kapalı") { $0.climate?.isOn == false }
        let off = WatchClimate(isOn: false, targetC: 21)

        // Telefon yanıt vermiyor.
        await rig.controller.requestClimate(on: true, targetC: 21)
        try await rig.until("süre doldu") { $0.climateFailed }
        XCTAssertEqual(rig.ui.climate, off)

        // Telefon gönderemediğini söylüyor; yeni istek eski hatayı siler.
        await rig.controller.requestClimate(on: true, targetC: 21)
        XCTAssertFalse(rig.ui.climateFailed)
        rig.link.emit(climateMessage(["on": false, "target": 21, "failed": true]))
        try await rig.until("başarısız") { $0.climateFailed }
        XCTAssertEqual(rig.ui.climate, off)

        // Telefona ulaşılamıyor.
        rig.link.sendFails.value = true
        await rig.controller.requestClimate(on: true, targetC: 21)
        XCTAssertTrue(rig.ui.climateFailed)
        XCTAssertEqual(rig.ui.climate, off)
    }

    func testClimateNeedsSession() async throws {
        let rig = try await startRig()
        await rig.controller.requestClimate(on: true, targetC: 21)
        XCTAssertTrue(rig.link.sent.value.isEmpty)
        XCTAssertNil(rig.ui.climate)
    }

    // MARK: Hatırlanan araç

    func testRememberedCarIsForgottenWithSession() async throws {
        let rig = try await startRig()
        let car = RememberedCar(deviceId: "car-1", name: "Example Car 1")
        await rig.controller.rememberCar(car)
        let early = await rig.controller.rememberedCar()
        XCTAssertNil(early, "Oturum yokken araç saklanmaz")

        rig.link.emit(initialContext())
        try await rig.until("oturum") { $0.hasSession }
        await rig.controller.rememberCar(car)
        let known = await rig.controller.rememberedCar()
        XCTAssertEqual(known, car)
        let saved = await rig.saved()
        XCTAssertEqual(saved?.car, car)

        rig.link.emit(WireMessage(type: .signOutContext))
        try await rig.until("çıkış") { !$0.hasSession }
        let gone = await rig.controller.rememberedCar()
        XCTAssertNil(gone)
    }

    // MARK: Aracın Bluetooth bilgisi

    func testCarBluetoothComesFromPhoneAndLeavesWithSession() async throws {
        let rig = try await startRig()
        // Eski API dosyasında bu bölüm yoktur; oturum yine de açılır.
        var old = initialContext()
        old.bluetooth = nil
        rig.link.emit(old)
        try await rig.until("oturum") { $0.hasSession }
        XCTAssertFalse(rig.ui.hasCarBluetooth)
        let missing = await rig.controller.carBluetooth()
        XCTAssertNil(missing)

        rig.link.emit(initialContext())
        try await rig.until("bilgi geldi") { $0.hasCarBluetooth }
        let known = await rig.controller.carBluetooth()
        XCTAssertEqual(known, testBluetooth)
        let saved = await rig.saved()
        XCTAssertEqual(saved?.bluetooth, testBluetooth)

        // Bozuk bilgi, elde çalışanı silmez.
        var broken = initialContext(batteryPercent: 40)
        broken.bluetooth = WireValue(native: ["namePrefix": "x"])
        rig.link.emit(broken)
        try await rig.until("yeni veri") { $0.vehicle?.batteryPercent == 40 }
        let kept = await rig.controller.carBluetooth()
        XCTAssertEqual(kept, testBluetooth)

        rig.link.emit(WireMessage(type: .signOutContext))
        try await rig.until("çıkış") { !$0.hasSession }
        XCTAssertFalse(rig.ui.hasCarBluetooth)
        let gone = await rig.controller.carBluetooth()
        XCTAssertNil(gone)
    }

    // MARK: Yenileme

    func testRefreshWaitsForNextContext() async throws {
        let rig = try await startRig()
        rig.link.emit(initialContext())
        try await rig.until("oturum") { $0.certificateStatus == .requesting }
        await rig.controller.requestRefresh()
        XCTAssertTrue(rig.ui.refreshing)
        XCTAssertEqual(rig.link.sent.value.last?.type, .refreshDeviceInfo)
        rig.link.applicationContext.set(initialContext(access: "second-access", batteryPercent: 65))
        try await rig.until("yeni veri") { !$0.refreshing && $0.vehicle?.batteryPercent == 65 }
        let saved = await rig.saved()
        XCTAssertEqual(saved?.tokens?.accessToken, "second-access")
        XCTAssertEqual(rig.link.publicKeyRequests.count, 1)
    }

    func testRefreshIndicatorExpires() async throws {
        let rig = try await startRig(refreshTimeoutMs: 30)
        rig.link.emit(initialContext())
        try await rig.until("oturum") { $0.hasSession }
        await rig.controller.requestRefresh()
        try await rig.until("gösterge söndü") { !$0.refreshing && $0.notice == .phoneNotResponding }
    }

    func testLostCertificateReplyCanBeRetriedAndLateReplyIsAccepted() async throws {
        let rig = try await startRig(certificateTimeoutMs: 40)
        rig.link.emit(initialContext())
        try await rig.until("süre doldu") { $0.certificateStatus == .failed && $0.notice == .phoneNotResponding }
        await rig.controller.retryCertificate()
        XCTAssertEqual(rig.link.publicKeyRequests.count, 2)
        try await rig.until("yine süre doldu") { $0.certificateStatus == .failed }
        rig.link.emit(certificateMessage())
        try await rig.until("geç yanıt") { $0.certificateStatus == .available }
        try await settle()
        XCTAssertEqual(rig.ui.certificateStatus, .available, "Eski süre sayacı geçerli sertifikayı düşürmez")
    }

    func testJwtAndDeleteRequestsUseNumericTypesAndKeepSession() async throws {
        let rig = try await startRig()
        rig.link.emit(initialContext())
        try await rig.until("oturum") { $0.certificateStatus == .requesting }
        await rig.controller.requestJwt()
        XCTAssertEqual(rig.link.sent.value.last?.toWireDictionary()["type"] as? Int, 2)
        await rig.controller.requestDeleteCarData()
        XCTAssertEqual(rig.link.sent.value.last?.toWireDictionary()["type"] as? Int, 6)
        XCTAssertTrue(rig.ui.hasSession, "Telefon onaylamadan oturum silinmez")
    }

    func testReconnectReannouncesOnlyWhileCertificateIsMissing() async throws {
        let rig = try await startRig()
        rig.link.emit(initialContext())
        try await eventually("ilk ilan") { rig.link.publicKeyRequests.count == 1 }
        rig.link.connection.set(.disconnected)
        try await rig.until("istek düştü") { $0.link == .disconnected && $0.certificateStatus == .none }
        rig.link.connection.set(.connected)
        try await eventually("ikinci ilan") { rig.link.publicKeyRequests.count == 2 }
        rig.link.emit(certificateMessage())
        try await rig.until("sertifika") { $0.certificateStatus == .available }
        rig.link.connection.set(.disconnected)
        try await rig.until("koptu") { $0.link == .disconnected }
        rig.link.connection.set(.connected)
        try await rig.until("bağlandı") { $0.link == .connected }
        try await settle()
        XCTAssertEqual(rig.link.publicKeyRequests.count, 2)
        XCTAssertEqual(rig.ui.certificateStatus, .available)
    }

    func testRestartWithMatchingCertificateDoesNotReannounce() async throws {
        let rig = try await startRig(
            keys: FakeWatchKeyStore(present: true), saved: session(cert: certificateBase64(), certKey: testPublicKey)
        )
        try await rig.until("yüklendi") { $0.hasSession && $0.link == .connected }
        try await settle()
        XCTAssertEqual(rig.ui.certificateStatus, .available)
        XCTAssertEqual(rig.ui.vehicle?.batteryPercent, 51)
        // Anahtar yeniden istenmez; telefona yalnızca geçerliliği bildirilir.
        XCTAssertEqual(rig.link.sent.value.map(\.type), [.refreshDeviceInfo])
    }

    func testRestartWithoutCertificateAnnouncesAfterConnecting() async throws {
        let rig = try await startRig(
            link: .disconnected, keys: FakeWatchKeyStore(present: true), saved: session()
        )
        try await rig.until("yüklendi") { $0.hasSession && $0.link == .disconnected }
        XCTAssertTrue(rig.link.sent.value.isEmpty)
        rig.link.connection.set(.connected)
        try await eventually("ilan") { rig.link.publicKeyRequests.count == 1 }
    }

    func testCertificateBoundToOldOrRegeneratedKeyIsDiscarded() async throws {
        let oldKey = SyntheticKeyPair().publicKeyHex
        let bound = try await startRig(
            keys: FakeWatchKeyStore(present: true), saved: session(cert: certificateBase64(), certKey: oldKey)
        )
        try await eventually("yeniden ilan") { bound.link.publicKeyRequests.count == 1 }
        let boundSaved = await bound.saved()
        XCTAssertNil(boundSaved?.certificateBase64)

        let regenerated = try await startRig(saved: session(cert: certificateBase64(), certKey: testPublicKey))
        try await eventually("yeniden ilan") { regenerated.link.publicKeyRequests.count == 1 }
        let regeneratedSaved = await regenerated.saved()
        XCTAssertNil(regeneratedSaved?.certificateBase64)
    }

    func testCertificateWithoutSessionIsDiscarded() async throws {
        let rig = try await startRig(
            keys: FakeWatchKeyStore(present: true),
            saved: PersistedWatchState(certificateBase64: certificateBase64(), certificatePublicKeyHex: testPublicKey)
        )
        try await settle()
        XCTAssertEqual(rig.ui.certificateStatus, .none)
        let saved = await rig.saved()
        XCTAssertNil(saved?.certificateBase64)
        XCTAssertTrue(rig.link.sent.value.isEmpty)
    }

    func testKeyFailureIsSafeAndNeverPublishes() async throws {
        let rig = try await startRig(keys: FakeWatchKeyStore(fail: true))
        try await rig.until("anahtar yok") { $0.notice == .keyUnavailable }
        XCTAssertFalse(rig.ui.keyReady)
        rig.link.emit(initialContext())
        try await rig.until("oturum") { $0.hasSession }
        try await settle()
        XCTAssertTrue(rig.link.sent.value.isEmpty)
    }

    func testSendFailureCanBeRetried() async throws {
        let rig = try await startRig()
        rig.link.sendFails.value = true
        rig.link.emit(initialContext())
        try await rig.until("gönderilemedi") { $0.certificateStatus == .failed && $0.notice == .sendFailed }
        rig.link.sendFails.value = false
        await rig.controller.retryCertificate()
        XCTAssertEqual(rig.ui.certificateStatus, .requesting)
        XCTAssertEqual(rig.link.publicKeyRequests.count, 1)
    }

    func testStorageFailureKeepsSessionInMemory() async throws {
        let rig = try await startRig(failWrites: true)
        rig.link.emit(initialContext())
        try await rig.until("bellekte oturum") {
            $0.notice == .storageFailed && $0.certificateStatus == .requesting
        }
        XCTAssertEqual(rig.ui.vehicle?.batteryPercent, 79)
    }

    func testStopEndsProcessing() async throws {
        let rig = try await startRig()
        await rig.controller.stop()
        await rig.controller.stop()
        XCTAssertEqual(rig.link.stopCalls.value, 1)
        rig.link.emit(initialContext())
        await rig.controller.requestJwt()
        try await settle()
        XCTAssertFalse(rig.ui.hasSession)
        XCTAssertTrue(rig.link.sent.value.isEmpty)
    }
}

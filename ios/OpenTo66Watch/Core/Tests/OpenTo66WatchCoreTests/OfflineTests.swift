import XCTest
@testable import OpenTo66WatchCore

/// Telefon bir kez kurduktan sonra saat, telefon ve internet olmadan da araç anahtarıdır.
final class OfflineTests: XCTestCase {
    func testRestartedWatchFindsAndUnlocksTheCarWithoutThePhone() async throws {
        let blobs = InMemoryBlobStore()
        let keys = FakeWatchKeyStore()
        let phone = FakeWatchLink(.connected)
        let setup = WatchController(link: phone, keys: keys, store: WatchStateStore(blobs: blobs))
        await setup.start()
        phone.emit(initialContext())
        phone.emit(certificateMessage())
        try await eventually("sertifika hazır") { setup.state.value.certificateStatus == .available }
        await setup.stop()

        // Saat yeniden açıldı; telefon yok, hiçbir mesaj gelmiyor.
        let nobody = FakeWatchLink(.disconnected)
        let watch = WatchController(link: nobody, keys: keys, store: WatchStateStore(blobs: blobs))
        await watch.start()
        try await eventually("anahtar hazır") { WatchTexts.keyObstacle(watch.state.value) == nil }

        let car = SimulatedCar()
        car.fake.scanResults.value = [BleScanResult(deviceId: "car-1", name: "Example Car 1", rssi: -50)]
        let key = SmartAccessController(
            transport: car.fake,
            signer: testIdentity,
            certificateProvider: { await watch.activeCertificate() },
            bluetoothProvider: { await watch.carBluetooth() }
        )
        async let connected: Void = key.connect()
        try await eventually("el sıkışma") { key.state.value == .handshaking }
        try car.requestCertificate()
        try await connected
        XCTAssertEqual(car.fake.discovered.value, [testBluetooth])
        let result = try await key.sendCommand(
            CarCommand.doorOpen.rawValue,
            approval: CommandApproval(userConfirmed: true, safeConditionConfirmed: true)
        )
        XCTAssertEqual(result.command, .doorOpen)
        XCTAssertTrue(nobody.sent.value.isEmpty, "Telefona hiçbir şey sorulmadı")

        await key.close()
        await watch.stop()
    }
}

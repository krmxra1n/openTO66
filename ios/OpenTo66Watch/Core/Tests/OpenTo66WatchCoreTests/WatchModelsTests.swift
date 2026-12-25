import XCTest
@testable import OpenTo66WatchCore

final class WatchModelsTests: XCTestCase {
    func testVehicleKeepsOnlySafeKnownFields() throws {
        var wire = vehicleMap(78)
        wire["vin"] = "SHOULD-NOT-BE-KEPT"
        wire["plate"] = "34 TEST 01"
        wire["location"] = ["lat": 41.0, "lon": 29.0]
        wire["tires"] = [
            "frontLeft": ["pressure": ["value": 2.4, "unit": "bar"] as [String: Any]],
            "spare": ["pressure": ["value": 9.9, "unit": "bar"] as [String: Any]],
        ]
        let v = try XCTUnwrap(WatchVehicleData.fromWire(WireValue(native: wire)))
        XCTAssertEqual(v.batteryPercent, 78)
        XCTAssertEqual(v.range, WatchQuantity(value: 412.5, unit: "km"))
        XCTAssertEqual(v.batteryEnergyKwh, 61.2)
        XCTAssertEqual(v.isCharging, false)
        XCTAssertEqual(v.driveMode, "Konfor")
        XCTAssertEqual(v.lowVoltagePercent, 87)
        XCTAssertEqual(v.outsideTemp?.value, 12)
        XCTAssertEqual(v.tires["frontLeft"]?.pressure?.value, 2.4)
        XCTAssertEqual(Set(v.tires.keys), ["frontLeft"])
        let text = String(reflecting: v)
        for secret in ["SHOULD-NOT-BE-KEPT", "34 TEST 01", "41.0"] { XCTAssertFalse(text.contains(secret)) }
    }

    func testEmptyMalformedOrExtremeVehicleData() {
        for bad: Any? in [nil, "x", [String: Any](), ["vin": "abc"]] {
            XCTAssertNil(WatchVehicleData.fromWire(WireValue(native: bad)))
        }
        func percent(_ v: Any) -> Int? {
            WatchVehicleData.fromWire(WireValue(native: ["batteryPercent": v]))?.batteryPercent
        }
        XCTAssertEqual(percent(1e300), 100)
        XCTAssertEqual(percent(-5), 0)
        XCTAssertEqual(percent(54.6), 55)
        XCTAssertNil(percent(Double.infinity))
        XCTAssertNil(percent(true))
    }

    func testTokensRequireAccessTokenAndAreRedacted() throws {
        let t = try XCTUnwrap(WatchTokens.fromWire(WireValue(native: tokenMap(access: "SECRET-A", refresh: "SECRET-R"))))
        XCTAssertEqual(t.accessToken, "SECRET-A")
        XCTAssertEqual(t.refreshToken, "SECRET-R")
        XCTAssertEqual(t.expiresAtMs, 1_900_000_000_000)
        XCTAssertEqual(t.tokenType, "Bearer")
        XCTAssertFalse(String(reflecting: t).contains("SECRET"))
        XCTAssertFalse(String(reflecting: PersistedWatchState(accountId: "SECRET-U", tokens: t)).contains("SECRET"))
        XCTAssertNil(WatchTokens.fromWire(WireValue(native: ["refreshToken": "only-refresh"])))
        XCTAssertNil(WatchTokens.fromWire(nil))
    }

    func testStateStoreRoundTripsClearsAndSurvivesCorruption() async throws {
        let store = WatchStateStore(blobs: InMemoryBlobStore())
        let original = PersistedWatchState(
            accountId: "user-1",
            tokens: WatchTokens(accessToken: "a", refreshToken: "r", expiresAtMs: 123, tokenType: "Bearer"),
            vehicle: .fromWire(WireValue(native: vehicleMap(55))),
            certificateBase64: certificateBase64(),
            certificatePublicKeyHex: testPublicKey,
            samPublicKeyHex: testPublicKey,
            bluetooth: testBluetooth
        )
        try await store.save(original)
        let loaded = try await store.load()
        XCTAssertEqual(loaded, original)
        try await store.clear()
        let cleared = try await store.load()
        XCTAssertNil(cleared)
        let corrupt = try await WatchStateStore(blobs: InMemoryBlobStore(Data("{not-json".utf8))).load()
        XCTAssertNil(corrupt)
    }

    private func carStatus(lock: UInt8 = 1, door: UInt8 = 0, window: UInt8 = 0, trunk: UInt8 = 0) throws -> CarStatus {
        try CarStatus(bytes: [1, 1, lock, door, 0, 0, 0, trunk, 0, window, 0, 0, 1, 1, 3])
    }

    func testHeadlineShowsRealLockStateOnlyWhenReady() throws {
        func home(_ phase: CarLinkPhase, _ status: CarStatus?, charging: Bool = false) -> WatchTexts.Headline {
            WatchTexts.headline(phase, status: status, isCharging: charging, model: "SUV")
        }
        XCTAssertEqual(home(.ready, try carStatus(lock: 1)), .init("Kilitli", .locked))
        XCTAssertEqual(home(.ready, try carStatus(lock: 2)), .init("Kilit açık", .unlocked))
        XCTAssertEqual(home(.ready, try carStatus(lock: 9)), .init("Bağlı", .plain))
        // Bağlantı yokken son bilinen kilit durumu güncelmiş gibi gösterilmez.
        for phase: CarLinkPhase in [.off, .away, .blocked("x"), .unpaired] {
            XCTAssertEqual(home(phase, try carStatus(lock: 1)), .init("SUV", .plain))
            XCTAssertEqual(home(phase, nil, charging: true), .init("Şarj oluyor", .charging))
        }
        XCTAssertEqual(home(.connecting, try carStatus(lock: 1)), .init("Bağlanıyor", .connecting))

        XCTAssertEqual(WatchTexts.keyHeadline(.ready, status: try carStatus()).text, "Kilitli")
        XCTAssertEqual(WatchTexts.keyHeadline(.ready, status: try carStatus(window: 200)).text, "Kilitli · Cam açık")
        XCTAssertEqual(WatchTexts.keyHeadline(.ready, status: try carStatus(lock: 2, door: 1)).text, "Kilit açık · Kapı açık")
        XCTAssertTrue(try carStatus(trunk: 1).isTrunkOpen)
    }

    func testKeyObstacleAndFailureTexts() {
        var ui = WatchUiState()
        XCTAssertNotNil(WatchTexts.keyObstacle(ui))
        ui.keyReady = true
        XCTAssertEqual(WatchTexts.keyObstacle(ui), "iPhone’da openTO66’yı aç")
        ui.hasSession = true
        // Anahtar hazır olsa bile araç bu bilgi olmadan bulunamaz.
        for status: WatchCertificateStatus in [.none, .requesting, .available, .failed] {
            ui.certificateStatus = status
            XCTAssertEqual(WatchTexts.keyObstacle(ui), "iPhone’da API dosyasını güncelle")
        }
        ui.hasCarBluetooth = true
        ui.certificateStatus = .failed
        ui.notice = .phoneNotResponding
        XCTAssertEqual(WatchTexts.keyObstacle(ui), "iPhone yanıt vermedi")
        ui.certificateStatus = .available
        XCTAssertNil(WatchTexts.keyObstacle(ui))

        XCTAssertEqual(WatchTexts.commandFailure(BleProtocolError.rejected(.engineNotStartable, "")), "Şu an çalıştırılamıyor")
        XCTAssertEqual(WatchTexts.commandFailure(BleProtocolError.rejected(.notReady, "")), "Araca bağlanılamadı")
        XCTAssertEqual(WatchTexts.commandFailure(BleProtocolError.commandFailed("")), "Araç onaylamadı")
        XCTAssertNil(WatchTexts.commandResult(.confirmed, .doorOpen))
        XCTAssertEqual(WatchTexts.commandResult(.accepted, .doorOpen), "Araç onaylamadı")
        XCTAssertEqual(WatchTexts.commandResult(.accepted, .carStart), "Çalıştırma isteği iletildi")
    }

    func testNumbersClimateAndAgeTexts() {
        XCTAssertEqual(WatchTexts.quantity(WatchQuantity(value: 412.5, unit: "km")), "412,5 km")
        XCTAssertEqual(WatchTexts.quantity(WatchQuantity(value: 24_518, unit: "km")), "24.518 km")
        XCTAssertNil(WatchTexts.quantity(WatchQuantity(value: nil, unit: "km")))
        for (value, text) in [(0, "0"), (-5, "-5"), (-0.04, "0"), (21.95, "22"), (999.96, "1.000"), (1_234_567.8, "1.234.567,8")] {
            XCTAssertEqual(WatchTexts.number(value), text)
        }
        XCTAssertNil(WatchTexts.number(.infinity))

        XCTAssertEqual(WatchTexts.climate(nil, failed: false), "Klima")
        XCTAssertEqual(WatchTexts.climate(.init(isOn: true, targetC: 22), failed: false), "Açık")
        XCTAssertEqual(WatchTexts.climate(.init(isOn: true, targetC: 22, isPending: true), failed: false), "Açılıyor")
        XCTAssertEqual(WatchTexts.climate(.init(isOn: false, targetC: 22, isPending: true), failed: false), "Kapanıyor")
        XCTAssertEqual(WatchTexts.climate(.init(isOn: false, targetC: 22), failed: true), "Gönderilemedi")

        XCTAssertEqual(WatchTexts.updatedAgo(0, nowMs: 30_000), "az önce")
        XCTAssertEqual(WatchTexts.updatedAgo(0, nowMs: 5 * 60_000), "5 dk önce")
        XCTAssertEqual(WatchTexts.updatedAgo(0, nowMs: 49 * 3_600_000), "2 gün önce")
    }

    func testCarBluetoothIsTakenWholeOrNotAtAll() {
        func parse(_ change: (inout [String: Any]) -> Void = { _ in }) -> CarBluetooth? {
            var map = bluetoothMap()
            change(&map)
            return .fromWire(WireValue(native: map))
        }
        XCTAssertEqual(parse(), testBluetooth)
        XCTAssertEqual(parse()?.characteristic(.command), testBluetooth.command)
        XCTAssertEqual(parse()?.characteristic(.status), testBluetooth.status)
        // İki saat uygulaması aynı biçimi saklar: küçük harfli kimlik.
        XCTAssertEqual(
            parse { $0["service"] = "0000ABCD-0000-4000-8000-000000000001" }?.service,
            "0000abcd-0000-4000-8000-000000000001"
        )
        for key in ["namePrefix", "service", "command", "status"] {
            XCTAssertNil(parse { $0[key] = nil }, key)
            for bad: Any in ["", "  ", 5, String(repeating: "x", count: 65)] {
                XCTAssertNil(parse { $0[key] = bad }, "\(key)=\(bad)")
            }
        }
        XCTAssertNil(parse { $0["service"] = "2902" })
        XCTAssertNil(CarBluetooth.fromWire(nil))
        XCTAssertNil(CarBluetooth.fromWire(WireValue(native: "x")))
    }

    func testClimateAndLookParseSafely() throws {
        func climate(_ map: [String: Any]) -> WatchClimate? { .fromWire(WireValue(native: map)) }
        XCTAssertEqual(climate(["on": true, "target": 22.4, "pending": true]), .init(isOn: true, targetC: 22, isPending: true))
        XCTAssertEqual(climate(["target": 1e300]), .init(isOn: nil, targetC: 30))
        XCTAssertEqual(climate(["target": -4]), .init(isOn: nil, targetC: 16))
        XCTAssertNil(climate(["on": true]))

        var map = vehicleMap()
        map["look"] = "suv_lacivert"
        map["climate"] = ["on": false, "target": 21] as [String: Any]
        let v = try XCTUnwrap(WatchVehicleData.fromWire(WireValue(native: map)))
        XCTAssertEqual(v.look, "suv_lacivert")
        XCTAssertEqual(CarArt.name(v.look), "suv_lacivert")
        XCTAssertEqual(CarArt.name("t99_mor"), "suv_gri")
        XCTAssertEqual(CarArt.model("sedan_mavi"), "Sedan")
        XCTAssertEqual(CarArt.model(nil), "SUV")
        XCTAssertEqual(v.climate, .init(isOn: false, targetC: 21))

        // Eski sürümün kaydı yeni alanlar olmadan da okunur.
        let old = Data(#"{"batteryPercent":58,"tires":{}}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(WatchVehicleData.self, from: old).batteryPercent, 58)
    }

    func testDataTimePrefersPhoneFetchTime() throws {
        let expected: Int64 = 1_768_473_004_000
        for text in ["2026-01-15T10:30:04Z", "2026-01-15T10:30:04.000Z", "2026-01-15T10:30:04.123456Z"] {
            XCTAssertEqual(WatchTexts.epochMs(iso8601: text), expected, text)
        }
        var ui = WatchUiState()
        ui.lastUpdatedAtMs = 42
        XCTAssertEqual(WatchTexts.dataTimeMs(ui), 42)
        ui.vehicle = .fromWire(WireValue(native: ["fetchedAt": "2026-01-15T10:30:04.000Z"]))
        XCTAssertEqual(WatchTexts.dataTimeMs(ui), expected)
        ui.vehicle?.fetchedAt = "bozuk"
        XCTAssertEqual(WatchTexts.dataTimeMs(ui), 42)
    }

    func testVehicleDetailsShowOnlyPresentValues() throws {
        let v = try XCTUnwrap(WatchVehicleData.fromWire(WireValue(native: vehicleMap())))
        let details = VehicleDetails(v)
        XCTAssertEqual(details.rows.map(\.title), ["Batarya", "Sürüş", "12 V akü"])
        XCTAssertEqual(details.rows.map(\.value), ["61,2 kWh", "Konfor", "%87"])
        XCTAssertEqual(details.tires.first, .init(pressure: "2,4", temperature: "21°"))
        XCTAssertEqual(details.tires.dropFirst().compactMap(\.pressure), [])
        XCTAssertEqual(details.pressureUnit, "bar")
        XCTAssertNil(details.inside)
        XCTAssertEqual(details.outside, "12°")
        let empty = VehicleDetails(WatchVehicleData())
        XCTAssertTrue(empty.rows.isEmpty && !empty.hasTires)
    }
}

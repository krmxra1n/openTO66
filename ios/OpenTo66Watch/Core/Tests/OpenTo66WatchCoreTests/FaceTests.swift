import XCTest
@testable import OpenTo66WatchCore

/// Kadranın gördüğü veri ve uygulamayla ortak alanı.
final class FaceTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_115_400)

    private func store() -> FaceStore {
        let name = "kadran-testi-\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: name) }
        return FaceStore(defaults: UserDefaults(suiteName: name))
    }

    func testSnapshotShowsOnlyKnownValues() throws {
        var vehicle = WatchVehicleData()
        XCTAssertNil(FaceSnapshot(vehicle, updatedAt: now), "batarya bilinmiyor")
        vehicle.batteryPercent = 130
        vehicle.range = WatchQuantity(value: 294.4, unit: "km")
        vehicle.isCharging = true
        let face = try XCTUnwrap(FaceSnapshot(vehicle, updatedAt: now))
        XCTAssertEqual(face.batteryPercent, 100)
        XCTAssertEqual(face.range, WatchTexts.quantity(vehicle.range))
        XCTAssertTrue(face.showsCharging(at: now.addingTimeInterval(60)))

        // Eski veride "şarjda" denmez.
        let later = now.addingTimeInterval(2 * 60 * 60 + 1)
        XCTAssertTrue(face.isStale(at: later))
        XCTAssertFalse(face.showsCharging(at: later))
    }

    func testFaceIsRedrawnOnlyWhenItWouldLookDifferent() {
        let store = store()
        var face = FaceSnapshot(batteryPercent: 72, range: "294 km", isCharging: false, updatedAt: now)
        XCTAssertNil(store.load())
        XCTAssertFalse(store.save(nil))
        XCTAssertTrue(store.save(face))
        XCTAssertEqual(store.load(), face)
        XCTAssertFalse(store.save(face))

        face.updatedAt = now.addingTimeInterval(60)
        XCTAssertFalse(store.save(face), "yalnızca saati değişti")
        XCTAssertEqual(store.load(), face)
        face.updatedAt = now.addingTimeInterval(20 * 60)
        XCTAssertTrue(store.save(face), "eskime saati ileri gitsin")
        face.batteryPercent = 71
        XCTAssertTrue(store.save(face))
        XCTAssertTrue(store.save(nil), "oturum kapandı")
        XCTAssertNil(store.load())
    }

    func testMissingSharedAreaIsHarmless() {
        let store = FaceStore(defaults: nil)
        store.save(FaceSnapshot(batteryPercent: 1, range: nil, isCharging: false, updatedAt: now))
        XCTAssertNil(store.load())
    }

    func testLinksOpenOnlyKnownPlaces() {
        XCTAssertEqual(FaceLink(FaceLink.key.url), .key)
        XCTAssertEqual(FaceLink(FaceLink.home.url), .home)
        XCTAssertNil(FaceLink(URL(string: "opento66-saat://unlock")!))
        XCTAssertNil(FaceLink(URL(string: "https://key")!))
    }

    func testSharedGroupNameComesFromTheSigner() {
        func profile(_ groups: [String]?) -> Data {
            let list = groups.map { "<key>com.apple.security.application-groups</key><array>"
                + $0.map { "<string>\($0)</string>" }.joined() + "</array>" } ?? ""
            let plist = """
                <?xml version="1.0" encoding="UTF-8"?>
                <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
                <plist version="1.0"><dict><key>Name</key><string>x</string><key>Entitlements</key>
                <dict><key>get-task-allow</key><true/>\(list)</dict></dict></plist>
                """
            // Gerçek profilde plist, imza zarfının ikili baytları arasındadır.
            return Data([0x30, 0x82, 0xff, 0x00]) + Data(plist.utf8) + Data([0x00, 0x31, 0xfe])
        }
        let bridge = "group.dev.opento66.app.ABCDE12345"
        XCTAssertEqual(SharedGroup.groups(inProfile: profile([bridge])), [bridge])
        XCTAssertEqual(SharedGroup.choose(from: [bridge]), bridge)
        XCTAssertEqual(SharedGroup.choose(from: [bridge, SharedGroup.preferred]), SharedGroup.preferred)
        XCTAssertEqual(SharedGroup.choose(from: []), SharedGroup.preferred)
        XCTAssertEqual(SharedGroup.groups(inProfile: profile(nil)), [])
        XCTAssertEqual(SharedGroup.groups(inProfile: Data([1, 2, 3])), [])
    }
}

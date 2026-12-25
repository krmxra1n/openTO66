import XCTest

/// Eşli bir iPhone simülatörü ister; `telefonla.sh` koşturur, olağan testlerde
/// atlanır. Telefonda `test_driver/saat_uyandirma.dart` kuruludur.
final class PhoneLinkTests: XCTestCase {
    private let app = XCUIApplication()
    private var dial: XCUIElement { app.buttons["car-dial"] }

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["OPENTO66_PHONE"] == "1", "Eşli telefon yok")
        continueAfterFailure = false
        app.launch()
    }

    /// Telefon uygulaması bir kez açılınca oturum saate gelir.
    func testSessionArrivesFromPhone() {
        XCTAssertTrue(dial.waitForExistence(timeout: 60), "Oturum telefondan gelmedi")
        let battery = expectation(for: NSPredicate(format: "label CONTAINS '72'"), evaluatedWith: dial)
        XCTAssertEqual(XCTWaiter().wait(for: [battery], timeout: 20), .completed, dial.label)
        shoot("telefon-1-oturum")
    }

    /// Telefon uygulaması kapalıyken saatten klima: istek telefonu uyandırır, komut
    /// gider ve "araç"ın uyguladığı saate döner.
    func testClimateWakesClosedPhone() {
        XCTAssertTrue(dial.waitForExistence(timeout: 30), "Ana ekran açılmadı")
        let turnOn = app.buttons["Klimayı aç"], turnOff = app.buttons["Klimayı kapat"]
        // Açılış canlandırması sürerken yapılan kaydırma boşa gidebilir.
        for _ in 0..<4 where !turnOn.exists && !turnOff.exists {
            sleep(2)
            app.swipeRight()
        }
        shoot("telefon-2-klima")
        XCTAssertTrue(turnOn.exists || turnOff.exists, "Klima sayfası yok: \(labels)")
        let wasOff = turnOn.exists
        (wasOff ? turnOn : turnOff).tap()
        let result = app.staticTexts[wasOff ? "Açık" : "Kapalı"]
        XCTAssertTrue(result.waitForExistence(timeout: 40), "Sonuç gelmedi: \(labels)")
        shoot("telefon-3-sonuc")
    }

    private var labels: String { app.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | ") }

    private func shoot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

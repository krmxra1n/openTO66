import XCTest

/// Uygulamayı saat simülatöründe gerçekten açar, her sayfayı gezer ve dokunuşlara
/// yanıt verdiğini denetler. Örnek oturum `DemoSession` ile gerçek depoya yazılır.
final class ScreensTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
        app.launchEnvironment["OPENTO66_DEMO"] = "1"
        app.launch()
    }

    private var dial: XCUIElement { app.buttons["car-dial"] }

    /// `DemoCar` ile bütün zincir: kendiliğinden bağlan, dokun, sonucu araçtan gör.
    func testCarConnectsByItselfAndEveryKeyWorks() {
        waitForDial("Kilitli", 15)
        shoot("1-ana")
        dial.tap()
        XCTAssertTrue(app.staticTexts["Kilitli"].waitForExistence(timeout: 5), "Anahtar ekranı açılmadı")
        shoot("2-kilitli")

        app.buttons["Kilidi aç"].tap()
        XCTAssertTrue(app.staticTexts["Kilit açık"].waitForExistence(timeout: 6), "Kilit açılmadı")
        shoot("3-kilit-acik")
        app.buttons["Bagajı aç"].tap()
        XCTAssertTrue(app.buttons["Bagajı kapat"].waitForExistence(timeout: 6), "Bagaj açılmadı")

        // Kısa dokunuş motoru çalıştırmaz, 1 saniye basılı tutmak çalıştırır.
        let start = app.buttons["Aracı çalıştır"]
        let sent = app.staticTexts["Çalıştırma isteği iletildi"]
        sleep(2)
        start.tap()
        XCTAssertFalse(sent.waitForExistence(timeout: 3), "Kısa dokunuş motoru çalıştırdı")
        start.press(forDuration: 1.6)
        XCTAssertTrue(sent.waitForExistence(timeout: 5), "Basılı tutmak çalışmadı")
        shoot("4-bagaj-acik")

        app.buttons.element(boundBy: 0).tap()
        waitForDial("Kilit açık", 5)
    }

    /// Kadrandaki "Araç anahtarı" kısayolu düğmeleri doğrudan açar.
    func testFaceShortcutOpensKeys() {
        app.terminate()
        app.launchEnvironment["OPENTO66_URL"] = "opento66-saat://key"
        app.launch()
        XCTAssertTrue(app.buttons["Kilidi aç"].waitForExistence(timeout: 20), "Düğmeler açılmadı")
        XCTAssertTrue(app.staticTexts["Kilitli"].waitForExistence(timeout: 15), "Araca bağlanmadı")
        app.buttons["Kilidi aç"].tap()
        XCTAssertTrue(app.staticTexts["Kilit açık"].waitForExistence(timeout: 6), "Kilit açılmadı")
        shoot("9-kadrandan")
    }

    /// Başka uygulamaya geçip dönünce oturum sürer veya yeniden kurulur.
    func testReturnsFromBackgroundReady() {
        waitForDial("Kilitli", 15)
        let settings = XCUIApplication(bundleIdentifier: "com.apple.NanoSettings")
        settings.launch()
        XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 10))
        sleep(4)
        app.activate()
        waitForDial("Kilitli", 6)
    }

    private func waitForDial(_ text: String, _ seconds: TimeInterval) {
        XCTAssertTrue(dial.waitForExistence(timeout: 20), "Ana ekran açılmadı")
        let shown = expectation(for: NSPredicate(format: "label CONTAINS %@", text), evaluatedWith: dial)
        XCTAssertEqual(XCTWaiter().wait(for: [shown], timeout: seconds), .completed, "Beklenen: \(text), görünen: \(dial.label)")
    }

    func testEveryPageOpens() {
        XCTAssertTrue(dial.waitForExistence(timeout: 20), "Ana ekran açılmadı")
        app.swipeUp()
        XCTAssertTrue(app.staticTexts["Kilometre"].waitForExistence(timeout: 5), "Ayrıntılar yok")
        shoot("5-ayrintilar")
        app.swipeUp()
        shoot("6-ayarlar")
        app.swipeDown()
        app.swipeDown()

        app.swipeLeft()
        XCTAssertTrue(app.staticTexts["bar"].waitForExistence(timeout: 5), "Lastikler açılmadı")
        shoot("7-lastikler")
        app.swipeRight()
        XCTAssertTrue(dial.waitForExistence(timeout: 5))
        app.swipeRight()
        let plus = app.buttons["Artır"]
        XCTAssertTrue(plus.waitForExistence(timeout: 5), "Klima açılmadı")
        XCTAssertTrue(app.staticTexts["21"].exists)
        plus.tap()
        XCTAssertTrue(app.staticTexts["22"].waitForExistence(timeout: 3), "Derece değişmedi")
        XCUIDevice.shared.rotateDigitalCrown(delta: 0.5, velocity: .slow)
        shoot("8-klima")
        app.swipeLeft()
        XCTAssertTrue(dial.waitForExistence(timeout: 5), "Ana ekrana dönülemedi")
    }

    private func shoot(_ name: String) {
        // Geçiş canlandırması bitsin.
        Thread.sleep(forTimeInterval: 1.2)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

import UIKit
import XCTest
@testable import OpenTo66Watch
import OpenTo66WatchCore

final class IconTests: XCTestCase {
    /// Eksik simge saatte sessizce boş çizilir.
    func testEverySymbolAndCarPictureExistsOnTheWatch() {
        for icon in Icon.allCases { XCTAssertNotNil(UIImage(systemName: icon.rawValue), icon.rawValue) }
        for look in CarArt.known { XCTAssertNotNil(UIImage(named: look), look) }
    }
}

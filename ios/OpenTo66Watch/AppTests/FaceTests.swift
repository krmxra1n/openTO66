import SwiftUI
import OpenTo66WatchCore
import WidgetKit
import XCTest

/// Kadran görünümlerini gerçek boylarında resme çizer; kesilen ya da boş kalan
/// yer olup olmadığına `saat-ekranlari` çıktısında bakılır.
final class FaceTests: XCTestCase {
    func testAppAndFaceShareTheSameArea() {
        let store = FaceStore()
        let old = store.load()
        defer { store.save(old) }
        let face = FaceSnapshot(batteryPercent: 64, range: "250 km", isCharging: true, updatedAt: Date())
        store.save(face)
        XCTAssertEqual(FaceStore().load()?.batteryPercent, 64)
    }

    @MainActor func testEveryFaceIsDrawn() throws {
        let now = Date()
        func entry(_ percent: Int, _ range: String?, charging: Bool = false, hoursOld: Double = 0) -> FaceEntry {
            FaceEntry(date: now, snapshot: FaceSnapshot(
                batteryPercent: percent, range: range, isCharging: charging,
                updatedAt: now.addingTimeInterval(-hoursOld * 3_600)
            ))
        }
        let entries = [
            entry(72, "294 km"), entry(100, "412 km", charging: true), entry(8, "31 km"),
            entry(58, "237 km", hoursOld: 5), FaceEntry(date: now, snapshot: nil),
        ]
        let sheet = VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ForEach(entries.indices, id: \.self) { i in
                    BatteryCircularFace(entry: entries[i]).frame(width: 48, height: 48)
                }
                KeyCircularFace(entry: entries[0]).frame(width: 48, height: 48).clipShape(Circle())
            }
            HStack(spacing: 6) {
                ForEach(entries.indices, id: \.self) { i in
                    BatteryCornerFace(entry: entries[i]).frame(width: 36, height: 36)
                }
                KeyCornerFace(entry: entries[0]).frame(width: 36, height: 36).clipShape(Circle())
            }
            ForEach(entries.indices, id: \.self) { i in
                BatteryRectangularFace(entry: entries[i]).frame(width: 178, height: 62)
            }
            ForEach(entries.indices, id: \.self) { i in BatteryInlineFace(entry: entries[i]) }
        }
        .padding(8)
        .background(.black)
        .environment(\.colorScheme, .dark)

        let renderer = ImageRenderer(content: sheet)
        renderer.scale = 3
        let attachment = XCTAttachment(image: try XCTUnwrap(renderer.uiImage))
        attachment.name = "10-kadran"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

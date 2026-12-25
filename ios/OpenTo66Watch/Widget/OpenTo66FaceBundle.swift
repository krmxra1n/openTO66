import SwiftUI
import WidgetKit

/// Saat kadranı kısayolları (docs/WIDGETLAR.md, "Saat kadranı").
@main
struct OpenTo66FaceBundle: WidgetBundle {
    var body: some Widget {
        BatteryFace()
        KeyFace()
    }
}

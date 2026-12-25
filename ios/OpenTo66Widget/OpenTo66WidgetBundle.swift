// Widget uzantısının giriş noktası.

import SwiftUI
import WidgetKit

@main
struct OpenTo66WidgetBundle: WidgetBundle {
    var body: some Widget {
        OpenTo66Widget()
        OpenTo66BatteryWidget()
        OpenTo66ChargeWidget()
        OpenTo66ClimateWidget()
        OpenTo66TiresWidget()
        OpenTo66ShortcutsWidget()
    }
}

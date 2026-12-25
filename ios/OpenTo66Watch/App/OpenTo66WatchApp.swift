import SwiftUI

@main
struct OpenTo66WatchApp: App {
    @StateObject private var runtime = WatchRuntime()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            HomeView().environmentObject(runtime)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in runtime.sceneChanged(to: phase) }
        // Araç arka planda bildirim yollayınca el sıkışmanın bitmesi için süre verir.
        .backgroundTask(.bluetoothAlert) { await runtime.settleCar() }
        // Telefon yeni veri yollayınca kadrandaki pil yüzdesi güncellenir.
        .backgroundTask(.watchConnectivity) { await runtime.receivePhoneData() }
    }
}

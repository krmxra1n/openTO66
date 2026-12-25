import SwiftUI
import OpenTo66WatchCore

/// Ortada araç; sağa kaydırınca klima, sola kaydırınca lastikler, aşağıda ayrıntılar.
struct HomeView: View {
    private enum Page { case climate, car, tires }

    @EnvironmentObject private var runtime: WatchRuntime
    @State private var page = Page.car

    var body: some View {
        Group { content }
            .onOpenURL { runtime.open($0) }
            .onChange(of: runtime.showsKeys) { _, shown in if shown { page = .car } }
    }

    @ViewBuilder private var content: some View {
        if runtime.watch.hasSession {
            // Sayfalar sabit kalmalı: seçili sayfanın önüne sonradan sayfa eklenince
            // watchOS 11 bütün görünümü siyah bırakıyor.
            TabView(selection: $page) {
                ClimatePage(isShown: page == .climate).tag(Page.climate)
                CarPage().tag(Page.car)
                TiresPage().tag(Page.tires)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
        } else {
            SetupDial().padding(.horizontal, 9).padding(.bottom, 14)
        }
    }
}

private struct TiresPage: View {
    @EnvironmentObject private var runtime: WatchRuntime

    var body: some View {
        NavigationStack {
            TiresPanel(details: VehicleDetails(runtime.watch.vehicle ?? WatchVehicleData()))
                .navigationTitle("Lastikler")
        }
    }
}

private struct CarPage: View {
    @EnvironmentObject private var runtime: WatchRuntime
    @State private var confirmsDeletion = false

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                ScrollView {
                    VStack(spacing: 5) {
                        firstScreen.frame(height: proxy.size.height)
                        details
                    }
                    .padding(.horizontal, 3)
                }
            }
            .ignoresSafeArea(edges: .bottom)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { refreshButton }
            }
        }
        .sheet(isPresented: $runtime.showsKeys, onDismiss: runtime.cancelUnsentCommand) { KeyScreen() }
    }

    private var firstScreen: some View {
        VStack(spacing: 3) {
            Button { runtime.showsKeys = true } label: {
                CarDial(
                    battery: runtime.watch.vehicle?.batteryPercent,
                    range: WatchTexts.quantity(runtime.watch.vehicle?.range),
                    isCharging: isCharging, headline: headline,
                    car: Image(CarArt.name(runtime.watch.vehicle?.look))
                )
                .contentShape(Circle())
            }
            .buttonStyle(PressableStyle())
            .accessibilityHint("Araç anahtarını açar")
            .accessibilityIdentifier("car-dial")
            footer.frame(height: 16)
        }
        .padding(.horizontal, 6)
        .padding(.bottom, 5)
    }

    private var isCharging: Bool { runtime.watch.vehicle?.isCharging == true }

    private var headline: WatchTexts.Headline {
        WatchTexts.headline(
            runtime.phase, status: runtime.carStatus, isCharging: isCharging,
            model: CarArt.model(runtime.watch.vehicle?.look)
        )
    }

    private var footer: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            Text(runtime.refreshFailure ?? WatchTexts.updatedAgo(
                WatchTexts.dataTimeMs(runtime.watch), nowMs: Int64(context.date.timeIntervalSince1970 * 1_000)
            ) ?? " ")
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(runtime.refreshFailure == nil ? Theme.secondary : Theme.orange)
            .lineLimit(1)
        }
    }

    private var refreshButton: some View {
        Button { runtime.refresh() } label: {
            if runtime.watch.refreshing {
                ProgressView()
            } else {
                Image(icon: .refresh)
            }
        }
        .disabled(runtime.watch.refreshing)
        .accessibilityLabel("Yenile")
    }

    @ViewBuilder private var details: some View {
        if let vehicle = runtime.watch.vehicle {
            ForEach(VehicleDetails(vehicle).rows) { InfoRow($0.title, $0.value) }
        }
        InfoRow("Telefon", isPhoneNear ? "Bağlı" : "Uzakta", color: isPhoneNear ? Theme.green : Theme.secondary)
        InfoRow("Anahtar", hasKey ? "Hazır" : "Bekleniyor", color: hasKey ? Theme.green : Theme.orange)
        if let end = WatchTexts.day(runtime.watch.certificateExpiresAtMs) { InfoRow("Anahtar bitişi", end) }
        InfoRow(title: "Yakınken bağlan") {
            Toggle("Yakınken bağlan", isOn: $runtime.staysConnected).labelsHidden().tint(Theme.green)
        }
        Button { confirmsDeletion = true } label: {
            InfoRow(title: "Verileri sil", titleColor: Theme.red) { EmptyView() }
        }
        .buttonStyle(PressableStyle())
        .confirmationDialog("Saatteki veriler silinsin mi?", isPresented: $confirmsDeletion) {
            Button("Sil", role: .destructive) { runtime.deleteWatchData() }
        }
        .padding(.bottom, 12)
    }

    private var isPhoneNear: Bool { runtime.watch.link == .connected }
    private var hasKey: Bool { runtime.watch.certificateStatus == .available }
}

/// Halkaya dokununca açılan araç anahtarı.
private struct KeyScreen: View {
    @EnvironmentObject private var runtime: WatchRuntime

    var body: some View {
        Group {
            if let obstacle = runtime.keyObstacle {
                KeyNotice(
                    icon: obstacle.icon, text: obstacle.text, detail: obstacle.detail,
                    actionTitle: obstacle.retry?.title, action: { obstacle.retry.map(runtime.retry) }
                )
            } else {
                KeyPad(
                    headline: headline, isLocked: status?.isLocked, isTrunkOpen: status?.isTrunkOpen ?? false,
                    running: runtime.running, done: runtime.done, onCommand: runtime.send
                )
            }
        }
        .padding(.horizontal, 3)
        .padding(.bottom, 4)
        .ignoresSafeArea(edges: .bottom)
    }

    /// Bağlantı yokken eski kilit durumu renklendirilmez.
    private var status: CarStatus? { runtime.phase == .ready ? runtime.carStatus : nil }

    private var headline: WatchTexts.Headline {
        runtime.commandMessage.map { WatchTexts.Headline($0, .plain) }
            ?? WatchTexts.keyHeadline(runtime.phase, status: runtime.carStatus)
    }
}

/// Hedef derece dijital taçla veya düğmelerle ayarlanır. Klima açıkken yeni
/// derece, ayar durunca tek istekle gider (telefondaki gibi).
private struct ClimatePage: View {
    @EnvironmentObject private var runtime: WatchRuntime
    let isShown: Bool
    @State private var target = 21.0
    @State private var edits = 0
    @FocusState private var hasCrown: Bool

    private var climate: WatchClimate? { runtime.watch.climate }
    private var degrees: Int { Int(target.rounded()) }
    private var details: VehicleDetails? { runtime.watch.vehicle.map(VehicleDetails.init) }

    var body: some View {
        NavigationStack {
            ClimatePanel(
                climate: climate, hasFailed: runtime.watch.climateFailed,
                inside: details?.inside, outside: details?.outside, target: degrees,
                onTarget: { edit(Double($0)) },
                onPower: { runtime.setClimate(on: climate?.isOn != true, targetC: degrees) }
            )
            .focusable()
            .focused($hasCrown)
            .digitalCrownRotation(
                Binding(get: { target }, set: edit),
                from: Double(WatchClimate.targets.lowerBound), through: Double(WatchClimate.targets.upperBound),
                by: 1, sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true
            )
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle("Klima")
        }
        .onChange(of: climate?.targetC, initial: true) { _, reported in
            if let reported { target = Double(reported) }
        }
        .onChange(of: isShown, initial: true) { _, shown in
            hasCrown = shown
            if shown { runtime.climateShown() }
        }
        .task(id: edits) {
            guard edits > 0, climate?.isOn == true else { return }
            try? await Task.sleep(for: .milliseconds(1_200))
            guard !Task.isCancelled, degrees != climate?.targetC else { return }
            runtime.setClimate(on: true, targetC: degrees)
        }
    }

    private func edit(_ value: Double) {
        let bounded = min(Double(WatchClimate.targets.upperBound), max(Double(WatchClimate.targets.lowerBound), value))
        guard bounded != target else { return }
        target = bounded
        edits += 1
    }
}

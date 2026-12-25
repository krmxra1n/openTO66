import SwiftUI
import OpenTo66WatchCore
import WatchKit
import WidgetKit

/// Uygulamanın tek bağımlılık grafiği ve ekranın gözlemlediği durum.
/// Token, sertifika ve anahtar değerleri buraya hiç gelmez.
@MainActor
final class WatchRuntime: ObservableObject {
    struct KeyObstacle: Equatable {
        /// `nil` ise telefon çizilir.
        var icon: Icon?
        let text: String
        var detail: String?
        var retry: Retry?

        enum Retry: Equatable {
            case certificate, connection

            var title: String { self == .certificate ? "Yeniden iste" : "Yeniden dene" }
        }
    }

    @Published private(set) var watch: WatchUiState
    @Published private(set) var phase = CarLinkPhase.off
    @Published private(set) var carStatus: CarStatus?
    /// Sonucu beklenen ve az önce tamamlanan komut.
    @Published private(set) var running: CarCommand?
    @Published private(set) var done: CarCommand?
    @Published private(set) var commandMessage: String?
    @Published private(set) var refreshFailure: String?
    /// Anahtar düğmeleri açık mı?
    @Published var showsKeys = false
    /// Uygulama kapalıyken de araç yakınında bağlansın mı?
    @Published var staysConnected: Bool {
        didSet {
            UserDefaults.standard.set(!staysConnected, forKey: Self.staysOffKey)
            carLink.setStaysConnected(staysConnected)
        }
    }

    @Published private var bluetooth = BluetoothAvailability.unknown

    private static let staysOffKey = "background-link-off.v1"
    /// Bundan eski araç verisi uygulama açılınca kendiliğinden yenilenir.
    private static let staleDataMs: Int64 = 60_000

    private let link = WatchConnectivityLink()
    private let keys = SecureEnclaveKeyStore()
    private let blobs = KeychainBlobStore()
    private let transport = CoreBluetoothTransport()
    private let controller: WatchController
    private let car: SmartAccessController
    private let carLink: CarLink
    private let face = FaceStore()

    private var started = false
    private var wantsKeys = false
    private var isActive = false
    private var commandTask: Task<Void, Never>?
    private var messageTask: Task<Void, Never>?
    private var climateFollowUp: Task<Void, Never>?
    private var isManualRefresh = false
    private var lastRefreshMs: Int64 = 0

    init() {
        let controller = WatchController(link: link, keys: keys, store: WatchStateStore(blobs: blobs))
        self.controller = controller
        var radio: any BleTransport = transport
        #if DEBUG
        if DemoSession.isOn { radio = DemoCar() }
        #endif
        car = SmartAccessController(
            transport: radio,
            signer: keys,
            certificateProvider: { await controller.activeCertificate() },
            bluetoothProvider: { await controller.carBluetooth() },
            samPublicKeyProvider: { await controller.samPublicKeyForBle() },
            onSamPublicKeyLearned: { key in Task { await controller.recordSamPublicKey(key) } }
        )
        carLink = CarLink(
            car: car,
            loadCar: { await controller.rememberedCar() },
            saveCar: { await controller.rememberCar($0) },
            reportCertificate: { await controller.reportCertificate(worked: $0) }
        )
        watch = controller.state.value
        staysConnected = !UserDefaults.standard.bool(forKey: Self.staysOffKey)
    }

    // MARK: - Yaşam döngüsü

    func sceneChanged(to phase: ScenePhase) {
        start()
        switch phase {
        case .active:
            isActive = true
            link.setInBackground(false)
            carLink.setForeground(true)
            Task { try? await link.refreshConnection() }
            refreshIfStale()
        case .background:
            isActive = false
            link.setInBackground(true)
            carLink.setForeground(false)
            holdUntilCarSettles()
        default:
            // Bilek indiğinde uygulama ekranda kalır; bağlantı ve bekleyen komut sürer.
            break
        }
    }

    private func start() {
        // Birim testi ana uygulaması radyo ve Keychain açmaz.
        guard !started, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        started = true
        observe(carLink.phase) { $0.phase = $1 }
        observe(car.status) { runtime, verified in
            // Araç saniyede bir durum yollar; ekran yalnızca içerik değişince çizilir.
            if runtime.carStatus != verified?.status { runtime.carStatus = verified?.status }
        }
        observe(car.state) { runtime, state in
            // Arka planda bağlantı kurulunca el sıkışma, kopunca yeni bekleme isteği
            // sistem uygulamayı yeniden uyutmadan bitsin.
            if !runtime.isActive, state == .discovering || state == .disconnected {
                runtime.holdUntilCarSettles()
            }
        }
        observe(transport.availability) { runtime, value in
            #if DEBUG
            // Simülatörde Bluetooth yok; örnek oturumda araç yerine `DemoCar` konuşur.
            let value = DemoSession.isOn ? .ready : value
            #endif
            runtime.bluetooth = value
            runtime.updateCarPermission()
        }
        observe(controller.state) { $0.watchChanged(to: $1) }
        carLink.setStaysConnected(staysConnected)
        transport.prepare()
        Task {
            #if DEBUG
            if DemoSession.isOn { await DemoSession.seed(blobs, keys) }
            if let url = DemoSession.openedURL { open(url) }
            #endif
            await wipeLeftoversOfPreviousInstall()
            await controller.start()
            await carLink.start()
        }
    }

    /// Sistem uygulamayı Bluetooth için uyandırdığında süren işi bitirir.
    func settleCar() async { await carLink.settle() }

    /// Telefon, saat uygulaması kapalıyken yeni veri yolladı: kadran güncellensin.
    func receivePhoneData() async {
        start()
        await link.finishReceiving()
        // Veri denetleyiciden geçip `watchChanged` ile kadrana yazılır.
        try? await Task.sleep(for: .milliseconds(500))
    }

    // MARK: - Kadran

    /// Kadran kısayoluna dokunuldu.
    func open(_ url: URL) {
        guard FaceLink(url) == .key else { return }
        wantsKeys = true
        showKeysIfWanted()
    }

    /// Kapalı uygulama kadrandan açılınca oturum az sonra okunur; düğmeler ancak
    /// ana ekran kurulduktan sonra gösterilir.
    private func showKeysIfWanted() {
        guard wantsKeys, watch.hasSession else { return }
        wantsKeys = false
        Task { showsKeys = true }
    }

    private func updateFace(hadSession: Bool) {
        let changed: Bool
        if watch.hasSession {
            guard let vehicle = watch.vehicle, let updatedAtMs = WatchTexts.dataTimeMs(watch) else { return }
            changed = face.save(FaceSnapshot(
                vehicle, updatedAt: Date(timeIntervalSince1970: Double(updatedAtMs) / 1_000)
            ))
        } else {
            // Açılışta oturum henüz okunmamıştır; yalnızca çıkışta silinir.
            guard hadSession else { return }
            changed = face.save(nil)
        }
        if changed { WidgetCenter.shared.reloadTimelines(ofKind: FaceKind.battery) }
    }

    private func holdUntilCarSettles() {
        BackgroundTime.hold("Araç bağlantısı") { [carLink] in await carLink.settle() }
    }

    private func watchChanged(to next: WatchUiState) {
        let previous = watch
        watch = next
        updateCarPermission()
        updateFace(hadSession: previous.hasSession)
        showKeysIfWanted()
        if previous.hasSession, !next.hasSession {
            // Oturum silinince bellekteki SAM pini de unutulur.
            Task { [car] in await car.forgetCar() }
        }
        if previous.link != .connected, next.link == .connected { refreshIfStale() }
        if next.noticeId != previous.noticeId, isManualRefresh {
            isManualRefresh = false
            if next.notice == .sendFailed || next.notice == .phoneNotResponding { showRefreshFailure() }
        }
    }

    private func updateCarPermission() {
        carLink.setAllowed(
            watch.hasSession && watch.hasCarBluetooth && watch.certificateStatus == .available
                && (bluetooth == .ready || bluetooth == .unknown)
        )
    }

    // MARK: - Araç anahtarı

    /// Anahtar neden kullanılamıyor? Hazırsa `nil`.
    var keyObstacle: KeyObstacle? {
        switch bluetooth {
        case .unauthorized:
            return KeyObstacle(icon: .permission, text: "Bluetooth izni kapalı", detail: "Ayarlar › Gizlilik › Bluetooth")
        case .poweredOff:
            return KeyObstacle(icon: .warning, text: "Bluetooth kapalı")
        case .unsupported:
            return KeyObstacle(icon: .warning, text: "Bu saatte Bluetooth yok")
        case .unknown, .ready:
            if let text = WatchTexts.keyObstacle(watch) {
                let canRequest = watch.hasSession && watch.certificateStatus == .failed
                return KeyObstacle(text: text, retry: canRequest ? .certificate : nil)
            }
            guard phase == .unpaired else { return nil }
            return KeyObstacle(
                icon: .warning, text: "Eşleşme silinmiş",
                detail: "Saatte Ayarlar › Bluetooth’tan aracı unut, sonra yeniden dene.",
                retry: .connection
            )
        }
    }

    /// Dokunuş onaydır: komut hemen (bağlantı kuruluyorsa kurulunca) bir kez gider.
    func send(_ command: CarCommand) {
        guard running == nil else { return }
        running = command
        done = nil
        show(nil)
        WKInterfaceDevice.current().play(.click)
        commandTask = Task {
            do {
                let outcome = try await carLink.send(command)
                let result = WatchTexts.commandResult(outcome, command)
                running = nil
                if outcome == .confirmed || command == .carStart { showDone(command) }
                show(result)
                WKInterfaceDevice.current().play(result == nil || command == .carStart ? .success : .failure)
            } catch is CancellationError {
                running = nil
            } catch {
                running = nil
                show(WatchTexts.commandFailure(error))
                WKInterfaceDevice.current().play(.failure)
            }
        }
    }

    /// Anahtar ekranı kapanınca araca henüz yazılmamış komuttan vazgeçilir.
    func cancelUnsentCommand() {
        commandTask?.cancel()
        show(nil)
    }

    func retry(_ what: KeyObstacle.Retry) {
        Task {
            switch what {
            case .certificate: await controller.retryCertificate()
            case .connection: await carLink.retry()
            }
        }
    }

    private func showDone(_ command: CarCommand) {
        done = command
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            if done == command { done = nil }
        }
    }

    private func show(_ message: String?) {
        messageTask?.cancel()
        commandMessage = message
        guard message != nil else { return }
        messageTask = Task {
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { commandMessage = nil }
        }
    }

    // MARK: - Telefon verisi

    func refresh() {
        isManualRefresh = true
        refreshFailure = nil
        requestRefresh()
    }

    private func refreshIfStale() {
        let now = systemMillis()
        guard isActive, watch.hasSession, watch.link == .connected, !watch.refreshing,
              now - (WatchTexts.dataTimeMs(watch) ?? 0) > Self.staleDataMs,
              now - lastRefreshMs > Self.staleDataMs
        else { return }
        requestRefresh()
    }

    private func requestRefresh() {
        lastRefreshMs = systemMillis()
        Task { await controller.requestRefresh() }
    }

    private func showRefreshFailure() {
        refreshFailure = "iPhone’a ulaşılamadı"
        Task {
            try? await Task.sleep(for: .seconds(4))
            refreshFailure = nil
        }
    }

    /// Yerel veri, telefon aynı türde yanıt verince silinir.
    func deleteWatchData() { Task { await controller.requestDeleteCarData() } }

    // MARK: - Klima

    func setClimate(on: Bool, targetC: Int) {
        WKInterfaceDevice.current().play(.click)
        Task { await controller.requestClimate(on: on, targetC: targetC) }
        followClimate()
    }

    /// Sayfa açıldığında araç durumu bilinmiyorsa telefondan istenir.
    func climateShown() {
        if watch.climate?.isOn == nil { requestRefresh() }
    }

    /// Araç klimayı bir iki dakikada uygulayabilir. Telefon uygulaması arkada
    /// uyuyorsa kendisi haber veremez; saat açıkken durumu birkaç kez okur.
    private func followClimate() {
        climateFollowUp?.cancel()
        climateFollowUp = Task {
            for seconds in [10, 20, 30, 45] {
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled, isActive, watch.climate?.isPending == true else { return }
                requestRefresh()
            }
        }
    }

    // MARK: - İç işler

    private func observe<Value>(
        _ box: StateBox<Value>, _ apply: @escaping @MainActor (WatchRuntime, Value) -> Void
    ) {
        let values = box.stream()
        Task { [weak self] in
            for await value in values {
                guard let self else { return }
                apply(self, value)
            }
        }
    }

    /// Keychain uygulama silinince temizlenmez; Android Keystore temizlenir.
    /// Aynı davranış için yeni kurulumun ilk açılışında eski veri silinir.
    private func wipeLeftoversOfPreviousInstall() async {
        let marker = "installed.v1"
        guard !UserDefaults.standard.bool(forKey: marker) else { return }
        do {
            try await blobs.clear()
            try await keys.deleteKey()
            UserDefaults.standard.set(true, forKey: marker)
        } catch {
            // Silinemediyse işaret konmaz; sonraki açılışta yeniden denenir.
        }
    }
}

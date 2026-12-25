import Foundation

/// Saat tarafındaki oturum çekirdeği.
///
/// - P-256 public key'i yalnızca oturum varken telefona ilan eder ve gelen
///   247 baytlık sertifikayı güvenli depoya alır,
/// - `initialContext` / `signOutContext` / `jwt` / `deleteCarData` uygular,
/// - `refreshDeviceInfo` / `jwt` / `deleteCarData` / `climate` isteklerini
///   gönderir; 7–10 arası bilinmeyen aksiyonları araç komutuna çevirmez.
///
/// BLE bağlantısı, araç imzası veya UI içermez.
public actor WatchController {
    public nonisolated let state: StateBox<WatchUiState>

    private let link: any WatchLink
    private let keys: any WatchKeyStore
    private let store: WatchStateStore
    private let clock: MillisClock
    private let refreshTimeoutMs: Int
    private let certificateTimeoutMs: Int
    private let climateTimeoutMs: Int
    private let mutex = AsyncMutex()

    private var started = false
    private var stopped = false
    private var tasks: [Task<Void, Never>] = []
    private var refreshTimeout: Task<Void, Never>?
    private var certificateTimeout: Task<Void, Never>?

    private var data = PersistedWatchState()
    private var publicKeyHex: String?
    private var certificateStatus: WatchCertificateStatus = .none
    /// Araca en son verilen sertifika; `reportCertificate` onun içindir.
    private var handedOutCertificate: String?
    private var lastUpdatedAtMs: Int64?
    private var refreshing = false
    /// Telefon yanıtlayana kadar ekranda gösterilen istek.
    private var climateRequest: WatchClimate?
    private var climateFailed = false
    private var climateTimeout: Task<Void, Never>?
    private var hasReportedKey = false

    public init(
        link: any WatchLink,
        keys: any WatchKeyStore,
        store: WatchStateStore,
        clock: @escaping MillisClock = systemMillis,
        // Kapalı telefon uygulaması bu istekle açılır; oturumu yükleyip yanıt
        // vermesi açık olana göre daha uzun sürer.
        refreshTimeoutMs: Int = 25_000,
        certificateTimeoutMs: Int = 120_000,
        climateTimeoutMs: Int = 30_000
    ) {
        self.link = link
        self.keys = keys
        self.store = store
        self.clock = clock
        self.refreshTimeoutMs = refreshTimeoutMs
        self.certificateTimeoutMs = certificateTimeoutMs
        self.climateTimeoutMs = climateTimeoutMs
        var initial = WatchUiState()
        initial.link = link.connection.value
        state = StateBox(initial)
    }

    // MARK: - Yaşam döngüsü

    public func start() {
        guard !started, !stopped else { return }
        started = true
        tasks.append(Task { await self.run() })
    }

    public func stop() async {
        guard !stopped else { return }
        started = false
        stopped = true
        refreshTimeout?.cancel()
        certificateTimeout?.cancel()
        climateTimeout?.cancel()
        for task in tasks { task.cancel() }
        tasks.removeAll()
        await link.stop()
    }

    private func run() async {
        await locked { await self.loadInitialState() }
        guard started else { return }

        let connections = link.connection.stream()
        let messages = link.messages
        let contexts = link.applicationContext.stream()
        tasks.append(Task {
            for await status in connections { await self.onConnection(status) }
        })
        tasks.append(Task {
            for await message in messages { await self.onIncoming(message) }
        })
        tasks.append(Task {
            for await context in contexts {
                if let context { await self.onIncoming(context) }
            }
        })

        do {
            try await link.start()
            try await link.refreshConnection()
        } catch {
            guard started else { return }
            await locked { self.publish(notice: .sendFailed, link: .disconnected) }
        }
    }

    // MARK: - İstekler (saat → telefon)

    /// Telefondan güncel araç bağlamını ister (`refreshDeviceInfo`).
    public func requestRefresh() async {
        guard started else { return }
        await sendRefreshRequest()
    }

    /// Mesajın ulaşıp ulaşmadığı 1,5 saniyeye kadar anlaşılamaz. Bu sürede kilit
    /// tutulmaz: araca bağlanmak sertifikayı aynı kilitle okur ve beklememelidir.
    private func sendRefreshRequest() async {
        let request: WireMessage? = await locked {
            guard self.data.hasSession, !self.refreshing else { return nil }
            self.refreshing = true
            self.publish()
            return WireMessage(type: .refreshDeviceInfo, keyInfo: self.keyInfo)
        }
        guard let request else { return }
        let isSent = await send(request)
        await locked {
            guard isSent else {
                self.refreshing = false
                self.publish(notice: .sendFailed)
                return
            }
            self.hasReportedKey = true
            // Yanıt bu arada gelmiş olabilir.
            guard self.refreshing else { return }
            self.refreshTimeout?.cancel()
            self.refreshTimeout = self.after(self.refreshTimeoutMs) { await self.expireRefresh() }
        }
    }

    /// Telefon saatteki anahtarı unutmuş veya hiç öğrenmemiş olabilir: veri
    /// taze olsa da her açılışta bir kez bildirilir.
    private func reportKeyIfNeeded() async {
        let isNeeded = await locked {
            self.started && !self.hasReportedKey && self.certificateStatus == .available
        }
        if isNeeded { await sendRefreshRequest() }
    }

    private func expireRefresh() async {
        await locked {
            guard self.refreshing, !Task.isCancelled else { return }
            self.refreshing = false
            self.publish(notice: .phoneNotResponding)
        }
    }

    /// Yanıt kaybolduysa kullanıcı yeniden isteyebilsin diye istek düşürülür.
    /// Geç gelen geçerli sertifika yine kabul edilir.
    private func expireCertificateRequest() async {
        await locked {
            guard self.certificateStatus == .requesting, !Task.isCancelled else { return }
            self.certificateStatus = .failed
            self.publish(notice: .phoneNotResponding)
        }
    }

    private func after(_ milliseconds: Int, _ action: @escaping @Sendable () async -> Void) -> Task<Void, Never> {
        Task {
            try? await Task.sleep(nanoseconds: UInt64(max(0, milliseconds)) * 1_000_000)
            if !Task.isCancelled { await action() }
        }
    }

    /// Telefondan güncel JWT ister; yanıt `jwt` mesajıyla gelir.
    public func requestJwt() async { await sendSessionRequest(.jwt) }

    /// Araç verisinin silinmesini ister. Yerel veri ancak telefon aynı türde
    /// yanıt verince temizlenir.
    public func requestDeleteCarData() async { await sendSessionRequest(.deleteCarData) }

    private func sendSessionRequest(_ type: WatchMessageType) async {
        guard started else { return }
        await locked {
            guard self.data.hasSession else { return }
            if await !self.send(WireMessage(type: type)) { self.publish(notice: .sendFailed) }
        }
    }

    /// Klima isteğini telefona iletir; telefon komutu buluta bir kez gönderir ve
    /// durumu geri yollar. Saat isteği tekrarlamaz.
    public func requestClimate(on: Bool, targetC: Int) async {
        guard started else { return }
        await locked {
            guard self.data.hasSession else { return }
            let wanted = WatchClimate(isOn: on, targetC: targetC, isPending: true)
            self.climateRequest = wanted
            self.climateFailed = false
            self.publish()
            let request = WatchClimate.request(on: on, targetC: wanted.targetC)
            guard await self.send(WireMessage(type: .climate, climate: request)) else {
                self.climateRequest = nil
                self.climateFailed = true
                self.publish()
                return
            }
            self.climateTimeout?.cancel()
            self.climateTimeout = self.after(self.climateTimeoutMs) { await self.expireClimateRequest() }
        }
    }

    private func expireClimateRequest() async {
        await locked {
            guard self.climateRequest != nil, !Task.isCancelled else { return }
            self.climateRequest = nil
            self.climateFailed = true
            self.publish()
        }
    }

    /// Eksik/başarısız sertifikayı yeniden ister. Var olan sertifika silinmez.
    public func retryCertificate() async {
        guard started else { return }
        await locked {
            guard self.data.hasSession, self.publicKeyHex != nil,
                  self.certificateStatus != .requesting, self.certificateStatus != .available
            else { return }
            guard self.link.connection.value == .connected else {
                self.publish(notice: .sendFailed)
                return
            }
            await self.sendPublicKey()
        }
    }

    // MARK: - BLE denetleyicisinin okudukları

    /// Saat anahtarıyla eşleşen etkin sertifika; oturum veya eşleşme yoksa nil.
    public func activeCertificate() async -> Bytes? {
        await locked {
            guard self.data.hasSession, let key = self.publicKeyHex,
                  let cert = WatchWireValidation.decodeCertificateBase64(self.data.certificateBase64),
                  EcdsaP256.certificateMatchesPublicKey(cert, publicKeyHex: key)
            else { return nil }
            self.handedOutCertificate = self.data.certificateBase64
            return cert
        }
    }

    /// Araç bağlantısının sonucu. Yenilenen sertifika çalıştıysa yedeği atılır,
    /// çalışmadıysa yedeğe dönülür. Yenileme yoksa etkisizdir.
    public func reportCertificate(worked: Bool) async {
        await locked {
            // Yenisi, eskisiyle süren bir bağlantı sırasında gelmiş olabilir.
            guard let previous = self.data.previousCertificateBase64,
                  let current = self.data.certificateBase64, current == self.handedOutCertificate
            else { return }
            if !worked, self.isExpired(previous) { return }
            self.data.previousCertificateBase64 = nil
            if !worked {
                self.data.certificateBase64 = previous
                self.data.rejectedCertificateBase64 = current
            }
            _ = await self.persist()
        }
    }

    /// Önceki bağlantıda pinlenen araç SAM public key'i; yoksa nil.
    public func samPublicKeyForBle() async -> Bytes? {
        await locked {
            guard let hex = self.data.samPublicKeyHex, let key = Hex.decode(hex),
                  EcdsaP256.isValidPublicKey(key)
            else { return nil }
            return key
        }
    }

    /// İlk kullanımda öğrenilen araç SAM public key'ini şifreli duruma yazar.
    public func recordSamPublicKey(_ key: Bytes) async {
        guard EcdsaP256.isValidPublicKey(key) else { return }
        let hex = Hex.encode(key)
        await locked {
            guard self.data.hasSession, self.data.samPublicKeyHex != hex else { return }
            self.data.samPublicKeyHex = hex
            _ = await self.persist()
        }
    }

    /// Aracı bulup bağlanmak için gereken kimlikler; telefon yollamadıysa nil.
    public func carBluetooth() async -> CarBluetooth? {
        await locked { self.data.hasSession ? self.data.bluetooth : nil }
    }

    /// Son bağlanılan araç; oturum silinince unutulur.
    public func rememberedCar() async -> RememberedCar? {
        await locked { self.data.hasSession ? self.data.car : nil }
    }

    public func rememberCar(_ car: RememberedCar) async {
        await locked {
            guard self.data.hasSession, self.data.car != car else { return }
            self.data.car = car
            _ = await self.persist()
        }
    }

    // MARK: - Durum yükleme

    private func loadInitialState() async {
        data = (try? await store.load()) ?? PersistedWatchState()

        let hadKey = (try? await keys.hasKey()) ?? false
        let identity = try? await keys.ensureKey()
        let hadCertificate = data.hasCertificateData
        var notice: WatchNotice?

        if let key = WatchWireValidation.normalizePublicKeyHex(identity?.publicKeyHex) {
            publicKeyHex = key
            let matches = data.hasSession
                && data.certificatePublicKeyHex == key
                && WatchWireValidation.isValidCertificateBase64(data.certificateBase64)
            if hadKey && matches {
                certificateStatus = .available
            } else {
                data.removeCertificate()
                certificateStatus = .none
                if hadCertificate, await !persist() { notice = .storageFailed }
            }
        } else {
            publicKeyHex = nil
            data.removeCertificate()
            certificateStatus = .none
            notice = .keyUnavailable
            if hadCertificate { _ = await persist() }
        }
        publish(notice: notice)
    }

    // MARK: - Gelen olaylar

    private func onConnection(_ status: WatchLinkStatus) async {
        await locked {
            guard self.started else { return }
            if status == .disconnected, self.certificateStatus == .requesting {
                // İstek yarı yolda kesildi; yeniden bağlanınca tekrar ilan edilecek.
                self.certificateStatus = .none
            }
            self.publish(link: status)
            if status == .connected { await self.sendPublicKeyIfNeeded() }
        }
        if status == .connected { await reportKeyIfNeeded() }
    }

    private func onIncoming(_ message: WireMessage) async {
        await locked {
            guard self.started else { return }
            switch message.type {
            case .initialContext: await self.handleInitialContext(message)
            case .signOutContext: await self.wipe(.signedOut)
            case .jwt: await self.handleJwt(message)
            case .watchCertShared: await self.handleCertificate(message)
            case .climate: await self.handleClimate(message)
            case .deleteCarData: await self.wipe(.dataDeleted)
            case .action1, .action2, .action3, .action4:
                self.publish(notice: .unsupportedMessage)
            case .watchPublishPubKey, .refreshDeviceInfo:
                break // Saat→telefon yönündedir; gelen kopya yok sayılır.
            }
        }
    }

    private func handleInitialContext(_ message: WireMessage) async {
        if let tokens = WatchTokens.fromWire(message.jwtData) { data.tokens = tokens }
        if let vehicle = WatchVehicleData.fromWire(message.vehicleData) { data.vehicle = vehicle }
        if let bluetooth = CarBluetooth.fromWire(message.bluetooth) { data.bluetooth = bluetooth }
        if let accountId = message.accountId?.normalized(limit: 512) { data.accountId = accountId }

        lastUpdatedAtMs = clock()
        refreshing = false
        refreshTimeout?.cancel()
        let saved = await persist()
        publish(notice: saved ? .sessionUpdated : .storageFailed)
        // Telefon son sertifikayı oturum context'ine de iliştirebilir; context
        // yenilenirken sertifika kuyruğu ezilmiş olsa bile kaybolmaz.
        if message.certificateBase64 != nil { await handleCertificate(message) }
        if data.hasSession { await sendPublicKeyIfNeeded() }
    }

    private func handleJwt(_ message: WireMessage) async {
        guard let tokens = WatchTokens.fromWire(message.jwtData) else { return }
        data.tokens = tokens
        if let accountId = message.accountId?.normalized(limit: 512) { data.accountId = accountId }
        let saved = await persist()
        publish(notice: saved ? nil : .storageFailed)
    }

    private func handleClimate(_ message: WireMessage) async {
        guard let climate = WatchClimate.fromWire(message.climate) else { return }
        climateRequest = nil
        climateTimeout?.cancel()
        climateFailed = message.climate?.map?["failed"]?.bool ?? false
        if data.vehicle != nil {
            data.vehicle?.climate = climate
            _ = await persist()
        }
        publish()
    }

    private func handleCertificate(_ message: WireMessage) async {
        let incoming = message.certificateBase64?.trimmingCharacters(in: .whitespacesAndNewlines)
        // Aynı sertifika hem anlık mesaj hem kuyruklu application context ile
        // gelebilir; ikinci kopya yeni bir "paylaşıldı" bildirimi üretmesin.
        if certificateStatus == .available,
           let incoming, data.certificateBase64 == incoming,
           data.certificatePublicKeyHex == publicKeyHex {
            return
        }
        // Kuyrukta kalmış eski bir bağlam, yenilenen sertifikayı geri almasın.
        if certificateStatus == .available, let incoming,
           incoming == data.rejectedCertificateBase64 || expiresBeforeCurrent(incoming) {
            return
        }
        guard let key = publicKeyHex,
              let cert = WatchWireValidation.decodeCertificateBase64(message.certificateBase64),
              EcdsaP256.certificateMatchesPublicKey(cert, publicKeyHex: key)
        else {
            // Var olan çalışır sertifikayı bozuk bir paketle ezme.
            if certificateStatus != .available { certificateStatus = .failed }
            publish(notice: .certificateRejected)
            return
        }
        let isRenewal = certificateStatus == .available
        // Yedek, araçta en son çalıştığı bilinen sertifikadır; süresi dolmuşsa olmaz.
        data.previousCertificateBase64 = isRenewal
            ? [data.previousCertificateBase64, data.certificateBase64]
                .compactMap { $0 }.first { !isExpired($0) }
            : nil
        data.rejectedCertificateBase64 = nil
        data.certificateBase64 = incoming
        data.certificatePublicKeyHex = key
        certificateStatus = .available
        certificateTimeout?.cancel()
        let saved = await persist()
        publish(notice: !saved ? .storageFailed : isRenewal ? nil : .certificateAvailable)
    }

    /// Telefonun saat ekranı için: yalnızca tarihler, anahtar yoksa boş.
    private var keyInfo: WireValue? {
        guard let certificate = data.certificateBase64 else { return .map([:]) }
        return Self.dates(certificate).map {
            .map(["issuedAtMs": .int(Self.millis($0.issuedAt)), "expiresAtMs": .int(Self.millis($0.expiresAt))])
        }
    }

    private static func millis(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1_000).rounded()) }

    private var now: Date { Date(timeIntervalSince1970: Double(clock()) / 1_000) }

    private func isExpired(_ base64: String) -> Bool { Self.dates(base64)?.isExpired(at: now) == true }

    private func expiresBeforeCurrent(_ base64: String) -> Bool {
        guard let incoming = Self.dates(base64), let current = Self.dates(data.certificateBase64)
        else { return false }
        return incoming.expiresAt < current.expiresAt
    }

    private static func dates(_ base64: String?) -> CertificateDates? {
        WatchWireValidation.decodeCertificateBase64(base64).flatMap(CertificateDates.init)
    }

    private func wipe(_ notice: WatchNotice) async {
        data = PersistedWatchState()
        certificateStatus = .none
        lastUpdatedAtMs = nil
        refreshing = false
        climateRequest = nil
        climateFailed = false
        climateTimeout?.cancel()
        refreshTimeout?.cancel()
        certificateTimeout?.cancel()
        let cleared = (try? await store.clear()) != nil
        publish(notice: cleared ? notice : .storageFailed)
    }

    // MARK: - Yardımcılar (kilit altında çağrılır)

    private func sendPublicKeyIfNeeded() async {
        switch certificateStatus {
        case .requesting: return
        case .available: await askForRenewalIfDue()
        default: await sendPublicKey()
        }
    }

    /// Süresinin dörtte biri geçen sertifika telefondan sessizce yeniden istenir.
    /// Yanıt gelene kadar eldeki kullanılır. Olmayan istek ertesi gün, araçta
    /// çalışmayan sertifika ise bir ay sonra yinelenir; süresi dolmuşsa uzun beklenmez.
    private func askForRenewalIfDue() async {
        guard let key = publicKeyHex, data.hasSession, link.connection.value == .connected,
              let dates = Self.dates(data.certificateBase64), dates.needsRenewal(at: now)
        else { return }
        let hour: Int64 = 60 * 60 * 1_000
        let wait = dates.isExpired(at: now) ? hour
            : data.rejectedCertificateBase64 == nil ? 24 * hour : 30 * 24 * hour
        let nowMs = clock()
        if let asked = data.renewalAskedAtMs, abs(nowMs - asked) < wait { return }
        data.renewalAskedAtMs = nowMs
        _ = await persist()
        _ = await send(WireMessage(type: .watchPublishPubKey, pubKey: key))
    }

    private func sendPublicKey() async {
        guard let key = publicKeyHex, data.hasSession, link.connection.value == .connected else { return }
        certificateStatus = .requesting
        publish()
        guard await send(WireMessage(type: .watchPublishPubKey, pubKey: key)) else {
            certificateStatus = .failed
            publish(notice: .sendFailed)
            return
        }
        certificateTimeout?.cancel()
        certificateTimeout = after(certificateTimeoutMs) { await self.expireCertificateRequest() }
    }

    private func send(_ message: WireMessage) async -> Bool {
        (try? await link.send(message)) != nil
    }

    private func persist() async -> Bool {
        (try? await store.save(data)) != nil
    }

    private func publish(notice: WatchNotice? = nil, link: WatchLinkStatus? = nil) {
        var next = state.value
        if let link { next.link = link }
        next.keyReady = publicKeyHex != nil
        next.hasSession = data.hasSession
        next.certificateStatus = certificateStatus
        next.certificateExpiresAtMs = Self.dates(data.certificateBase64).map { Self.millis($0.expiresAt) }
        next.hasCarBluetooth = data.bluetooth != nil
        next.vehicle = data.vehicle
        next.lastUpdatedAtMs = lastUpdatedAtMs
        next.refreshing = refreshing
        next.climate = climateRequest ?? data.vehicle?.climate
        next.climateFailed = climateFailed
        if let notice {
            next.notice = notice
            next.noticeId += 1
        }
        state.set(next)
    }

    private func locked<T>(_ body: () async -> T) async -> T {
        await mutex.acquire()
        defer { mutex.release() }
        return await body()
    }
}

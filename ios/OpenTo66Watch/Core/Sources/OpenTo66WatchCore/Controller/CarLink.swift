import Foundation

/// Ekranın gösterdiği tek araç bağlantısı durumu. El sıkışma aşamaları ekrana
/// taşınmaz; hepsi `connecting` sayılır.
public enum CarLinkPhase: Sendable, Equatable {
    /// `ready` yalnızca uygulama öndeyken ve araçtan taze durum gelirken verilir.
    case off, connecting, away, ready
    /// Kendiliğinden yeniden denemek çözmez (ör. araç anahtarı uyuşmuyor).
    case blocked(String)
    /// Araç eşleşme kaydını silmiş; önce saatteki eşleşme de kaldırılmalı.
    case unpaired
}

public enum CommandOutcome: Sendable, Equatable {
    /// Aracın imzalı durumu istenen sonucu gösterdi.
    case confirmed
    /// Araç komutu aldı ama sonuç durumdan görülmedi.
    case accepted
}

/// Araç bağlantısını kullanıcı düğmeye basmadan açık tutar.
///
/// - Uygulama öndeyken aracı arar, koparsa yeniden bağlanır.
/// - Arka planda bilinen aracı menzile girene kadar bekler, oturumu hazırlar ve
///   durum bildirimini susturur; watchOS arka plan uyandırmalarını günde birkaç
///   kezle sınırlar.
/// - Komut yalnızca kullanıcının dokunuşuyla ve bir kez gider; kendiliğinden
///   hiçbir komut göndermez.
public actor CarLink {
    public struct Timing: Sendable {
        /// Dokunuştan sonra komutun gidebileceği en uzun süre (telefondakiyle aynı).
        public var sendWindowMs: Int64 = 20_000
        /// Araç bağlıyken ~0,8 saniyede bir durum yollar.
        public var freshStatusMs: Int64 = 3_000
        public var resumeMs: Int64 = 1_500
        public var knownCarMs = 6_000
        public var retryMs = 1_000
        /// Gerçek araçta kilit ~1,5 sn, bagajın kapanması ~6 sn sonra görünür.
        public var lockEffectMs: Int64 = 4_000
        public var trunkEffectMs: Int64 = 10_000
        public var backgroundConnects = 3
        public var pollMs = 50

        public init() {}
    }

    private enum Mode: Sendable { case off, background, foreground }

    private struct Conditions: Sendable, Equatable {
        var isAllowed = false
        var isForeground = false
        var staysConnected = true
        var attempt = 0

        var mode: Mode {
            guard isAllowed else { return .off }
            if isForeground { return .foreground }
            return staysConnected ? .background : .off
        }
    }

    public nonisolated let phase = StateBox(CarLinkPhase.off)

    private let car: SmartAccessController
    private let loadCar: @Sendable () async -> RememberedCar?
    private let saveCar: @Sendable (RememberedCar) async -> Void
    private let reportCertificate: @Sendable (_ worked: Bool) async -> Void
    private let timing: Timing
    private let clock: MillisClock
    private let conditions = StateBox(Conditions())
    private var runner: Task<Void, Never>?
    private var isSending = false
    /// Sıradaki bağlantıda sistem eşleştirme kodunu sorabilir: kod yazılırken
    /// bağlantı kesilmez ve araç taranarak bulunur.
    private var expectsPairing = false

    public init(
        car: SmartAccessController,
        loadCar: @escaping @Sendable () async -> RememberedCar?,
        saveCar: @escaping @Sendable (RememberedCar) async -> Void,
        reportCertificate: @escaping @Sendable (_ worked: Bool) async -> Void = { _ in },
        timing: Timing = Timing(),
        clock: @escaping MillisClock = systemMillis
    ) {
        self.car = car
        self.loadCar = loadCar
        self.saveCar = saveCar
        self.reportCertificate = reportCertificate
        self.timing = timing
        self.clock = clock
    }

    // MARK: - Koşullar

    /// Oturum, sertifika ve Bluetooth hazır mı? Değilse radyo hiç açılmaz.
    public nonisolated func setAllowed(_ value: Bool) { conditions.update { $0.isAllowed = value } }
    public nonisolated func setForeground(_ value: Bool) { conditions.update { $0.isForeground = value } }
    /// Uygulama kapalıyken de araç yakınında bağlansın mı?
    public nonisolated func setStaysConnected(_ value: Bool) { conditions.update { $0.staysConnected = value } }

    public func start() {
        guard runner == nil else { return }
        let changes = conditions.stream()
        runner = Task {
            var previous: Conditions?
            var worker: Task<Void, Never>?
            for await next in changes {
                let isRestart = next.attempt != previous?.attempt
                guard previous == nil || isRestart || next.mode != previous?.mode else { continue }
                previous = next
                worker?.cancel()
                await worker?.value
                await self.enter(next.mode, isRestart: isRestart)
                worker = next.mode == .off ? nil : Task { await self.hold(next.mode) }
            }
            worker?.cancel()
        }
    }

    public func stop() async {
        runner?.cancel()
        runner = nil
        await car.disconnect()
    }

    // MARK: - Bağlantı

    private func enter(_ mode: Mode, isRestart: Bool) async {
        // Gönderilmekte olan komut yarım bırakılmaz.
        for await state in car.state.stream() where state != .commandInFlight { break }
        switch mode {
        case .off:
            await car.disconnect()
            phase.set(.off)
        case .background:
            // Dönüşte eski kilit durumu bir an bile güncel gibi görünmesin.
            phase.set(.connecting)
            if car.state.value == .ready { await car.pauseStatus() } else { await car.disconnect() }
        case .foreground:
            if !isRestart, car.state.value == .ready, await resumesSession() {
                phase.set(.ready)
                return
            }
            phase.set(.connecting)
            await car.disconnect()
        }
    }

    /// Arka planda bekletilen oturum gerçekten yaşıyor mu?
    private func resumesSession() async -> Bool {
        let since = clock()
        guard await car.resumeStatus() else { return false }
        return await sees(since: since, within: timing.resumeMs) { _ in true }
    }

    private func hold(_ mode: Mode) async {
        var triesKnownCar = true
        var backgroundConnects = timing.backgroundConnects
        while !Task.isCancelled {
            if car.state.value.isInactive {
                let known = await loadCar()
                if mode == .background {
                    // Menzil kenarında kopup bağlanma pili ve günlük hakkı bitirmesin.
                    // Kod ancak uygulama öndeyken girilebilir.
                    guard known != nil, !expectsPairing, backgroundConnects > 0 else { return }
                    backgroundConnects -= 1
                }
                let usesKnownCar = known != nil && !expectsPairing && (triesKnownCar || mode == .background)
                do {
                    try await connect(mode, known: known, usesKnownCar: usesKnownCar)
                } catch let error as BleProtocolError {
                    if error.kind == .handshake { await reportCertificate(false) }
                    if error.kind == .pairing { expectsPairing = true }
                    guard error.retryable else {
                        phase.set(error == .pairingLost ? .unpaired : .blocked(error.message))
                        return
                    }
                    if error.kind == .transport { phase.set(.away) }
                    triesKnownCar.toggle()
                    // Bilinen araca ulaşılamadıysa beklemeden tara.
                    if !usesKnownCar || mode == .background { try? await pause(timing.retryMs) }
                    continue
                } catch {
                    return
                }
                expectsPairing = false
                await reportCertificate(true)
                if let connected = await car.connectedCar { await saveCar(connected) }
                if mode == .background { await car.pauseStatus() } else { phase.set(.ready) }
            }
            for await state in car.state.stream() where state.isInactive { break }
            if Task.isCancelled { return }
            triesKnownCar = true
            phase.set(.connecting)
        }
    }

    private func connect(_ mode: Mode, known: RememberedCar?, usesKnownCar: Bool) async throws {
        guard usesKnownCar, let known else {
            // Kayıtlı araç yoksa bu, kod girilen ilk eşleşme olabilir.
            return try await car.connect(name: known?.name, allowsPairing: known == nil || expectsPairing)
        }
        try await car.connect(
            deviceId: known.deviceId, name: known.name,
            wait: mode == .background ? .untilInRange : .milliseconds(timing.knownCarMs)
        )
    }

    /// Arka planda uyandırılınca süren el sıkışma bitene kadar bekler.
    public func settle() async {
        let deadline = clock() + 8_000
        repeat { try? await pause(200) } while isHandshaking && clock() < deadline && !Task.isCancelled
    }

    private var isHandshaking: Bool {
        switch car.state.value {
        case .discovering, .negotiatingMtu, .subscribing, .handshaking, .commandInFlight: return true
        default: return false
        }
    }

    // MARK: - Komut

    /// Tek dokunuş: bağlantı kurulmamışsa bekler, komutu BİR kez gönderir ve
    /// sonucu aracın imzalı durumundan doğrular. Görev iptal edilirse henüz
    /// yazılmamış komut gönderilmez.
    public func send(_ command: CarCommand) async throws -> CommandOutcome {
        guard !isSending else { throw BleProtocolError.rejected(.busy, "Önceki komut henüz bitmedi.") }
        isSending = true
        defer { isSending = false }

        let tappedAt = clock()
        if isStopped { restart() }
        try await waitUntilReady(since: tappedAt)
        let sentAt = clock()
        _ = try await car.sendCommand(
            command.rawValue, approval: CommandApproval(userConfirmed: true, safeConditionConfirmed: true)
        )
        let window = command == .trunkOpen || command == .trunkClose ? timing.trunkEffectMs : timing.lockEffectMs
        guard command != .carStart else { return .accepted }
        return await sees(since: sentAt, within: window) { command.isDone(in: $0) } ? .confirmed : .accepted
    }

    private func waitUntilReady(since tappedAt: Int64) async throws {
        var silentSince: Int64?
        while true {
            try Task.checkCancellation()
            // Uygulamadan çıkıldıysa veya dokunuşun üzerinden zaman geçtiyse komut
            // kendiliğinden gitmez: kapının sonradan açılması beklenmedik olurdu.
            guard conditions.value.mode == .foreground,
                  (0...timing.sendWindowMs).contains(clock() - tappedAt)
            else { throw BleProtocolError.rejected(.notReady, "Araca bağlanılamadı. Komut gönderilmedi.") }
            if case .blocked(let message) = phase.value { throw BleProtocolError.rejected(.notReady, message) }
            if phase.value == .unpaired {
                throw BleProtocolError.rejected(.notReady, BleProtocolError.pairingLost.message)
            }

            let now = clock()
            if car.state.value != .ready {
                silentSince = nil
            } else if car.status.value?.isFresh(nowMs: now, maxAgeMs: timing.freshStatusMs) == true {
                return
            } else if let since = silentSince, now - since > timing.resumeMs {
                restart()
                silentSince = nil
            } else {
                silentSince = silentSince ?? now
            }
            try await pause(timing.pollMs)
        }
    }

    /// Duran bağlantıyı komut göndermeden yeniden dener.
    public func retry() { if isStopped { restart() } }

    /// Yeniden denemek için dokunuş bekleniyor.
    private var isStopped: Bool {
        switch phase.value {
        case .blocked, .unpaired: return true
        default: return false
        }
    }

    private func restart() {
        phase.set(.connecting)
        conditions.update { $0.attempt += 1 }
    }

    private func sees(
        since: Int64, within window: Int64, _ condition: (CarStatus) -> Bool
    ) async -> Bool {
        while clock() - since <= window, !car.state.value.isInactive {
            if let latest = car.status.value, latest.receivedAtMs >= since, condition(latest.status) { return true }
            do { try await pause(timing.pollMs) } catch { return false }
        }
        return false
    }

    private func pause(_ milliseconds: Int) async throws {
        try await Task.sleep(nanoseconds: UInt64(max(0, milliseconds)) * 1_000_000)
    }
}

extension CarCommand {
    /// Komutun sonucu imzalı durumda görülüyor mu? Motor için güvenilir bir işaret yok.
    func isDone(in status: CarStatus) -> Bool {
        switch self {
        case .doorClose: return status.isLocked == true
        case .doorOpen: return status.isLocked == false
        case .trunkOpen: return status.isTrunkOpen
        case .trunkClose: return !status.isTrunkOpen
        case .carStart: return false
        }
    }
}

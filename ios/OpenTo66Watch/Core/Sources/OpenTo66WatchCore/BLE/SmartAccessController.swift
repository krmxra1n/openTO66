import Foundation

/// Saatin araç BLE erişim durum makinesi. CoreBluetooth'u bilmez; taşıma,
/// imzalayıcı, sertifika ve araç Bluetooth bilgisi sağlayıcıları enjekte edilir.
///
/// Güvenlik kapıları her komutta ayrıca denetlenir: açık kullanıcı onayı +
/// park/güvenli koşul teyidi, desteklenen komut, hazır bağlantı, imzası ve
/// sayacı doğrulanmış taze CarStatus; start için `canStart != 0`. Biri eksikse
/// hiçbir bayt yazılmaz. Komut otomatik tekrarlanmaz; 0x12 ACK komutun
/// uygulandığı anlamına gelmez.
public actor SmartAccessController {
    public nonisolated let state = StateBox(SmartAccessState.idle)
    public nonisolated let status = StateBox<VerifiedCarStatus?>(nil)
    public nonisolated let lastEvent = StateBox<SmartAccessEvent?>(nil)

    private let transport: any BleTransport
    private let signer: any WatchSigner
    private let certificateProvider: @Sendable () async -> Bytes?
    private let bluetoothProvider: @Sendable () async -> CarBluetooth?
    private let samPublicKeyProvider: @Sendable () async -> Bytes?
    private let onSamPublicKeyLearned: @Sendable (Bytes) -> Void
    private let commandEnabled: @Sendable () -> Bool
    private let safetyCheck: @Sendable (CarStatus, CarCommand) -> String?
    private let timeouts: SmartAccessTimeouts
    private let clock: MillisClock
    private let makeChallenge: @Sendable () -> Bytes
    private let writeMutex = AsyncMutex()

    private var linkTask: Task<Void, Never>?
    private var connectTask: Task<Void, Error>?
    private var sessionTasks: [Task<Void, Never>] = []
    private var closed = false

    /// Her bağlantı/kesme yeni oturumdur; eski oturumun işleri yazamaz.
    private var epoch = 0
    private var linkEstablished = false

    private var samKey: Bytes?
    private var verifier: CarStatusVerifier?
    private var carAuthenticatedValue = false
    private var mtu = BleGatt.attMtu
    private var commandReassembler = HlcReassembler()
    private var statusReassembler = HlcReassembler()

    private var handshake: Deferred<Void>?
    private var appCertificate: Bytes?
    private var certificateRequested = false
    private var certificateSendStarted = false
    private var signedChallengeRequested = false
    private var challengeAnswerStarted = false
    private var pendingCarChallenge: Bytes?
    private var ownChallenge: Bytes?
    private var progressWaiter: ProgressWaiter?

    private var commandBusy = false
    private var challengeWaiter: Deferred<Bytes>?
    private var ackWaiter: Deferred<IlcMessage>?

    private struct Inbound: Sendable {
        let characteristic: SmartAccessChar
        let raw: Bytes
    }

    private struct ProgressWaiter {
        let command: UInt8
        let expected: IlcAckState
        let done = Deferred<Void>()
    }

    public init(
        transport: any BleTransport,
        signer: any WatchSigner,
        certificateProvider: @escaping @Sendable () async -> Bytes?,
        bluetoothProvider: @escaping @Sendable () async -> CarBluetooth?,
        samPublicKeyProvider: @escaping @Sendable () async -> Bytes? = { nil },
        onSamPublicKeyLearned: @escaping @Sendable (Bytes) -> Void = { _ in },
        commandEnabled: @escaping @Sendable () -> Bool = { true },
        safetyCheck: @escaping @Sendable (CarStatus, CarCommand) -> String? = { _, _ in nil },
        timeouts: SmartAccessTimeouts = SmartAccessTimeouts(),
        clock: @escaping MillisClock = systemMillis,
        makeChallenge: (@Sendable () -> Bytes)? = nil
    ) {
        self.transport = transport
        self.signer = signer
        self.certificateProvider = certificateProvider
        self.bluetoothProvider = bluetoothProvider
        self.samPublicKeyProvider = samPublicKeyProvider
        self.onSamPublicKeyLearned = onSamPublicKeyLearned
        self.commandEnabled = commandEnabled
        self.safetyCheck = safetyCheck
        self.timeouts = timeouts
        self.clock = clock
        self.makeChallenge = makeChallenge ?? { BleMessages.randomChallenge() }
    }

    /// Son hazır bağlantının aracı; sonraki bağlantı onunla taramasız kurulur.
    public private(set) var connectedCar: RememberedCar?
    public var hasSamPublicKey: Bool { samKey != nil }
    public var carAuthenticated: Bool { carAuthenticatedValue }

    // MARK: - Yaşam döngüsü

    /// `name` verilirse taramada yalnızca o araç kabul edilir. `allowsPairing`: araç
    /// saatle ilk kez eşleşirken kullanıcı kodu girer; bu sürede abonelik ve el
    /// sıkışma beklenir, sistem penceresi kapatılmaz.
    public func connect(
        deviceId: String? = nil, name: String? = nil,
        wait: LinkWait = .standard, allowsPairing: Bool = false
    ) async throws {
        guard !closed else { throw BleProtocolError.handshake("Denetleyici kapatıldı.") }
        guard state.value.isInactive else {
            throw BleProtocolError.handshake("Zaten bağlı veya bağlanıyor.")
        }
        startLinkObserver()
        resetSession()
        // İlk await'ten önce durum değişir; ikinci bir connect buradan geçemez.
        state.set(deviceId == nil ? .scanning : .connecting)
        let session = epoch
        let task = Task {
            try await self.performConnect(
                deviceId: deviceId, name: name, wait: wait, allowsPairing: allowsPairing, session: session
            )
        }
        connectTask = task
        try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    public func disconnect() async {
        guard state.value != .idle else { return }
        epoch += 1
        connectTask?.cancel()
        connectTask = nil
        state.set(.disconnected)
        await teardown(BleProtocolError.commandFailed("Bağlantı kapatıldı."))
    }

    /// Oturum silindiğinde bellekteki SAM pinini ve son durumu da unutur;
    /// kalıcı pin `WatchController` tarafından silinir.
    public func forgetCar() async {
        await disconnect()
        connectedCar = nil
        samKey = nil
        verifier = nil
        carAuthenticatedValue = false
        status.set(nil)
    }

    public func close() async {
        guard !closed else { return }
        closed = true
        await disconnect()
        linkTask?.cancel()
    }

    /// Araç bağlıyken saniyede bir imzalı durum yollar; arka planda her biri saati
    /// uyandırıp watchOS'un günlük hakkını bitirir. Oturum açık kalır, yalnızca
    /// durum bildirimi susar; bu sürede durum bayatlar ve komut gönderilemez.
    public func pauseStatus() async {
        guard state.value == .ready else { return }
        try? await transport.setNotifying(.status, false)
    }

    /// Dönüş `false` ise bağlantı kullanılamaz; çağıran yeniden bağlanır.
    public func resumeStatus() async -> Bool {
        guard state.value == .ready else { return false }
        return (try? await transport.setNotifying(.status, true)) != nil
    }

    private func performConnect(
        deviceId: String?, name: String?, wait: LinkWait, allowsPairing: Bool, session: Int
    ) async throws {
        do {
            if samKey == nil, let pinned = await samPublicKeyProvider() {
                try ensureCurrent(session)
                // Bozuk pin bağlantıyı engellemez; anahtar yeniden öğrenilir.
                if samKey == nil { try? adoptSamKey(pinned, notify: false) }
            }
            // Radyo, geçerli sertifika elde olmadan açılmaz.
            let certificate = try await loadCertificate()
            try ensureCurrent(session)
            appCertificate = certificate
            let bluetooth = try await loadBluetooth()
            try ensureCurrent(session)

            var target = RememberedCar(deviceId: deviceId ?? "", name: name)
            if deviceId == nil {
                let found = try await scanFirst(prefix: bluetooth.namePrefix, name: name)
                try ensureCurrent(session)
                target = RememberedCar(deviceId: found.deviceId, name: found.name)
            }
            state.set(.connecting)
            let linkTimeout: Int?
            switch wait {
            case .standard: linkTimeout = timeouts.connectMs
            case .milliseconds(let value): linkTimeout = value
            case .untilInRange: linkTimeout = nil
            }
            try await transport.connect(deviceId: target.deviceId, timeoutMs: linkTimeout)
            try ensureCurrent(session)
            linkEstablished = true

            state.set(.discovering)
            try await transport.discoverServices(bluetooth)
            try ensureCurrent(session)

            state.set(.negotiatingMtu)
            let limit = try await transport.requestMtu(BleGatt.attMtu)
            try ensureCurrent(session)
            guard limit >= BleGatt.minimumUsableMtu else {
                throw BleProtocolError.transport("MTU negotiation failed")
            }
            mtu = min(limit, BleGatt.attMtu)

            // Abonelik sırası: önce komut, sonra durum karakteristiği.
            state.set(.subscribing)
            let subscribeMs = allowsPairing ? timeouts.pairingMs : timeouts.subscribeMs
            let commands = try await transport.subscribe(.command, timeoutMs: subscribeMs)
            try ensureCurrent(session)
            let statuses = try await transport.subscribe(.status, timeoutMs: subscribeMs)
            try ensureCurrent(session)

            let pending = Deferred<Void>()
            handshake = pending
            state.set(.handshaking)
            startInbound(commands, statuses, session: session)

            do {
                let limit = allowsPairing ? timeouts.pairingMs : timeouts.handshakeMs
                try await withTimeout(milliseconds: limit) { try await pending.value() }
            } catch is OperationTimeout {
                throw BleProtocolError.handshake(
                    "El sıkışma zaman aşımı: doğrulanmış CarStatus alınamadı.", retryable: true
                )
            }
            try ensureCurrent(session)
            guard state.value == .handshaking else {
                throw BleProtocolError.handshake("Bağlantı koptu.", retryable: true)
            }
            connectedCar = target
            state.set(.ready)
        } catch {
            // Oturum değiştiyse temizliği kesen taraf yaptı; yeni oturuma dokunma.
            guard session == epoch else { throw CancellationError() }
            if error is CancellationError {
                await disconnect()
                throw error
            }
            emit(.warning, "Bağlantı/el sıkışma başarısız: \(Self.reason(error))")
            state.set(.failed)
            await teardown(error)
            throw error
        }
    }

    private static func reason(_ error: Error) -> String {
        (error as? BleProtocolError)?.message ?? "Beklenmeyen hata."
    }

    private func ensureCurrent(_ session: Int) throws {
        guard session == epoch else { throw CancellationError() }
        try Task.checkCancellation()
    }

    private func scanFirst(prefix: String, name: String?) async throws -> BleScanResult {
        let results = transport.scan(devicePrefix: prefix)
        do {
            return try await withTimeout(milliseconds: timeouts.scanMs) {
                for try await result in results where BleGatt.isSameCar(result.name, as: name) { return result }
                try Task.checkCancellation()
                throw BleProtocolError.transport("Tarama bitti; cihaz bulunamadı.")
            }
        } catch is OperationTimeout {
            throw BleProtocolError.transport("Cihaz bulunamadı (tarama zaman aşımı).")
        } catch let error as BleProtocolError {
            throw error
        } catch let error as CancellationError {
            throw error
        } catch {
            throw BleProtocolError.transport("Tarama hatası.")
        }
    }

    private func loadBluetooth() async throws -> CarBluetooth {
        guard let bluetooth = await bluetoothProvider() else {
            throw BleProtocolError.transport(
                "Aracın Bluetooth bilgisi yok. Telefondaki API dosyasını güncelleyin.", retryable: false
            )
        }
        return bluetooth
    }

    private func loadCertificate() async throws -> Bytes {
        guard let certificate = await certificateProvider() else {
            throw BleProtocolError.handshake(
                "Uygulama sertifikası sağlanamadı (0x21). Önce telefonla anahtar paylaşın."
            )
        }
        guard certificate.count == WatchWireValidation.certificateByteLength else {
            throw BleProtocolError.handshake("Uygulama sertifikası 247 bayt olmalı (\(certificate.count) bayt).")
        }
        return certificate
    }

    // MARK: - Komut

    /// `command` ham bayttır: desteklenmeyen değer burada, hiçbir şey yazılmadan reddedilir.
    public func sendCommand(_ command: UInt8, approval: CommandApproval) async throws -> CommandResult {
        // Çağıran ekran kapansa bile yarım bırakılmaz; sonuç BELİRSİZ kalmasın.
        try await Task { try await self.performCommand(command, approval) }.value
    }

    private func performCommand(_ raw: UInt8, _ approval: CommandApproval) async throws -> CommandResult {
        let command = try checkGates(raw, approval)
        let session = epoch
        let challenge = Deferred<Bytes>()
        let ack = Deferred<IlcMessage>()
        commandBusy = true
        challengeWaiter = challenge
        ackWaiter = ack
        state.set(.commandInFlight)
        defer {
            commandBusy = false
            challengeWaiter = nil
            ackWaiter = nil
            if session == epoch, state.value == .commandInFlight { state.set(.ready) }
        }

        do {
            try await write(.request(BleMsg.requestPermissionCmd), to: .command, session: session)
            let carChallenge: Bytes
            do {
                carChallenge = try await withTimeout(milliseconds: timeouts.commandChallengeMs) {
                    try await challenge.value()
                }
            } catch is OperationTimeout {
                throw BleProtocolError.commandFailed("Araç challenge (0x27) göndermedi; komut gönderilmedi.")
            }

            let signedData = try BleMessages.commandSignedData(command, epochMs: clock(), carChallenge: carChallenge)
            guard let signature = try? await signer.sign(signedData) else {
                throw BleProtocolError.commandFailed("İmzalama başarısız; komut gönderilmedi.")
            }
            guard signature.count == BleMessageSizes.signature else {
                throw BleProtocolError.commandFailed("İmza 64 bayt ham r‖s değil; komut gönderilmedi.")
            }
            let payload = signedData + signature
            try await sendHlc(BleMsg.appUserCmdMsg, payload, session: session)
            emit(.commandWritten, "Komut yazıldı; ACK bekleniyor.")

            let response: IlcMessage
            do {
                response = try await withTimeout(milliseconds: timeouts.commandAckMs) { try await ack.value() }
            } catch is OperationTimeout {
                throw BleProtocolError.commandFailed(
                    "Araç ACK (0x12) göndermedi; sonuç BELİRSİZ, otomatik tekrar yok."
                )
            }
            guard response.ackState == .packComplete, Int(response.u16) == payload.count else {
                throw BleProtocolError.commandFailed(
                    "Beklenmeyen ACK içeriği; sonuç BELİRSİZ, otomatik tekrar yok."
                )
            }
            return CommandResult(command: command, completedAtMs: clock())
        } catch let error as BleProtocolError where error.kind == .commandFailed {
            throw error
        } catch let error as BleProtocolError {
            throw BleProtocolError.commandFailed("\(error.message) Sonuç BELİRSİZ, otomatik tekrar yok.")
        } catch {
            throw BleProtocolError.commandFailed("Komut döngüsü beklenmeyen hatayla bitti; otomatik tekrar yok.")
        }
    }

    private func checkGates(_ raw: UInt8, _ approval: CommandApproval) throws -> CarCommand {
        guard commandEnabled() else {
            throw BleProtocolError.rejected(
                .featureFlagDisabled, "BLE araç komutları kapalı. Komut gönderilmedi."
            )
        }
        guard approval.isComplete else {
            throw BleProtocolError.rejected(
                .notApproved, "Açık kullanıcı onayı ve park/güvenli koşul teyidi yok. Komut gönderilmedi."
            )
        }
        guard let command = CarCommand(rawValue: raw) else {
            throw BleProtocolError.rejected(
                .unsupportedCommand, "Bu komut desteklenmiyor (stop komutu yoktur). Komut gönderilmedi."
            )
        }
        guard !commandBusy else {
            throw BleProtocolError.rejected(.busy, "Önceki komut henüz bitmedi. Komut gönderilmedi.")
        }
        guard state.value == .ready else {
            throw BleProtocolError.rejected(
                .notReady, "Bağlantı/el sıkışma hazır değil. Komut gönderilmedi."
            )
        }
        guard let verified = status.value,
              verified.isFresh(nowMs: clock(), maxAgeMs: timeouts.maxStatusAgeMs)
        else {
            throw BleProtocolError.rejected(
                .staleStatus, "Taze, imzası doğrulanmış CarStatus yok. Komut gönderilmedi."
            )
        }
        if command == .carStart && verified.status.canStart == 0 {
            throw BleProtocolError.rejected(
                .engineNotStartable, "Araç durumuna göre motor başlatılamıyor. Komut gönderilmedi."
            )
        }
        if let unsafe = safetyCheck(verified.status, command) {
            throw BleProtocolError.rejected(.unsafeCondition, unsafe)
        }
        return command
    }

    // MARK: - Gelen mesajlar

    private func startInbound(_ commands: AsyncStream<Bytes>, _ statuses: AsyncStream<Bytes>, session: Int) {
        let (inbound, sink) = AsyncStream.makeStream(of: Inbound.self)
        sessionTasks.append(Task {
            for await raw in commands { sink.yield(Inbound(characteristic: .command, raw: raw)) }
        })
        sessionTasks.append(Task {
            for await raw in statuses { sink.yield(Inbound(characteristic: .status, raw: raw)) }
        })
        // Tek tüketici: mesajlar geliş sırasıyla, birer birer işlenir.
        sessionTasks.append(Task {
            for await message in inbound { await self.process(message, session: session) }
        })
    }

    private func process(_ message: Inbound, session: Int) async {
        guard session == epoch else { return }
        do {
            guard let id = message.raw.first else { throw BleProtocolError.message("Boş bildirim.") }
            if BleMsg.isIlc(id) {
                handleIlc(try IlcCodec.decode(message.raw), session: session)
            } else if BleMsg.isHlc(id) {
                let complete = message.characteristic == .command
                    ? try commandReassembler.add(message.raw)
                    : try statusReassembler.add(message.raw)
                if let complete { try await handleHlc(complete, on: message.characteristic, session: session) }
            } else {
                throw BleProtocolError.message("Unknown command ID: 0x\(String(id, radix: 16))")
            }
        } catch is CancellationError {
            return
        } catch let error as BleProtocolError {
            emit(.protocolError, error.message)
        } catch {
            emit(.protocolError, "Gelen mesaj işlenirken beklenmeyen hata.")
        }
    }

    private func handleIlc(_ m: IlcMessage, session: Int) {
        if m.command == BleMsg.requestAppUserCmd {
            if ackWaiter?.succeed(m) != true { emit(.warning, "Beklenmeyen ILc 0x12; yok sayıldı.") }
            return
        }
        if let waiter = progressWaiter, waiter.command == m.command {
            if m.ackState == waiter.expected {
                waiter.done.succeed(())
            } else {
                emit(.warning, "Beklenmeyen ILc ilerleme durumu; yok sayıldı.")
            }
            return
        }
        guard m.ackState == .firstPackWaiting else {
            emit(.warning, "Beklenen yazma yokken ILc yanıtı; yok sayıldı.")
            return
        }
        switch m.command {
        case BleMsg.requestUserCertificate:
            certificateRequested = true
            sendCertificateIfRequested(session)
        case BleMsg.requestSignedChallenge:
            guard state.value == .handshaking else {
                emit(.warning, "El sıkışma dışında ILc 0x11 isteği; yok sayıldı.")
                return
            }
            signedChallengeRequested = true
            answerCarChallengeIfPossible(session)
        default:
            emit(.warning, "Beklenmeyen araç ILc isteği; yok sayıldı.")
        }
    }

    private func handleHlc(_ m: HlcMessage, on ch: SmartAccessChar, session: Int) async throws {
        switch m.command {
        case BleMsg.userCertificateMsg:
            try await handleCarPublicKey(m.payload, on: ch, session: session)
        case BleMsg.signedChallengeMsg:
            try await handleCarSignedChallenge(m.payload, on: ch, session: session)
        case BleMsg.randChallengeMsg:
            handleCarChallenge(try BleMessages.parseCarChallenge(m.payload), session: session)
        case BleMsg.samAppStatusMsg:
            await handleCarStatus(m.payload, on: ch, session: session)
        default:
            emit(.warning, "Desteklenmeyen HLc mesajı; yok sayıldı.")
        }
    }

    private func handleCarPublicKey(_ payload: Bytes, on ch: SmartAccessChar, session: Int) async throws {
        let key = try BleMessages.parseCarPublicKey(payload)
        guard EcdsaP256.isValidPublicKey(key) else {
            throw BleProtocolError.handshake("Araç SAM public key geçersiz.")
        }
        if let known = samKey {
            guard constantTimeEquals(known, key) else {
                throw failHandshake(.handshake("Araç public key sabitlenmiş SAM anahtarıyla uyuşmuyor."))
            }
        } else {
            try adoptSamKey(key, notify: true)
        }
        guard await acknowledge(BleMsg.requestUserCertificate, length: payload.count, on: ch, session: session) else {
            failHandshake(.handshake(
                "SAM anahtarı doğrulandı ancak ACK yazılamadı; bağlantı yeniden kurulmalı.", retryable: true
            ))
            return
        }
        answerCarChallengeIfPossible(session)
    }

    private func handleCarChallenge(_ challenge: Bytes, session: Int) {
        if challengeWaiter?.succeed(challenge) == true { return }
        guard state.value == .handshaking else {
            emit(.warning, "Beklenmeyen araç challenge (0x27); yok sayıldı.")
            return
        }
        guard pendingCarChallenge == nil, !challengeAnswerStarted else {
            emit(.warning, "Yinelenen araç challenge (0x27); yok sayıldı.")
            return
        }
        pendingCarChallenge = challenge
        answerCarChallengeIfPossible(session)
    }

    private func handleCarSignedChallenge(_ payload: Bytes, on ch: SmartAccessChar, session: Int) async throws {
        guard let own = ownChallenge, let sam = samKey else {
            emit(.warning, "İstenmemiş araç 0x22 mesajı; yok sayıldı.")
            return
        }
        let msg = try BleMessages.parseCarSignedChallenge(payload)
        guard constantTimeEquals(msg.challenge, own),
              EcdsaP256.verify(data: msg.signedData, signature: msg.signature, publicKey: sam)
        else {
            throw failHandshake(.handshake("Araç imzası doğrulanamadı."))
        }
        ownChallenge = nil
        carAuthenticatedValue = true
        emit(.carAuthenticated, "Araç imzası SAM anahtarıyla doğrulandı.")
        guard await acknowledge(BleMsg.requestSignedChallenge, length: payload.count, on: ch, session: session) else {
            failHandshake(.handshake(
                "Araç imzası doğrulandı ancak ACK yazılamadı; bağlantı yeniden kurulmalı.", retryable: true
            ))
            return
        }
        completeHandshakeIfReady(session)
    }

    private func handleCarStatus(_ payload: Bytes, on ch: SmartAccessChar, session: Int) async {
        guard let verdict = verifier?.verify(payload) else {
            emit(.statusRejected, "SAM public key yok; CarStatus doğrulanamadı.")
            return
        }
        switch verdict {
        case .rejected(let reason):
            // Doğrulanmayan mesaja ACK yazılmaz.
            emit(.statusRejected, "CarStatus reddedildi: \(reason.rawValue).")
        case .accepted(let carStatus, let counter):
            status.set(VerifiedCarStatus(status: carStatus, counter: counter, receivedAtMs: clock()))
            guard await acknowledge(BleMsg.requestSamAppStatus, length: payload.count, on: ch, session: session) else {
                if session == epoch, state.value == .handshaking {
                    failHandshake(.handshake(
                        "CarStatus doğrulandı ancak ACK yazılamadı; bağlantı yeniden kurulmalı.", retryable: true
                    ))
                }
                return
            }
            completeHandshakeIfReady(session)
        }
    }

    // MARK: - El sıkışma yazmaları

    private func sendCertificateIfRequested(_ session: Int) {
        guard isActiveHandshake(session), certificateRequested, !certificateSendStarted,
              let certificate = appCertificate
        else { return }
        certificateSendStarted = true
        runHandshakeStep(session) {
            try await self.sendHlcAwaitingProgress(
                BleMsg.userCertificateMsg, certificate, progress: BleMsg.requestUserCertificate, session: session
            )
            try await self.write(.request(BleMsg.requestUserCertificate), to: .command, session: session)
        }
    }

    private func answerCarChallengeIfPossible(_ session: Int) {
        guard isActiveHandshake(session), signedChallengeRequested, !challengeAnswerStarted,
              samKey != nil, let challenge = pendingCarChallenge
        else { return }
        challengeAnswerStarted = true
        runHandshakeStep(session) { try await self.answerCarChallenge(challenge, session: session) }
    }

    private func answerCarChallenge(_ carChallenge: Bytes, session: Int) async throws {
        guard let signature = try? await signer.sign(carChallenge) else {
            throw BleProtocolError.handshake("Araç challenge imzalanamadı; el sıkışma tamamlanamadı.")
        }
        guard signature.count == BleMessageSizes.signature else {
            throw BleProtocolError.handshake("İmza 64 bayt ham r‖s değil; el sıkışma tamamlanamadı.")
        }
        try await sendHlcAwaitingProgress(
            BleMsg.signedChallengeMsg,
            try BleMessages.signedChallenge(challenge: carChallenge, signature: signature),
            progress: BleMsg.requestSignedChallenge,
            session: session
        )
        pendingCarChallenge = nil
        let own = makeChallenge()
        ownChallenge = own
        try await sendHlc(BleMsg.randChallengeMsg, own, session: session)
        try await write(.request(BleMsg.requestSignedChallenge, u32: 0), to: .command, session: session)
    }

    private func runHandshakeStep(_ session: Int, _ step: @escaping @Sendable () async throws -> Void) {
        sessionTasks.append(Task {
            do {
                try await step()
            } catch is CancellationError {
                return
            } catch {
                self.failHandshakeStep(error, session: session)
            }
        })
    }

    private func failHandshakeStep(_ error: Error, session: Int) {
        guard session == epoch else { return }
        handshake?.fail(error)
    }

    // MARK: - Yazma

    private func sendHlc(_ command: UInt8, _ payload: Bytes, session: Int) async throws {
        let blocks = try HlcCodec.encode(command: command, payload: payload, mtu: mtu)
        try await exclusiveWrite(session) {
            for block in blocks { try await self.transport.writeRequest(.command, block) }
        }
        emit(.info, "APP→CAR blok=\(blocks.count)")
    }

    /// Her bloktan sonra aracın ILc ilerlemesini bekler (ara blok 1, son blok 2).
    private func sendHlcAwaitingProgress(
        _ command: UInt8, _ payload: Bytes, progress: UInt8, session: Int
    ) async throws {
        let blocks = try HlcCodec.encode(command: command, payload: payload, mtu: mtu)
        for (index, block) in blocks.enumerated() {
            guard isActiveHandshake(session) else { throw CancellationError() }
            let waiter = ProgressWaiter(
                command: progress,
                expected: index == blocks.count - 1 ? .packComplete : .prePackReceived
            )
            progressWaiter = waiter
            defer { if progressWaiter?.done === waiter.done { progressWaiter = nil } }
            try await exclusiveWrite(session) { try await self.transport.writeRequest(.command, block) }
            try await waiter.done.value()
        }
        guard isActiveHandshake(session) else { throw CancellationError() }
        emit(.info, "APP→CAR blok=\(blocks.count)")
    }

    private func write(_ message: IlcMessage, to ch: SmartAccessChar, session: Int) async throws {
        let bytes = try IlcCodec.encode(message)
        try await exclusiveWrite(session) { try await self.transport.writeRequest(ch, bytes) }
    }

    private func acknowledge(_ command: UInt8, length: Int, on ch: SmartAccessChar, session: Int) async -> Bool {
        do {
            try await write(.complete(command, payloadLength: length), to: ch, session: session)
            return true
        } catch {
            if session == epoch { emit(.protocolError, "Error sending Ack.") }
            return false
        }
    }

    private func exclusiveWrite(_ session: Int, _ body: () async throws -> Void) async throws {
        await writeMutex.acquire()
        defer { writeMutex.release() }
        // Kilit beklenirken bağlantı değiştiyse eski baytlar yeni oturuma yazılmaz.
        guard session == epoch else { throw BleProtocolError.transport("Bağlantı oturumu değişti.") }
        try await body()
    }

    // MARK: - Durum

    private func isActiveHandshake(_ session: Int) -> Bool {
        session == epoch && state.value == .handshaking
    }

    private func adoptSamKey(_ key: Bytes, notify: Bool) throws {
        verifier = try CarStatusVerifier(samPublicKey: key)
        samKey = key
        if notify {
            emit(.samKeyLearned, "SAM public key öğrenildi; sabitlendi.")
            onSamPublicKeyLearned(key)
        }
    }

    /// Hazır sayılmak için araç hem challenge'ımızı imzalamış hem de imzalı,
    /// sayaçlı bir CarStatus göndermiş olmalıdır.
    private func completeHandshakeIfReady(_ session: Int) {
        guard isActiveHandshake(session), carAuthenticatedValue, status.value != nil else { return }
        handshake?.succeed(())
    }

    @discardableResult
    private func failHandshake(_ error: BleProtocolError) -> BleProtocolError {
        handshake?.fail(error)
        return error
    }

    private func startLinkObserver() {
        guard linkTask == nil else { return }
        let links = transport.linkState.stream()
        linkTask = Task { [weak self] in
            for await link in links { await self?.handleLinkState(link) }
        }
    }

    private func handleLinkState(_ link: BleLinkState) {
        // Kuyrukta kalmış eski bir kopma olayı yeni bağlantıyı düşürmesin.
        guard link == .disconnected, linkEstablished, transport.linkState.value == .disconnected else { return }
        linkEstablished = false
        guard !state.value.isInactive else { return }
        emit(.warning, "Bağlantı koptu.")
        failWaiters(BleProtocolError.commandFailed("Bağlantı koptu. Sonuç BELİRSİZ, otomatik tekrar yok."))
        failHandshake(.handshake("Bağlantı koptu.", retryable: true))
        cancelSession()
        state.set(.disconnected)
    }

    private func failWaiters(_ error: Error) {
        challengeWaiter?.fail(error)
        ackWaiter?.fail(error)
        progressWaiter?.done.fail(error)
    }

    private func teardown(_ error: Error) async {
        linkEstablished = false
        failWaiters(error)
        handshake?.fail(error)
        cancelSession()
        await transport.disconnect()
    }

    private func cancelSession() {
        for task in sessionTasks { task.cancel() }
        sessionTasks.removeAll()
        commandReassembler.reset()
        statusReassembler.reset()
    }

    private func resetSession() {
        epoch += 1
        linkEstablished = false
        status.set(nil)
        carAuthenticatedValue = false
        handshake = nil
        appCertificate = nil
        certificateRequested = false
        certificateSendStarted = false
        signedChallengeRequested = false
        challengeAnswerStarted = false
        pendingCarChallenge = nil
        ownChallenge = nil
        progressWaiter = nil
        mtu = BleGatt.attMtu
        commandReassembler = HlcReassembler()
        statusReassembler = HlcReassembler()
    }

    private func emit(_ type: SmartAccessEventType, _ message: String) {
        lastEvent.set(SmartAccessEvent(type: type, message: message, atMs: clock()))
    }
}

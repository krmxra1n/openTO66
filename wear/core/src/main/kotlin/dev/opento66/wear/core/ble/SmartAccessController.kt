package dev.opento66.wear.core.ble

import dev.opento66.wear.core.keystore.WatchSigner
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.firstOrNull
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.security.SecureRandom
import java.time.Instant
import java.util.Random

/**
 * Saatin araç BLE erişim durum makinesi.
 *
 * Bluetooth GATT'i bilmez; [BleTransport], [WatchSigner], sertifika ve araç
 * Bluetooth bilgisi sağlayıcıları enjekte edilir. Bu sayede JVM'de sahte taşıma/anahtarlarla
 * uçtan uca test edilebilir.
 *
 * Güvenlik kapıları her komut çağrısında ayrıca denetlenir: açık kullanıcı
 * onayı + park/güvenli koşul teyidi, desteklenen komut, hazır bağlantı, imzası
 * ve sayacı doğrulanmış taze CarStatus; start için canStart != 0. Biri eksikse
 * hiçbir bayt yazılmaz. Komut otomatik tekrar edilmez; 0x12 ACK komutun
 * uygulandığı anlamına gelmez, sonuç CarStatus ile doğrulanır.
 *
 * Değişken durum yalnızca [parentScope]'un tek şeritli dispatcher'ında okunur/yazılır; askıya alınan genel işlevler oraya geçer.
 */
class SmartAccessController(
    private val transport: BleTransport,
    private val signer: WatchSigner,
    private val certificateProvider: suspend () -> ByteArray?,
    private val bluetoothProvider: suspend () -> CarBluetooth?,
    parentScope: CoroutineScope,
    private val samPublicKeyProvider: (suspend () -> ByteArray?)? = null,
    private val onSamPublicKeyLearned: (ByteArray) -> Unit = {},
    private val commandEnabled: () -> Boolean = { true },
    private val safetyCheck: ((CarStatus, CarCommand) -> String?)? = null,
    private val timeouts: SmartAccessTimeouts = SmartAccessTimeouts(),
    private val clock: () -> Long = System::currentTimeMillis,
    private val random: Random = SecureRandom(),
) {
    private val lane = parentScope.coroutineContext.minusKey(Job)
    private val scope = CoroutineScope(
        parentScope.coroutineContext + SupervisorJob(parentScope.coroutineContext[Job])
    )
    private val writeMutex = Mutex()

    private val _state = MutableStateFlow(SmartAccessState.Idle)
    val state: StateFlow<SmartAccessState> = _state.asStateFlow()

    private val _status = MutableStateFlow<VerifiedCarStatus?>(null)
    val status: StateFlow<VerifiedCarStatus?> = _status.asStateFlow()

    private val _lastEvent = MutableStateFlow<SmartAccessEvent?>(null)
    val lastEvent: StateFlow<SmartAccessEvent?> = _lastEvent.asStateFlow()

    private var closed = false
    private var connectJob: Job? = null
    private val sessionJobs = mutableListOf<Job>()

    /** Her bağlantı/kesme yeni oturumdur; eski oturumun işleri yazamaz. */
    private var epoch = 0
    private var linkEstablished = false

    private var samKey: ByteArray? = null
    private var verifier: CarStatusVerifier? = null
    private var carAuthenticatedValue = false
    private var mtu = BleGatt.ATT_MTU

    private var cmdReasm = HlcReassembler()
    private var statusReasm = HlcReassembler()

    private var handshake: CompletableDeferred<Unit>? = null
    private var pendingCarChallenge: ByteArray? = null
    private var ownChallenge: ByteArray? = null
    private var appCertificate: ByteArray? = null
    private var certificateRequested = false
    private var certificateSendStarted = false
    private var signedChallengeRequested = false
    private var challengeAnswerStarted = false
    private var progressWaiter: HlcProgressWaiter? = null

    private var commandBusy = false
    private var challengeWaiter: CompletableDeferred<ByteArray>? = null
    private var ackWaiter: CompletableDeferred<IlcMessage>? = null

    /** Son hazır bağlantının aracı; sonraki bağlantı onunla taramasız kurulur. */
    var connectedCar: RememberedCar? = null
        private set
    val lastStatus: VerifiedCarStatus? get() = _status.value
    val hasSamPublicKey: Boolean get() = samKey != null
    val carAuthenticated: Boolean get() = carAuthenticatedValue

    private val linkJob = scope.launch { transport.linkState.collect { onLinkState(it) } }

    private data class Inbound(val characteristic: SmartAccessChar, val raw: ByteArray)
    private data class HlcProgressWaiter(val command: Int, val expectComplete: Boolean) {
        val completer = CompletableDeferred<Unit>()
    }

    // ---------------------------------------------------------------- lifecycle

    /**
     * [name] verilirse taramada yalnızca o araç kabul edilir. [allowsPairing]: araç
     * saatle ilk kez eşleşirken kullanıcı kodu girer; bu sürede abonelik ve el
     * sıkışma beklenir, sistem penceresi kapatılmaz.
     */
    suspend fun connect(
        deviceId: String? = null,
        name: String? = null,
        wait: LinkWait = LinkWait.Standard,
        allowsPairing: Boolean = false,
    ) {
        var session = -1
        try {
            withContext(lane) {
                if (closed) throw HandshakeException("Denetleyici kapatıldı.")
                if (!state.value.isInactive) throw HandshakeException("Zaten bağlı veya bağlanıyor.")
                resetSession()
                // İlk askıdan önce durum değişir; ikinci bir connect buradan geçemez.
                setState(if (deviceId == null) SmartAccessState.Scanning else SmartAccessState.Connecting)
                session = epoch
                coroutineScope {
                    val task = async { performConnect(deviceId, name, wait, allowsPairing, session) }
                    connectJob = task
                    task.await()
                }
            }
        } catch (e: CancellationException) {
            // Çağıran vazgeçtiyse oturum açık kalmaz; kesen taraf zaten temizlediyse dokunulmaz.
            withContext(NonCancellable + lane) { if (session == epoch) endSession() }
            throw e
        }
    }

    suspend fun disconnect() = withContext(NonCancellable + lane) {
        if (state.value != SmartAccessState.Idle) endSession()
    }

    /** Oturum silindiğinde bellekteki SAM pinini ve son durumu da unutur. */
    suspend fun forgetCar() = withContext(NonCancellable + lane) {
        disconnect()
        connectedCar = null
        samKey = null
        verifier = null
        carAuthenticatedValue = false
        _status.value = null
    }

    suspend fun close() = withContext(NonCancellable + lane) {
        if (!closed) {
            closed = true
            disconnect()
            linkJob.cancel()
        }
    }

    /**
     * Araç bağlıyken saniyede bir imzalı durum yollar; arka planda her biri saati
     * uyandırır. Oturum açık kalır, yalnızca durum bildirimi susar; bu sürede
     * durum bayatlar ve komut gönderilemez.
     */
    suspend fun pauseStatus() {
        setStatusNotifying(false)
    }

    /** `false` ise bağlantı kullanılamaz; çağıran yeniden bağlanır. */
    suspend fun resumeStatus(): Boolean = setStatusNotifying(true)

    private suspend fun setStatusNotifying(enabled: Boolean): Boolean = withContext(lane) {
        if (state.value != SmartAccessState.Ready) return@withContext false
        try {
            transport.setNotifying(SmartAccessChar.Status, enabled)
            true
        } catch (e: CancellationException) {
            currentCoroutineContext().ensureActive()
            false
        } catch (_: Throwable) {
            false
        }
    }

    private suspend fun endSession() {
        epoch++
        connectJob?.cancel()
        connectJob = null
        setState(SmartAccessState.Disconnected)
        teardown(CommandFailedException("Bağlantı kapatıldı."))
    }

    private suspend fun performConnect(
        deviceId: String?,
        name: String?,
        wait: LinkWait,
        allowsPairing: Boolean,
        session: Int,
    ) {
        try {
            if (samKey == null) loadPinnedKey(session)
            // Radyo, geçerli sertifika elde olmadan açılmaz.
            val certificate = loadCertificate()
            ensureCurrent(session)
            appCertificate = certificate
            val bluetooth = loadBluetooth()
            ensureCurrent(session)

            val target = if (deviceId != null) {
                RememberedCar(deviceId, name)
            } else {
                scanFirst(bluetooth.namePrefix, name).let { RememberedCar(it.deviceId, it.name) }
            }
            ensureCurrent(session)
            setState(SmartAccessState.Connecting)
            val linkTimeout = when (wait) {
                LinkWait.Standard -> timeouts.connectMs
                is LinkWait.Milliseconds -> wait.value
                LinkWait.UntilInRange -> null
            }
            transport.connect(target.deviceId, linkTimeout)
            ensureCurrent(session)
            linkEstablished = true

            setState(SmartAccessState.Discovering)
            transport.discoverServices(bluetooth)
            ensureCurrent(session)

            setState(SmartAccessState.NegotiatingMtu)
            val negotiated = transport.requestMtu(BleGatt.ATT_MTU)
            ensureCurrent(session)
            if (negotiated < BleGatt.MINIMUM_USABLE_MTU) throw BleTransportException("MTU negotiation failed")
            mtu = minOf(negotiated, BleGatt.ATT_MTU)

            // Abonelik sırası: önce komut, sonra durum karakteristiği.
            setState(SmartAccessState.Subscribing)
            val subscribeMs = if (allowsPairing) timeouts.pairingMs else timeouts.subscribeMs
            val commands = transport.subscribe(SmartAccessChar.Command, subscribeMs)
            ensureCurrent(session)
            val statuses = transport.subscribe(SmartAccessChar.Status, subscribeMs)
            ensureCurrent(session)

            val pending = CompletableDeferred<Unit>()
            handshake = pending
            setState(SmartAccessState.Handshaking)
            val inbound = Channel<Inbound>(Channel.UNLIMITED)
            sessionJobs += scope.launch {
                commands.collect { inbound.trySend(Inbound(SmartAccessChar.Command, it.copyOf())) }
            }
            sessionJobs += scope.launch {
                statuses.collect { inbound.trySend(Inbound(SmartAccessChar.Status, it.copyOf())) }
            }
            // Tek tüketici: mesajlar geliş sırasıyla, birer birer işlenir.
            sessionJobs += scope.launch { for (message in inbound) processInbound(message, session) }

            withTimeoutOrNull(if (allowsPairing) timeouts.pairingMs else timeouts.handshakeMs) { pending.await() }
                ?: throw HandshakeException(
                    "El sıkışma zaman aşımı: doğrulanmış CarStatus alınamadı.",
                    retryable = true,
                )
            ensureCurrent(session)
            if (state.value != SmartAccessState.Handshaking) {
                throw HandshakeException("Bağlantı koptu.", retryable = true)
            }
            connectedCar = target
            setState(SmartAccessState.Ready)
        } catch (e: Throwable) {
            // Oturum değiştiyse temizliği kesen taraf yaptı; yeni oturuma dokunma.
            if (session != epoch) throw CancellationException("Bağlantı oturumu değişti.")
            currentCoroutineContext().ensureActive()
            // Taşımanın kendi zaman aşımı çağıranın iptali sayılmaz.
            val error = if (e is TimeoutCancellationException) BleTransportException("Bağlantı zaman aşımı.") else e
            if (error is CancellationException) throw error
            emit(
                SmartAccessEventType.Warning,
                "Bağlantı/el sıkışma başarısız: " +
                    ((error as? BleProtocolException)?.message ?: "Beklenmeyen hata."),
            )
            setState(SmartAccessState.Failed)
            teardown(error)
            throw error
        }
    }

    private suspend fun ensureCurrent(session: Int) {
        if (session != epoch) throw CancellationException("Bağlantı oturumu değişti.")
        currentCoroutineContext().ensureActive()
    }

    private suspend fun loadPinnedKey(session: Int) {
        try {
            val pinned = samPublicKeyProvider?.invoke() ?: return
            ensureCurrent(session)
            if (samKey == null) adoptSamKey(pinned, notify = false)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
            // Bozuk pin bağlantıyı engellemez; anahtar yeniden öğrenilir.
        }
    }

    private suspend fun scanFirst(prefix: String, name: String?): BleScanResult = try {
        withTimeoutOrNull(timeouts.scanMs) {
            transport.scan(prefix).firstOrNull { BleGatt.isSameCar(it.name, name) }
                ?: throw BleTransportException("Tarama bitti; cihaz bulunamadı.")
        } ?: throw BleTransportException("Cihaz bulunamadı (tarama zaman aşımı).")
    } catch (e: CancellationException) {
        throw e
    } catch (e: BleProtocolException) {
        throw e
    } catch (_: Throwable) {
        throw BleTransportException("Tarama hatası.")
    }

    private suspend fun loadBluetooth(): CarBluetooth = bluetoothProvider()
        ?: throw BleTransportException(
            "Aracın Bluetooth bilgisi yok. Telefondaki API dosyasını güncelleyin.",
            retryable = false,
        )

    private suspend fun loadCertificate(): ByteArray {
        val cert = try {
            certificateProvider()
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
            throw HandshakeException("Uygulama sertifikası alınamadı.")
        } ?: throw HandshakeException(
            "Uygulama sertifikası sağlanamadı (0x21). Önce telefonla anahtar paylaşın."
        )
        if (cert.size != 247) {
            throw HandshakeException("Uygulama sertifikası 247 bayt olmalı (${cert.size} bayt).")
        }
        return cert.copyOf()
    }

    // ---------------------------------------------------------------- command

    /** [command] ham bayttır: desteklenmeyen değer hiçbir şey yazılmadan reddedilir. */
    suspend fun sendCommand(command: Int, approval: CommandApproval): CommandResult =
        // Çağıran ekran kapansa bile yarım bırakılmaz; sonuç BELİRSİZ kalmasın.
        scope.async { performCommand(command, approval) }.await()

    private suspend fun performCommand(raw: Int, approval: CommandApproval): CommandResult {
        val command = checkGates(raw, approval)
        val session = epoch
        val challenge = CompletableDeferred<ByteArray>()
        val ack = CompletableDeferred<IlcMessage>()
        commandBusy = true
        challengeWaiter = challenge
        ackWaiter = ack
        setState(SmartAccessState.CommandInFlight)
        try {
            writeIlc(IlcMessage.request(BleMsg.REQUEST_PERMISSION_CMD), SmartAccessChar.Command, session)
            val carChallenge = withTimeoutOrNull(timeouts.commandChallengeMs) { challenge.await() }
                ?: throw CommandFailedException("Araç challenge (0x27) göndermedi; komut gönderilmedi.")
            val time = Instant.ofEpochMilli(clock())
            val signedData = buildCommandSignedData(command.code, time, carChallenge)
            val signature = try {
                signer.sign(signedData)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Throwable) {
                throw CommandFailedException("İmzalama başarısız; komut gönderilmedi.")
            }
            if (signature.size != BleMessageSizes.SIGNATURE) {
                throw CommandFailedException("İmza 64 bayt ham r‖s değil; komut gönderilmedi.")
            }
            val payload = buildCommand(command.code, time, carChallenge, signature)
            sendHlc(BleMsg.APP_USER_CMD_MSG, payload, session)
            emit(SmartAccessEventType.CommandWritten, "Komut yazıldı; ACK bekleniyor.")
            val response = withTimeoutOrNull(timeouts.commandAckMs) { ack.await() }
                ?: throw CommandFailedException("Araç ACK (0x12) göndermedi; sonuç BELİRSİZ, otomatik tekrar yok.")
            if (response.ackState != ILC_STATE_PACK_COMPLETE || response.u16 != payload.size) {
                throw CommandFailedException("Beklenmeyen ACK içeriği; sonuç BELİRSİZ, otomatik tekrar yok.")
            }
            return CommandResult(command, clock())
        } catch (e: CommandFailedException) {
            throw e
        } catch (e: BleProtocolException) {
            throw CommandFailedException("${e.message} Sonuç BELİRSİZ, otomatik tekrar yok.")
        } catch (e: Throwable) {
            currentCoroutineContext().ensureActive()
            throw CommandFailedException("Komut döngüsü beklenmeyen hatayla bitti; otomatik tekrar yok.")
        } finally {
            commandBusy = false
            challengeWaiter = null
            ackWaiter = null
            if (session == epoch && state.value == SmartAccessState.CommandInFlight) {
                setState(SmartAccessState.Ready)
            }
        }
    }

    private fun checkGates(raw: Int, approval: CommandApproval): CarCommand {
        if (!commandEnabled()) {
            throw CommandRejectedException(
                CommandRejection.FeatureFlagDisabled,
                "BLE araç komutları kapalı. Komut gönderilmedi.",
            )
        }
        if (!approval.isComplete) {
            throw CommandRejectedException(
                CommandRejection.NotApproved,
                "Açık kullanıcı onayı ve park/güvenli koşul teyidi yok. Komut gönderilmedi.",
            )
        }
        val command = CarCommand.fromCode(raw) ?: throw CommandRejectedException(
            CommandRejection.UnsupportedCommand,
            "Bu komut desteklenmiyor (stop komutu yoktur). Komut gönderilmedi.",
        )
        if (commandBusy) {
            throw CommandRejectedException(
                CommandRejection.Busy,
                "Önceki komut henüz bitmedi. Komut gönderilmedi.",
            )
        }
        if (state.value != SmartAccessState.Ready) {
            throw CommandRejectedException(
                CommandRejection.NotReady,
                "Bağlantı/el sıkışma hazır değil. Komut gönderilmedi.",
            )
        }
        val verified = _status.value
        if (verified == null || !verified.isFresh(clock(), timeouts.maxStatusAgeMs)) {
            throw CommandRejectedException(
                CommandRejection.StaleStatus,
                "Taze, imzası doğrulanmış CarStatus yok. Komut gönderilmedi.",
            )
        }
        if (command == CarCommand.CarStart && verified.status.canStart == 0) {
            throw CommandRejectedException(
                CommandRejection.EngineNotStartable,
                "Araç durumuna göre motor başlatılamıyor. Komut gönderilmedi.",
            )
        }
        val unsafe = safetyCheck?.invoke(verified.status, command)
        if (unsafe != null) {
            throw CommandRejectedException(CommandRejection.UnsafeCondition, unsafe)
        }
        return command
    }

    // ---------------------------------------------------------------- inbound

    private suspend fun processInbound(message: Inbound, session: Int) {
        if (session != epoch) return
        val raw = message.raw
        try {
            if (raw.isEmpty()) throw BleMessageException("Boş bildirim.")
            val id = raw[0].toInt() and 0xff
            if (BleMsg.isIlc(id)) {
                onIlc(IlcCodec.decode(raw), session)
            } else if (BleMsg.isHlc(id)) {
                val reasm = if (message.characteristic == SmartAccessChar.Command) cmdReasm else statusReasm
                val msg = reasm.addRaw(raw)
                if (msg != null) onHlc(message.characteristic, msg, session)
            } else {
                throw BleMessageException("Unknown command ID: 0x${id.toString(16)}")
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: BleProtocolException) {
            emit(SmartAccessEventType.ProtocolError, e.message ?: "Protokol hatası.")
        } catch (_: Throwable) {
            emit(SmartAccessEventType.ProtocolError, "Gelen mesaj işlenirken beklenmeyen hata.")
        }
    }

    private fun onIlc(m: IlcMessage, session: Int) {
        if (m.command == BleMsg.REQUEST_APP_USER_CMD) {
            val waiter = ackWaiter
            if (waiter != null && !waiter.isCompleted) waiter.complete(m)
            else emit(SmartAccessEventType.Warning, "Beklenmeyen ILc 0x12; yok sayıldı.")
            return
        }
        val progress = progressWaiter
        if (progress != null && progress.command == m.command) {
            val wanted = if (progress.expectComplete) ILC_STATE_PACK_COMPLETE else ILC_STATE_PRE_PACK_RECEIVED
            if (m.ackState == wanted) {
                progress.completer.complete(Unit)
            } else {
                emit(SmartAccessEventType.Warning, "Beklenmeyen ILc ilerleme durumu; yok sayıldı.")
            }
            return
        }
        if (m.ackState == ILC_STATE_FIRST_PACK_WAITING) {
            when (m.command) {
                BleMsg.REQUEST_USER_CERTIFICATE -> {
                    certificateRequested = true
                    sendCertificateIfRequested(session)
                }
                BleMsg.REQUEST_SIGNED_CHALLENGE -> {
                    if (state.value == SmartAccessState.Handshaking) {
                        signedChallengeRequested = true
                        answerCarChallengeIfPossible(session)
                    } else {
                        emit(SmartAccessEventType.Warning, "El sıkışma dışında ILc 0x11 isteği; yok sayıldı.")
                    }
                }
                else -> emit(SmartAccessEventType.Warning, "Beklenmeyen araç ILc isteği; yok sayıldı.")
            }
            return
        }
        emit(SmartAccessEventType.Warning, "Beklenen yazma yokken ILc yanıtı; yok sayıldı.")
    }

    private suspend fun onHlc(ch: SmartAccessChar, m: HlcMessage, session: Int) {
        when (m.command) {
            BleMsg.USER_CERTIFICATE_MSG -> onCarPublicKey(ch, m.payload, session)
            BleMsg.SIGNED_CHALLENGE_MSG -> onCarSignedChallenge(ch, m.payload, session)
            BleMsg.RAND_CHALLENGE_MSG -> onCarChallenge(parseCarChallenge(m.payload), session)
            BleMsg.SAM_APP_STATUS_MSG -> onCarStatus(ch, m.payload, session)
            else -> emit(SmartAccessEventType.Warning, "Desteklenmeyen HLc mesajı; yok sayıldı.")
        }
    }

    private suspend fun onCarPublicKey(ch: SmartAccessChar, payload: ByteArray, session: Int) {
        val key = parseCarPublicKey(payload)
        if (!EcdsaP256.isValidPublicKey(key)) throw HandshakeException("Araç SAM public key geçersiz.")
        val known = samKey
        if (known != null) {
            if (!bytesEqual(known, key)) {
                val e = HandshakeException("Araç public key sabitlenmiş SAM anahtarıyla uyuşmuyor.")
                failHandshake(e)
                throw e
            }
        } else {
            adoptSamKey(key, notify = true)
        }
        if (!ack(ch, BleMsg.REQUEST_USER_CERTIFICATE, payload.size, session)) {
            failHandshake(
                HandshakeException(
                    "SAM anahtarı doğrulandı ancak ACK yazılamadı; bağlantı yeniden kurulmalı.",
                    retryable = true,
                )
            )
            return
        }
        answerCarChallengeIfPossible(session)
    }

    private fun onCarChallenge(challenge: ByteArray, session: Int) {
        if (challengeWaiter?.complete(challenge) == true) return
        if (state.value != SmartAccessState.Handshaking) {
            emit(SmartAccessEventType.Warning, "Beklenmeyen araç challenge (0x27); yok sayıldı.")
            return
        }
        if (pendingCarChallenge != null || challengeAnswerStarted) {
            emit(SmartAccessEventType.Warning, "Yinelenen araç challenge (0x27); yok sayıldı.")
            return
        }
        pendingCarChallenge = challenge
        answerCarChallengeIfPossible(session)
    }

    private fun answerCarChallengeIfPossible(session: Int) {
        if (!isActiveHandshake(session) || !signedChallengeRequested || challengeAnswerStarted) return
        val challenge = pendingCarChallenge ?: return
        if (samKey == null) return
        challengeAnswerStarted = true
        launchHandshakeStep(session) { respondToCarChallenge(challenge, session) }
    }

    private suspend fun respondToCarChallenge(carChallenge: ByteArray, session: Int) {
        val signature = try {
            signer.sign(carChallenge)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
            throw HandshakeException("Araç challenge imzalanamadı; el sıkışma tamamlanamadı.")
        }
        if (signature.size != BleMessageSizes.SIGNATURE) {
            throw HandshakeException("İmza 64 bayt ham r‖s değil; el sıkışma tamamlanamadı.")
        }
        sendHlcAwaitingProgress(
            BleMsg.SIGNED_CHALLENGE_MSG,
            buildSignedChallenge(carChallenge, signature),
            BleMsg.REQUEST_SIGNED_CHALLENGE,
            session,
        )
        pendingCarChallenge = null
        val own = randomChallenge10(random)
        ownChallenge = own
        sendHlc(BleMsg.RAND_CHALLENGE_MSG, own, session)
        writeIlc(IlcMessage.request(BleMsg.REQUEST_SIGNED_CHALLENGE, 0), SmartAccessChar.Command, session)
    }

    private suspend fun onCarSignedChallenge(ch: SmartAccessChar, payload: ByteArray, session: Int) {
        val own = ownChallenge
        val sam = samKey
        if (own == null || sam == null) {
            emit(SmartAccessEventType.Warning, "İstenmemiş araç 0x22 mesajı; yok sayıldı.")
            return
        }
        val msg = parseCarSignedChallenge(payload)
        if (!bytesEqual(msg.challenge, own) || !EcdsaP256.verify(msg.signedData, msg.signature, sam)) {
            val e = HandshakeException("Araç imzası doğrulanamadı.")
            failHandshake(e)
            throw e
        }
        ownChallenge = null
        carAuthenticatedValue = true
        emit(SmartAccessEventType.CarAuthenticated, "Araç imzası SAM anahtarıyla doğrulandı.")
        if (!ack(ch, BleMsg.REQUEST_SIGNED_CHALLENGE, payload.size, session)) {
            failHandshake(
                HandshakeException(
                    "Araç imzası doğrulandı ancak ACK yazılamadı; bağlantı yeniden kurulmalı.",
                    retryable = true,
                )
            )
            return
        }
        completeHandshakeIfReady(session)
    }

    private suspend fun onCarStatus(ch: SmartAccessChar, payload: ByteArray, session: Int) {
        val v = verifier
        if (v == null) {
            emit(SmartAccessEventType.StatusRejected, "SAM public key yok; CarStatus doğrulanamadı.")
            return
        }
        val verdict = v.verify(payload)
        if (!verdict.isAccepted) {
            emit(SmartAccessEventType.StatusRejected, "CarStatus reddedildi: ${verdict.rejection!!.name}.")
            return // Doğrulanmayan mesaja ACK yazılmaz.
        }
        _status.value = VerifiedCarStatus(verdict.status!!, verdict.counter!!, clock())
        if (!ack(ch, BleMsg.REQUEST_SAM_APP_STATUS, payload.size, session)) {
            if (isActiveHandshake(session)) {
                failHandshake(
                    HandshakeException(
                        "CarStatus doğrulandı ancak ACK yazılamadı; bağlantı yeniden kurulmalı.",
                        retryable = true,
                    )
                )
            }
            return
        }
        completeHandshakeIfReady(session)
    }

    // ---------------------------------------------------------------- writes

    private fun sendCertificateIfRequested(session: Int) {
        if (!isActiveHandshake(session) || !certificateRequested || certificateSendStarted) return
        val cert = appCertificate ?: return
        certificateSendStarted = true
        launchHandshakeStep(session) {
            sendHlcAwaitingProgress(BleMsg.USER_CERTIFICATE_MSG, cert, BleMsg.REQUEST_USER_CERTIFICATE, session)
            writeIlc(IlcMessage.request(BleMsg.REQUEST_USER_CERTIFICATE), SmartAccessChar.Command, session)
        }
    }

    /** Her bloktan sonra aracın ILc ilerlemesini bekler (ara blok 1, son blok 2). */
    private suspend fun sendHlcAwaitingProgress(command: Int, payload: ByteArray, progress: Int, session: Int) {
        val blocks = HlcCodec.encode(command, payload, mtu = mtu)
        for ((index, block) in blocks.withIndex()) {
            if (!isActiveHandshake(session)) throw CancellationException("El sıkışma bitti.")
            val waiter = HlcProgressWaiter(progress, index == blocks.lastIndex)
            progressWaiter = waiter
            try {
                exclusiveWrite(session) { transport.writeRequest(SmartAccessChar.Command, block) }
                waiter.completer.await()
            } finally {
                if (progressWaiter === waiter) progressWaiter = null
            }
        }
        if (!isActiveHandshake(session)) throw CancellationException("El sıkışma bitti.")
        emit(SmartAccessEventType.Info, "APP→CAR blok=${blocks.size}")
    }

    private suspend fun sendHlc(command: Int, payload: ByteArray, session: Int) {
        val blocks = HlcCodec.encode(command, payload, mtu = mtu)
        exclusiveWrite(session) {
            for (block in blocks) transport.writeRequest(SmartAccessChar.Command, block)
        }
        emit(SmartAccessEventType.Info, "APP→CAR blok=${blocks.size}")
    }

    private suspend fun writeIlc(message: IlcMessage, ch: SmartAccessChar, session: Int) {
        val bytes = IlcCodec.encode(message)
        exclusiveWrite(session) { transport.writeRequest(ch, bytes) }
    }

    private suspend fun ack(ch: SmartAccessChar, pendingCommand: Int, length: Int, session: Int): Boolean = try {
        writeIlc(IlcMessage.complete(pendingCommand, length), ch, session)
        true
    } catch (e: CancellationException) {
        throw e
    } catch (_: Throwable) {
        if (session == epoch) emit(SmartAccessEventType.ProtocolError, "Error sending Ack.")
        false
    }

    private suspend fun exclusiveWrite(session: Int, body: suspend () -> Unit) = writeMutex.withLock {
        // Kilit beklenirken bağlantı değiştiyse eski baytlar yeni oturuma yazılmaz.
        if (session != epoch) throw BleTransportException("Bağlantı oturumu değişti.")
        body()
    }

    private fun isActiveHandshake(session: Int): Boolean =
        session == epoch && state.value == SmartAccessState.Handshaking

    private fun launchHandshakeStep(session: Int, step: suspend () -> Unit) {
        sessionJobs += scope.launch {
            try {
                step()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                if (session == epoch) failHandshake(e)
            }
        }
    }

    // ---------------------------------------------------------------- state

    private fun adoptSamKey(key: ByteArray, notify: Boolean) {
        // Sayaç koruması anahtara bağlıdır; yeni anahtar baştan sayar.
        verifier = CarStatusVerifier(key)
        samKey = key.copyOf()
        if (notify) {
            emit(SmartAccessEventType.SamKeyLearned, "SAM public key öğrenildi; sabitlendi.")
            onSamPublicKeyLearned(key.copyOf())
        }
    }

    /**
     * Hazır sayılmak için araç hem challenge'ımızı imzalamış hem de imzalı,
     * sayaçlı bir CarStatus göndermiş olmalıdır.
     */
    private fun completeHandshakeIfReady(session: Int) {
        if (!isActiveHandshake(session) || !carAuthenticatedValue || _status.value == null) return
        handshake?.complete(Unit)
    }

    private fun failHandshake(error: Throwable) {
        handshake?.completeExceptionally(error)
    }

    private fun onLinkState(link: BleLinkState) {
        // Kuyrukta kalmış eski bir kopma olayı yeni bağlantıyı düşürmesin.
        if (link != BleLinkState.Disconnected || !linkEstablished ||
            transport.linkState.value != BleLinkState.Disconnected
        ) return
        linkEstablished = false
        if (state.value.isInactive) return
        emit(SmartAccessEventType.Warning, "Bağlantı koptu.")
        failWaiters(CommandFailedException("Bağlantı koptu. Sonuç BELİRSİZ, otomatik tekrar yok."))
        failHandshake(HandshakeException("Bağlantı koptu.", retryable = true))
        cancelSession()
        setState(SmartAccessState.Disconnected)
    }

    private fun failWaiters(error: Throwable) {
        challengeWaiter?.completeExceptionally(error)
        ackWaiter?.completeExceptionally(error)
        progressWaiter?.completer?.completeExceptionally(error)
    }

    private suspend fun teardown(error: Throwable) = withContext(NonCancellable) {
        linkEstablished = false
        failWaiters(error)
        failHandshake(error)
        cancelSession()
        try {
            transport.disconnect()
        } catch (_: Throwable) {
            // Kapatma hatası yutulur; yeniden deneme yok.
        }
    }

    private fun cancelSession() {
        sessionJobs.forEach { it.cancel() }
        sessionJobs.clear()
        cmdReasm.reset()
        statusReasm.reset()
    }

    private fun resetSession() {
        epoch++
        linkEstablished = false
        _status.value = null
        carAuthenticatedValue = false
        handshake = null
        appCertificate = null
        certificateRequested = false
        certificateSendStarted = false
        signedChallengeRequested = false
        challengeAnswerStarted = false
        progressWaiter = null
        pendingCarChallenge = null
        ownChallenge = null
        mtu = BleGatt.ATT_MTU
        cmdReasm = HlcReassembler()
        statusReasm = HlcReassembler()
    }

    private fun setState(s: SmartAccessState) {
        _state.value = s
    }

    private fun emit(type: SmartAccessEventType, message: String) {
        _lastEvent.value = SmartAccessEvent(type, message, clock())
    }
}

package dev.opento66.wear.core.controller

import dev.opento66.wear.core.ble.BleProtocolException
import dev.opento66.wear.core.ble.BleTransportException
import dev.opento66.wear.core.ble.CarCommand
import dev.opento66.wear.core.ble.CarStatus
import dev.opento66.wear.core.ble.CommandApproval
import dev.opento66.wear.core.ble.CommandRejectedException
import dev.opento66.wear.core.ble.CommandRejection
import dev.opento66.wear.core.ble.HandshakeException
import dev.opento66.wear.core.ble.LinkWait
import dev.opento66.wear.core.ble.RememberedCar
import dev.opento66.wear.core.ble.SmartAccessController
import dev.opento66.wear.core.ble.SmartAccessState
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Ekranın gösterdiği tek araç bağlantısı durumu. El sıkışma aşamaları ekrana
 * taşınmaz; hepsi [Connecting] sayılır.
 */
sealed interface CarLinkPhase {
    data object Off : CarLinkPhase
    data object Connecting : CarLinkPhase
    data object Away : CarLinkPhase

    /** Yalnızca uygulama öndeyken ve araçtan taze durum gelirken verilir. */
    data object Ready : CarLinkPhase

    /** Kendiliğinden yeniden denemek çözmez (ör. araç anahtarı uyuşmuyor). */
    data class Blocked(val message: String) : CarLinkPhase
}

enum class CommandOutcome {
    /** Aracın imzalı durumu istenen sonucu gösterdi. */
    Confirmed,

    /** Araç komutu aldı ama sonuç durumdan görülmedi. */
    Accepted,
}

/**
 * Araç bağlantısını kullanıcı düğmeye basmadan açık tutar.
 *
 * - Uygulama öndeyken aracı arar, koparsa yeniden bağlanır.
 * - Arka planda bilinen aracı menzile girene kadar bekler, oturumu hazırlar ve
 *   durum bildirimini susturur.
 * - Komut yalnızca kullanıcının dokunuşuyla ve bir kez gider; kendiliğinden
 *   hiçbir komut göndermez.
 *
 * [parentScope] denetleyicininkiyle aynı tek şeritli scope olmalıdır.
 */
class CarLink(
    private val car: SmartAccessController,
    parentScope: CoroutineScope,
    private val loadCar: suspend () -> RememberedCar?,
    private val saveCar: suspend (RememberedCar) -> Unit,
    private val reportCertificate: suspend (worked: Boolean) -> Unit = {},
    private val timing: Timing = Timing(),
    private val clock: () -> Long = System::currentTimeMillis,
) {
    data class Timing(
        /** Dokunuştan sonra komutun gidebileceği en uzun süre (telefondakiyle aynı). */
        val sendWindowMs: Long = 20_000,
        /** Araç bağlıyken yaklaşık 0,8 saniyede bir durum yollar. */
        val freshStatusMs: Long = 3_000,
        val resumeMs: Long = 1_500,
        val knownCarMs: Long = 6_000,
        val retryMs: Long = 1_000,
        /** Gerçek araçta kilit ~1,5 sn, bagajın kapanması ~6 sn sonra görünür. */
        val lockEffectMs: Long = 4_000,
        val trunkEffectMs: Long = 10_000,
        val backgroundConnects: Int = 3,
        val pollMs: Long = 50,
    )

    private enum class Mode { Off, Background, Foreground }

    private data class Conditions(
        val isAllowed: Boolean = false,
        val isForeground: Boolean = false,
        val staysConnected: Boolean = true,
        val attempt: Int = 0,
    ) {
        val mode: Mode
            get() = when {
                !isAllowed -> Mode.Off
                isForeground -> Mode.Foreground
                staysConnected -> Mode.Background
                else -> Mode.Off
            }
    }

    private val lane = parentScope.coroutineContext.minusKey(Job)
    private val scope = CoroutineScope(
        parentScope.coroutineContext + SupervisorJob(parentScope.coroutineContext[Job])
    )
    private val conditions = MutableStateFlow(Conditions())
    private var runner: Job? = null
    private var isSending = false
    private var knowsCar = false
    private var backgroundGaveUp = false

    private val _phase = MutableStateFlow<CarLinkPhase>(CarLinkPhase.Off)
    val phase: StateFlow<CarLinkPhase> = _phase.asStateFlow()

    private val _needsKeepAlive = MutableStateFlow(false)

    /**
     * Uygulama ekranda değilken bağlantıyı yaşatacak bir servis gerekir mi?
     * Bilinen araç yoksa, kullanıcı kapattıysa veya arka plan denemeleri
     * bittiyse `false` olur. Uygulama öndeyken de, kapandığında gerekecekse `true`.
     */
    val needsKeepAlive: StateFlow<Boolean> = _needsKeepAlive.asStateFlow()

    /** Oturum, sertifika ve Bluetooth hazır mı? Değilse radyo hiç açılmaz. */
    fun setAllowed(value: Boolean) = conditions.update { it.copy(isAllowed = value) }
    fun setForeground(value: Boolean) = conditions.update { it.copy(isForeground = value) }

    /** Uygulama kapalıyken de araç yakınında bağlansın mı? */
    fun setStaysConnected(value: Boolean) = conditions.update { it.copy(staysConnected = value) }

    fun start() {
        if (runner != null) return
        runner = scope.launch {
            var previous: Conditions? = null
            var worker: Job? = null
            conditions.collect { next ->
                if (next.isForeground) backgroundGaveUp = false
                updateKeepAlive()
                val isRestart = next.attempt != previous?.attempt
                if (!isRestart && next.mode == previous?.mode) return@collect
                previous = next
                worker?.cancelAndJoin()
                enter(next.mode, isRestart)
                worker = if (next.mode == Mode.Off) null else launch { hold(next.mode) }
            }
        }
    }

    suspend fun stop() = withContext(lane) {
        runner?.cancelAndJoin()
        runner = null
        _needsKeepAlive.value = false
        car.disconnect()
    }

    private fun updateKeepAlive() {
        val now = conditions.value
        _needsKeepAlive.value = now.isAllowed && now.staysConnected && knowsCar &&
            (now.isForeground || !backgroundGaveUp)
    }

    // ---------------------------------------------------------------- connection

    private suspend fun enter(mode: Mode, isRestart: Boolean) {
        // Gönderilmekte olan komut yarım bırakılmaz.
        car.state.first { it != SmartAccessState.CommandInFlight }
        when (mode) {
            Mode.Off -> {
                car.disconnect()
                _phase.value = CarLinkPhase.Off
            }
            Mode.Background -> {
                // Dönüşte eski kilit durumu bir an bile güncel gibi görünmesin.
                _phase.value = CarLinkPhase.Connecting
                if (car.state.value == SmartAccessState.Ready) car.pauseStatus() else car.disconnect()
            }
            Mode.Foreground -> {
                if (!isRestart && car.state.value == SmartAccessState.Ready && resumesSession()) {
                    _phase.value = CarLinkPhase.Ready
                    return
                }
                _phase.value = CarLinkPhase.Connecting
                car.disconnect()
            }
        }
    }

    /** Arka planda bekletilen oturum gerçekten yaşıyor mu? */
    private suspend fun resumesSession(): Boolean {
        val since = clock()
        if (!car.resumeStatus()) return false
        return sees(since, timing.resumeMs) { true }
    }

    private suspend fun hold(mode: Mode) {
        keepConnected(mode)
        // Buraya yalnızca vazgeçilince gelinir; iptal edilen iş dönmez.
        if (mode == Mode.Background) {
            backgroundGaveUp = true
            updateKeepAlive()
        }
    }

    private suspend fun keepConnected(mode: Mode) {
        var triesKnownCar = true
        var backgroundConnects = timing.backgroundConnects
        while (true) {
            currentCoroutineContext().ensureActive()
            if (car.state.value.isInactive) {
                val known = loadCar()
                knowsCar = known != null
                updateKeepAlive()
                if (mode == Mode.Background) {
                    // Menzil kenarında kopup bağlanma pili bitirmesin.
                    if (known == null || backgroundConnects <= 0) return
                    backgroundConnects--
                }
                val usesKnownCar = known != null && (triesKnownCar || mode == Mode.Background)
                try {
                    connect(mode, known, usesKnownCar)
                } catch (_: CancellationException) {
                    currentCoroutineContext().ensureActive()
                    return // Bağlantıyı başkası kesti; iş iptal edilmediyse vazgeçilmiş sayılır.
                } catch (e: BleProtocolException) {
                    if (e is HandshakeException) reportCertificate(false)
                    if (!e.retryable) {
                        _phase.value = CarLinkPhase.Blocked(e.message.orEmpty())
                        return
                    }
                    if (e is BleTransportException) _phase.value = CarLinkPhase.Away
                    triesKnownCar = !triesKnownCar
                    // Bilinen araca ulaşılamadıysa beklemeden tara.
                    if (!usesKnownCar || mode == Mode.Background) delay(timing.retryMs)
                    continue
                } catch (_: Throwable) {
                    return
                }
                reportCertificate(true)
                car.connectedCar?.let {
                    saveCar(it)
                    knowsCar = true
                    updateKeepAlive()
                }
                if (mode == Mode.Background) car.pauseStatus() else _phase.value = CarLinkPhase.Ready
            }
            car.state.first { it.isInactive }
            triesKnownCar = true
            _phase.value = CarLinkPhase.Connecting
        }
    }

    private suspend fun connect(mode: Mode, known: RememberedCar?, usesKnownCar: Boolean) {
        if (!usesKnownCar || known == null) {
            // Kayıtlı araç yoksa bu, kod girilen ilk eşleşme olabilir.
            car.connect(name = known?.name, allowsPairing = known == null)
            return
        }
        car.connect(
            deviceId = known.deviceId,
            name = known.name,
            wait = if (mode == Mode.Background) LinkWait.UntilInRange else LinkWait.Milliseconds(timing.knownCarMs),
        )
    }

    /** Arka planda uyanınca süren el sıkışma bitene kadar (en çok 8 sn) bekler. */
    suspend fun settle() {
        val deadline = clock() + 8_000
        do {
            delay(200)
        } while (isHandshaking() && clock() < deadline)
    }

    private fun isHandshaking(): Boolean = when (car.state.value) {
        SmartAccessState.Discovering,
        SmartAccessState.NegotiatingMtu,
        SmartAccessState.Subscribing,
        SmartAccessState.Handshaking,
        SmartAccessState.CommandInFlight,
        -> true
        else -> false
    }

    // ---------------------------------------------------------------- command

    /**
     * Tek dokunuş: bağlantı kurulmamışsa bekler, komutu BİR kez gönderir ve
     * sonucu aracın imzalı durumundan doğrular. Çağıran iptal edilirse henüz
     * yazılmamış komut gönderilmez.
     */
    suspend fun send(command: CarCommand): CommandOutcome {
        val tappedAt = clock()
        return withContext(lane) {
            if (isSending) {
                throw CommandRejectedException(CommandRejection.Busy, "Önceki komut henüz bitmedi.")
            }
            isSending = true
            try {
                sendOnce(command, tappedAt)
            } finally {
                isSending = false
            }
        }
    }

    private suspend fun sendOnce(command: CarCommand, tappedAt: Long): CommandOutcome {
        if (phase.value is CarLinkPhase.Blocked) restart()
        waitUntilReady(tappedAt)
        val sentAt = clock()
        car.sendCommand(command.code, CommandApproval(userConfirmed = true, safeConditionConfirmed = true))
        if (command == CarCommand.CarStart) return CommandOutcome.Accepted
        val window = if (command == CarCommand.TrunkOpen || command == CarCommand.TrunkClose) {
            timing.trunkEffectMs
        } else {
            timing.lockEffectMs
        }
        return if (sees(sentAt, window) { command.isDone(it) }) CommandOutcome.Confirmed else CommandOutcome.Accepted
    }

    private suspend fun waitUntilReady(tappedAt: Long) {
        var silentSince: Long? = null
        while (true) {
            currentCoroutineContext().ensureActive()
            // Uygulamadan çıkıldıysa veya dokunuşun üzerinden zaman geçtiyse komut
            // kendiliğinden gitmez: kapının sonradan açılması beklenmedik olurdu.
            if (conditions.value.mode != Mode.Foreground || clock() - tappedAt !in 0..timing.sendWindowMs) {
                throw CommandRejectedException(
                    CommandRejection.NotReady,
                    "Araca bağlanılamadı. Komut gönderilmedi.",
                )
            }
            (phase.value as? CarLinkPhase.Blocked)?.let {
                throw CommandRejectedException(CommandRejection.NotReady, it.message)
            }

            val now = clock()
            val since = silentSince
            if (car.state.value != SmartAccessState.Ready) {
                silentSince = null
            } else if (car.status.value?.isFresh(now, timing.freshStatusMs) == true) {
                return
            } else if (since != null && now - since > timing.resumeMs) {
                restart()
                silentSince = null
            } else {
                silentSince = since ?: now
            }
            delay(timing.pollMs)
        }
    }

    private fun restart() {
        _phase.value = CarLinkPhase.Connecting
        conditions.update { it.copy(attempt = it.attempt + 1) }
    }

    private suspend fun sees(since: Long, window: Long, condition: (CarStatus) -> Boolean): Boolean {
        while (clock() - since <= window && !car.state.value.isInactive) {
            val latest = car.status.value
            if (latest != null && latest.receivedAtMs >= since && condition(latest.status)) return true
            delay(timing.pollMs)
        }
        return false
    }
}

/** Komutun sonucu imzalı durumda görülüyor mu? Motor için güvenilir bir işaret yok. */
private fun CarCommand.isDone(status: CarStatus): Boolean = when (this) {
    CarCommand.DoorClose -> status.isLocked == true
    CarCommand.DoorOpen -> status.isLocked == false
    CarCommand.TrunkOpen -> status.isTrunkOpen
    CarCommand.TrunkClose -> !status.isTrunkOpen
    CarCommand.CarStart -> false
}

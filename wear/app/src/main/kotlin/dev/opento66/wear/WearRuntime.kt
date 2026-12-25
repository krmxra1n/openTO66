package dev.opento66.wear

import android.content.ComponentName
import android.content.Context
import android.os.PowerManager
import android.os.VibrationEffect
import android.os.Vibrator
import androidx.wear.watchface.complications.datasource.ComplicationDataSourceUpdateRequester
import com.google.android.gms.wearable.MessageEvent
import dev.opento66.wear.core.ble.CarCommand
import dev.opento66.wear.core.ble.SmartAccessController
import dev.opento66.wear.core.ble.SmartAccessState
import dev.opento66.wear.core.controller.CarLink
import dev.opento66.wear.core.controller.CommandOutcome
import dev.opento66.wear.core.controller.WatchCertificateStatus
import dev.opento66.wear.core.controller.WatchController
import dev.opento66.wear.core.controller.WatchLinkStatus
import dev.opento66.wear.core.controller.WatchNotice
import dev.opento66.wear.core.controller.WatchUiState
import dev.opento66.wear.core.presentation.FaceSnapshot
import dev.opento66.wear.core.presentation.FaceStore
import dev.opento66.wear.core.presentation.WatchTexts
import dev.opento66.wear.core.storage.WatchStateStore
import dev.opento66.wear.face.BatteryComplicationService
import dev.opento66.wear.face.FacePrefsSlot
import dev.opento66.wear.keystore.KeystoreWatchKeyStore
import dev.opento66.wear.storage.KeystoreSecureBlobStore
import dev.opento66.wear.transport.AndroidBleTransport
import dev.opento66.wear.transport.BluetoothAvailability
import dev.opento66.wear.transport.WearDataLayerLink
import dev.opento66.wear.ui.KeyObstacle
import dev.opento66.wear.ui.ScreenActions
import dev.opento66.wear.ui.ScreenState
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Uygulamanın tek bağımlılık grafiği ve ekranın gözlemlediği durum.
 * Token, sertifika ve anahtar değerleri buraya hiç gelmez.
 *
 * Kendi durumu ana iş parçacığındadır; araç sınıfları tek sıralı [carDispatcher]
 * üzerinde çalışır.
 */
class WearRuntime(context: Context) : ScreenActions {
    private val appContext = context.applicationContext
    private val main = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val carDispatcher = Dispatchers.Default.limitedParallelism(1)
    private val carScope = CoroutineScope(SupervisorJob() + carDispatcher)

    private val demo = DebugHooks.demo
    private val link = WearDataLayerLink(appContext)
    private val keys = KeystoreWatchKeyStore()
    private val radio = AndroidBleTransport(appContext)
    private val controller = WatchController(
        link = link,
        keys = keys,
        store = WatchStateStore(demo?.blobs ?: KeystoreSecureBlobStore(appContext)),
        parentScope = CoroutineScope(SupervisorJob() + Dispatchers.Default),
    )
    private val car = SmartAccessController(
        transport = demo?.transport ?: radio,
        signer = keys,
        certificateProvider = { controller.activeCertificate() },
        bluetoothProvider = { controller.carBluetooth() },
        parentScope = carScope,
        samPublicKeyProvider = { controller.samPublicKeyForBle() },
        onSamPublicKeyLearned = { controller.recordSamPublicKey(it) },
    )
    private val carLink = CarLink(
        car = car,
        parentScope = carScope,
        loadCar = { controller.rememberedCar() },
        saveCar = { controller.rememberCar(it) },
        reportCertificate = { controller.reportCertificate(it) },
    )
    private val face = FaceStore(FacePrefsSlot(appContext))
    private val prefs = appContext.getSharedPreferences("runtime", Context.MODE_PRIVATE)
    private val vibrator = appContext.getSystemService(Vibrator::class.java)
    private val wakeLock = appContext.getSystemService(PowerManager::class.java)
        .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "opento66:arac")
        .apply { setReferenceCounted(false) }

    private val _screen = MutableStateFlow(ScreenState(staysConnected = staysConnected()))
    val screen: StateFlow<ScreenState> = _screen.asStateFlow()

    /** Uygulama ekranda değilken bağlantıyı yaşatacak servis gerekiyor mu? */
    val needsKeepAlive: StateFlow<Boolean> get() = carLink.needsKeepAlive

    /** Açılışta (yeniden başlatma) servisi çalıştırmaya değer mi? Bilinen bir araç görülmüş olmalı. */
    val keepAliveWanted: Boolean get() = staysConnected() && prefs.getBoolean(CAR_KNOWN, false)

    private var started = false
    private var bluetooth = BluetoothAvailability.Unknown
    private var isActive = false
    private var wantsKeys = false
    private var commandJob: Job? = null
    private var messageJob: Job? = null
    private var climateFollowUp: Job? = null
    private var settleJob: Job? = null
    private var leaveJob: Job? = null
    private var isManualRefresh = false
    private var lastRefreshMs = 0L

    /** Yinelenebilir; herhangi bir iş parçacığından çağrılabilir. */
    fun start() {
        main.launch {
            if (started) return@launch
            started = true
            observe(carLink.phase) { publish { copy(phase = it) } }
            observe(car.status) { publish { copy(carStatus = it?.status) } }
            observe(car.state) {
                // Arka planda bağlantı kurulunca el sıkışma, kopunca yeni bekleme isteği
                // sistem saati yeniden uyutmadan bitsin.
                if (!isActive && (it == SmartAccessState.Discovering || it == SmartAccessState.Disconnected)) {
                    holdUntilCarSettles()
                }
            }
            // Örnek oturumda araç yerine `DemoCar` konuşur.
            observe(radio.availability) {
                bluetooth = if (demo?.transport != null) BluetoothAvailability.Ready else it
                publish { this }
                updateCarPermission()
            }
            observe(controller.state, ::watchChanged)
            observe(carLink.needsKeepAlive) {
                if (!it) return@observe
                prefs.edit().putBoolean(CAR_KNOWN, true).apply()
                if (isActive) CarLinkService.start(appContext)
            }
            val stays = staysConnected()
            carScope.launch { carLink.setStaysConnected(stays) }
            controller.start()
            carScope.launch { carLink.start() }
        }
    }

    fun setForeground(value: Boolean) {
        start()
        isActive = value
        leaveJob?.cancel()
        if (value) {
            carScope.launch { carLink.setForeground(true) }
            radio.refreshAvailability()
            refreshConnection()
            refreshIfStale()
            if (carLink.needsKeepAlive.value) CarLinkService.start(appContext)
        } else {
            leaveJob = main.launch {
                waitForPairingScreen()
                carScope.launch { carLink.setForeground(false) }
                holdUntilCarSettles()
            }
        }
    }

    /**
     * Eşleştirme kodu sistemin kendi ekranında girilir ve uygulamayı arkaya atar;
     * bu çıkış sayılsaydı ilk eşleşme kod yazılırken kesilirdi.
     */
    private suspend fun waitForPairingScreen() {
        if (!radio.isPairing) return
        withTimeoutOrNull(PAIRING_MS) { while (radio.isPairing) delay(250) }
        // Kod ekranı kapanıp uygulama öne dönene kadar.
        delay(RETURN_MS)
    }

    /** İzin verildi ya da reddedildi. */
    fun refreshBluetooth() = radio.refreshAvailability()

    /** Süreci uyandıran telefon mesajı. */
    fun receive(event: MessageEvent) = link.receive(event)

    private fun refreshConnection() {
        main.launch {
            try {
                link.refreshConnection()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Throwable) {
                // Bağlantı yokluğu normaldir; denetleyici kendi durumunu yönetir.
            }
        }
    }

    private fun holdUntilCarSettles() {
        wakeLock.acquire(WAKE_MS)
        settleJob?.cancel()
        settleJob = main.launch {
            withContext(carDispatcher) { carLink.settle() }
            if (wakeLock.isHeld) wakeLock.release()
        }
    }

    private fun <T> observe(flow: Flow<T>, apply: (T) -> Unit) {
        main.launch { flow.collect { apply(it) } }
    }

    private fun publish(change: ScreenState.() -> ScreenState) {
        _screen.update {
            val next = it.change()
            next.copy(keyObstacle = obstacle(next.watch))
        }
    }

    private fun obstacle(watch: WatchUiState): KeyObstacle? = when (bluetooth) {
        BluetoothAvailability.Unauthorized -> KeyObstacle(
            KeyObstacle.Icon.Permission,
            "Bluetooth izni kapalı",
            action = KeyObstacle.Action.GrantBluetooth,
        )
        BluetoothAvailability.PoweredOff -> KeyObstacle(KeyObstacle.Icon.Warning, "Bluetooth kapalı")
        BluetoothAvailability.Unsupported -> KeyObstacle(KeyObstacle.Icon.Warning, "Bu saatte Bluetooth yok")
        BluetoothAvailability.Unknown, BluetoothAvailability.Ready -> WatchTexts.keyObstacle(watch)?.let {
            KeyObstacle(
                KeyObstacle.Icon.Phone,
                it,
                action = KeyObstacle.Action.RetryCertificate
                    .takeIf { watch.hasSession && watch.certificateStatus == WatchCertificateStatus.Failed },
            )
        }
    }

    private fun watchChanged(next: WatchUiState) {
        val previous = _screen.value.watch
        publish { copy(watch = next) }
        updateCarPermission()
        updateFace(previous.hasSession)
        showKeysIfWanted()
        if (previous.hasSession && !next.hasSession) {
            // Oturum silinince bellekteki SAM pini de unutulur.
            prefs.edit().remove(CAR_KNOWN).apply()
            publish { copy(showsKeys = false) }
            carScope.launch { car.forgetCar() }
        }
        if (previous.link != WatchLinkStatus.Connected && next.link == WatchLinkStatus.Connected) refreshIfStale()
        if (next.noticeId != previous.noticeId && isManualRefresh) {
            isManualRefresh = false
            if (next.notice == WatchNotice.SendFailed || next.notice == WatchNotice.PhoneNotResponding) {
                showRefreshFailure()
            }
        }
    }

    private fun updateCarPermission() {
        val watch = _screen.value.watch
        val allowed = watch.hasSession &&
            watch.hasCarBluetooth &&
            watch.certificateStatus == WatchCertificateStatus.Available &&
            (bluetooth == BluetoothAvailability.Ready || bluetooth == BluetoothAvailability.Unknown)
        carScope.launch { carLink.setAllowed(allowed) }
    }

    private fun updateFace(hadSession: Boolean) {
        val watch = _screen.value.watch
        val changed = if (watch.hasSession) {
            val vehicle = watch.vehicle ?: return
            val updatedAtMs = WatchTexts.dataTimeMs(watch) ?: return
            face.save(FaceSnapshot.of(vehicle, updatedAtMs))
        } else {
            // Açılışta oturum henüz okunmamıştır; yalnızca çıkışta silinir.
            if (!hadSession) return
            face.save(null)
        }
        if (changed) {
            ComplicationDataSourceUpdateRequester
                .create(appContext, ComponentName(appContext, BatteryComplicationService::class.java))
                .requestUpdateAll()
        }
    }

    /** Kapalı uygulama kadrandan açılınca oturum az sonra okunur. */
    override fun openKeys() {
        wantsKeys = true
        showKeysIfWanted()
    }

    private fun showKeysIfWanted() {
        if (!wantsKeys || !_screen.value.watch.hasSession) return
        wantsKeys = false
        publish { copy(showsKeys = true) }
    }

    override fun closeKeys() {
        wantsKeys = false
        publish { copy(showsKeys = false) }
        commandJob?.cancel()
        show(null)
    }

    override fun send(command: CarCommand) {
        if (_screen.value.running != null) return
        publish { copy(running = command, done = null) }
        show(null)
        vibrate(VibrationEffect.EFFECT_CLICK)
        commandJob = main.launch {
            try {
                val outcome = withContext(carDispatcher) { carLink.send(command) }
                val result = WatchTexts.commandResult(outcome, command)
                publish { copy(running = null) }
                if (outcome == CommandOutcome.Confirmed || command == CarCommand.CarStart) showDone(command)
                show(result)
                vibrate(if (result == null || command == CarCommand.CarStart) SUCCESS else FAILURE)
            } catch (e: Throwable) {
                publish { copy(running = null) }
                ensureActive()
                show(WatchTexts.commandFailure(e))
                vibrate(FAILURE)
            }
        }
    }

    private fun showDone(command: CarCommand) {
        publish { copy(done = command) }
        main.launch {
            delay(DONE_MS)
            if (_screen.value.done == command) publish { copy(done = null) }
        }
    }

    private fun show(message: String?) {
        messageJob?.cancel()
        publish { copy(commandMessage = message) }
        if (message == null) return
        messageJob = main.launch {
            delay(MESSAGE_MS)
            publish { copy(commandMessage = null) }
        }
    }

    private fun vibrate(effect: Int) {
        vibrator?.vibrate(VibrationEffect.createPredefined(effect))
    }

    /** İzin isteği ekran ister; onu `MainActivity` yapar. */
    override fun resolve(action: KeyObstacle.Action) {
        if (action == KeyObstacle.Action.RetryCertificate) controller.retryCertificate()
    }

    override fun setStaysConnected(value: Boolean) {
        prefs.edit().putBoolean(STAYS_OFF, !value).apply()
        publish { copy(staysConnected = value) }
        carScope.launch { carLink.setStaysConnected(value) }
    }

    private fun staysConnected() = !prefs.getBoolean(STAYS_OFF, false)

    override fun refresh() {
        isManualRefresh = true
        publish { copy(refreshFailure = null) }
        requestRefresh()
    }

    private fun refreshIfStale() {
        val watch = _screen.value.watch
        val now = System.currentTimeMillis()
        if (!isActive || !watch.hasSession || watch.link != WatchLinkStatus.Connected || watch.refreshing) return
        if (now - (WatchTexts.dataTimeMs(watch) ?: 0) <= STALE_MS || now - lastRefreshMs <= STALE_MS) return
        requestRefresh()
    }

    private fun requestRefresh() {
        lastRefreshMs = System.currentTimeMillis()
        controller.requestRefresh()
    }

    private fun showRefreshFailure() {
        publish { copy(refreshFailure = "Telefona ulaşılamadı") }
        main.launch {
            delay(MESSAGE_MS)
            publish { copy(refreshFailure = null) }
        }
    }

    /** Yerel veri, telefon aynı türde yanıt verince silinir. */
    override fun deleteWatchData() = controller.requestDeleteCarData()

    override fun setClimate(on: Boolean, targetC: Int) {
        vibrate(VibrationEffect.EFFECT_CLICK)
        controller.requestClimate(on, targetC)
        followClimate()
    }

    override fun climateShown() {
        if (_screen.value.watch.climate?.isOn == null) requestRefresh()
    }

    /**
     * Araç klimayı bir iki dakikada uygulayabilir. Telefon uygulaması arkada
     * uyuyorsa kendisi haber veremez; saat açıkken durumu birkaç kez okur.
     */
    private fun followClimate() {
        climateFollowUp?.cancel()
        climateFollowUp = main.launch {
            for (seconds in listOf(10L, 20L, 30L, 45L)) {
                delay(seconds * 1_000)
                if (!isActive || _screen.value.watch.climate?.isPending != true) break
                requestRefresh()
            }
        }
    }

    private companion object {
        const val STAYS_OFF = "background-link-off.v1"
        const val CAR_KNOWN = "car-known.v1"

        /** Bundan eski araç verisi uygulama açılınca kendiliğinden yenilenir. */
        const val STALE_MS = 60_000L
        const val MESSAGE_MS = 4_000L
        const val DONE_MS = 1_400L
        const val WAKE_MS = 15_000L
        const val PAIRING_MS = 45_000L
        const val RETURN_MS = 3_000L
        const val SUCCESS = VibrationEffect.EFFECT_HEAVY_CLICK
        const val FAILURE = VibrationEffect.EFFECT_DOUBLE_CLICK
    }
}

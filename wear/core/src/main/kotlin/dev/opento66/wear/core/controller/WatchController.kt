package dev.opento66.wear.core.controller

import dev.opento66.wear.core.ble.CarBluetooth
import dev.opento66.wear.core.ble.CertificateDates
import dev.opento66.wear.core.ble.EcdsaP256
import dev.opento66.wear.core.ble.RememberedCar
import dev.opento66.wear.core.keystore.WatchKeyStore
import dev.opento66.wear.core.model.WatchClimate
import dev.opento66.wear.core.model.WatchTokens
import dev.opento66.wear.core.model.WatchVehicleData
import dev.opento66.wear.core.protocol.WatchMessageType
import dev.opento66.wear.core.protocol.WatchWireValidation
import dev.opento66.wear.core.protocol.WireMessage
import dev.opento66.wear.core.storage.PersistedWatchState
import dev.opento66.wear.core.storage.WatchStateStore
import dev.opento66.wear.core.transport.WatchLink
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlin.math.abs

/**
 * Saat tarafındaki oturum çekirdeği.
 *
 * Sorumlulukları:
 * - P-256 public key'i yalnızca oturum varken telefona ilan etmek ve gelen
 *   247 baytlık sertifikayı güvenli depoya almak,
 * - `initialContext` / `signOutContext` / `jwt` / `deleteCarData` mesajlarını
 *   uygulamak; oturum verisini UI'a sızdırmadan saklamak,
 * - `refreshDeviceInfo` / `jwt` / `deleteCarData` / `climate` isteklerini
 *   göndermek, 7–10 arası bilinmeyen aksiyonları araç komutuna çevirmemek.
 *
 * Bu sınıf BLE bağlantısı, araç imzası veya UI içermez.
 */
class WatchController(
    private val link: WatchLink,
    private val keys: WatchKeyStore,
    private val store: WatchStateStore,
    parentScope: CoroutineScope,
    private val clock: () -> Long = System::currentTimeMillis,
    // Kapalı telefon uygulaması bu istekle açılır; oturumu yükleyip yanıt
    // vermesi açık olana göre daha uzun sürer.
    private val refreshTimeoutMs: Long = 25_000,
    private val certificateTimeoutMs: Long = 120_000,
    private val climateTimeoutMs: Long = 30_000,
) {
    private val rootJob = SupervisorJob(parentScope.coroutineContext[Job])
    private val work = CoroutineScope(parentScope.coroutineContext + rootJob)
    private val mutex = Mutex()

    private val _state = MutableStateFlow(
        WatchUiState(link = link.connection.value)
    )
    val state: StateFlow<WatchUiState> = _state.asStateFlow()

    private var started = false
    private var data = PersistedWatchState()
    private var publicKeyHex: String? = null
    private var certificateStatus: WatchCertificateStatus = WatchCertificateStatus.None
    private var lastUpdatedAtMs: Long? = null
    private var refreshing = false
    private var refreshTimeout: Job? = null
    private var certificateTimeout: Job? = null
    /** Araca en son verilen sertifika; [reportCertificate] onun içindir. */
    private var handedOutCertificate: String? = null
    /** Telefon yanıtlayana kadar ekranda gösterilen istek. */
    private var climateRequest: WatchClimate? = null
    private var climateFailed = false
    private var climateTimeout: Job? = null
    private var hasReportedKey = false

    fun start() {
        if (started) return
        started = true
        work.launch {
            try {
                runLoop()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Throwable) {
                mutex.withLock { publishLocked(notice = WatchNotice.StorageFailed) }
            }
        }
    }

    suspend fun stop() {
        started = false
        rootJob.cancelAndJoin()
        try {
            link.stop()
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
            // Durdurma hatası uygulamayı etkilemez.
        }
    }

    /** Telefondan güncel araç bağlamını ister (`refreshDeviceInfo`). */
    fun requestRefresh() {
        if (!started) return
        work.launch { sendRefreshRequest() }
    }

    /**
     * Mesajın ulaşıp ulaşmadığı hemen anlaşılmaz. Bu sürede kilit tutulmaz: araca
     * bağlanmak sertifikayı aynı kilitle okur ve beklememelidir.
     */
    private suspend fun sendRefreshRequest() {
        val request = mutex.withLock {
            if (!data.hasSession || refreshing) return
            refreshing = true
            publishLocked()
            WireMessage(WatchMessageType.RefreshDeviceInfo, keyInfo = keyInfo())
        }
        val isSent = send(request)
        mutex.withLock {
            if (!isSent) {
                refreshing = false
                publishLocked(notice = WatchNotice.SendFailed)
                return
            }
            hasReportedKey = true
            // Yanıt bu arada gelmiş olabilir.
            if (!refreshing) return
            refreshTimeout?.cancel()
            refreshTimeout = after(refreshTimeoutMs) {
                if (refreshing) {
                    refreshing = false
                    publishLocked(notice = WatchNotice.PhoneNotResponding)
                }
            }
        }
    }

    /**
     * Telefon saatteki anahtarı unutmuş veya hiç öğrenmemiş olabilir: veri taze
     * olsa da her açılışta bir kez bildirilir.
     */
    private suspend fun reportKeyIfNeeded() {
        val isNeeded = mutex.withLock {
            started && !hasReportedKey && certificateStatus == WatchCertificateStatus.Available
        }
        if (isNeeded) sendRefreshRequest()
    }

    /** Telefondan güncel JWT ister; yanıt `jwt` mesajıyla gelir. */
    fun requestJwt() {
        if (!started) return
        work.launch {
            mutex.withLock {
                if (!data.hasSession) return@withLock
                if (!send(WireMessage(WatchMessageType.Jwt))) {
                    publishLocked(notice = WatchNotice.SendFailed)
                }
            }
        }
    }

    /**
     * Araç verisinin silinmesini ister. Telefon aynı türde yanıt verince
     * [handleIncomingLocked] yerel oturum/araç/sertifika verisini temizler.
     */
    fun requestDeleteCarData() {
        if (!started) return
        work.launch {
            mutex.withLock {
                if (!data.hasSession) return@withLock
                if (!send(WireMessage(WatchMessageType.DeleteCarData))) {
                    publishLocked(notice = WatchNotice.SendFailed)
                }
            }
        }
    }

    /**
     * Klima isteğini telefona iletir; telefon komutu buluta bir kez gönderir ve
     * durumu geri yollar. Saat isteği tekrarlamaz.
     */
    fun requestClimate(on: Boolean, targetC: Int) {
        if (!started) return
        work.launch {
            mutex.withLock {
                if (!data.hasSession) return@withLock
                val target = targetC.coerceIn(WatchClimate.targets)
                climateRequest = WatchClimate(isOn = on, targetC = target, isPending = true)
                climateFailed = false
                climateTimeout?.cancel()
                publishLocked()
                val request = WatchClimate.request(on, target)
                if (send(WireMessage(WatchMessageType.Climate, climate = request))) {
                    climateTimeout = after(climateTimeoutMs) {
                        if (climateRequest != null) {
                            climateRequest = null
                            climateFailed = true
                            publishLocked()
                        }
                    }
                } else {
                    climateRequest = null
                    climateFailed = true
                    publishLocked()
                }
            }
        }
    }

    /**
     * Eksik/başarısız sertifikayı yeniden ister. Sertifika zaten varsa veya
     * oturum yoksa hiçbir şey yapmaz. Var olan sertifika asla silinmez.
     */
    fun retryCertificate() {
        if (!started) return
        work.launch {
            mutex.withLock {
                if (!data.hasSession || publicKeyHex == null) return@withLock
                if (certificateStatus == WatchCertificateStatus.Requesting ||
                    certificateStatus == WatchCertificateStatus.Available
                ) {
                    return@withLock
                }
                if (link.connection.value != WatchLinkStatus.Connected) {
                    publishLocked(notice = WatchNotice.SendFailed)
                    return@withLock
                }
                sendPubKeyLocked()
            }
        }
    }

    /**
     * Araç BLE el sıkışması için etkin, geçerli oturum sertifikası. Sertifika
     * saat public key'iyle eşleşmiyorsa veya oturum yoksa null.
     */
    suspend fun activeCertificate(): ByteArray? = mutex.withLock {
        if (!data.hasSession) return@withLock null
        val key = publicKeyHex ?: return@withLock null
        val cert = WatchWireValidation.decodeCertificateBase64(data.certificateBase64)
            ?: return@withLock null
        if (!EcdsaP256.certificateMatchesPublicKey(cert, key)) return@withLock null
        handedOutCertificate = data.certificateBase64
        cert
    }

    /**
     * Araç bağlantısının sonucu. Yenilenen sertifika çalıştıysa yedeği atılır,
     * çalışmadıysa yedeğe dönülür. Yenileme yoksa etkisizdir.
     */
    suspend fun reportCertificate(worked: Boolean): Unit = mutex.withLock {
        val previous = data.previousCertificateBase64 ?: return@withLock
        // Yenisi, eskisiyle süren bir bağlantı sırasında gelmiş olabilir.
        val current = data.certificateBase64?.takeIf { it == handedOutCertificate } ?: return@withLock
        if (!worked && isExpired(previous)) return@withLock
        data = if (worked) {
            data.copy(previousCertificateBase64 = null)
        } else {
            data.copy(
                certificateBase64 = previous,
                previousCertificateBase64 = null,
                rejectedCertificateBase64 = current,
            )
        }
        persistLocked()
    }

    /** Aracı bulup bağlanmak için gereken kimlikler; telefon yollamadıysa null. */
    suspend fun carBluetooth(): CarBluetooth? = mutex.withLock {
        data.bluetooth.takeIf { data.hasSession }
    }

    /** Son bağlanılan araç; oturum silinince unutulur. */
    suspend fun rememberedCar(): RememberedCar? = mutex.withLock {
        data.car.takeIf { data.hasSession }
    }

    suspend fun rememberCar(car: RememberedCar): Unit = mutex.withLock {
        if (!data.hasSession || data.car == car) return@withLock
        data = data.copy(car = car)
        persistLocked()
    }

    /** Önceki araç SAM public key'i (TOFU pinleme); yoksa null. */
    suspend fun samPublicKeyForBle(): ByteArray? = mutex.withLock {
        val hex = data.samPublicKeyHex ?: return@withLock null
        decodeHex(hex)?.takeIf { EcdsaP256.isValidPublicKey(it) }
    }

    /** İlk kullanımda öğrenilen araç SAM public key'ini şifreli duruma yazar. */
    fun recordSamPublicKey(key: ByteArray) {
        if (!EcdsaP256.isValidPublicKey(key)) return
        val hex = toHex(key)
        if (hex.isBlank()) return
        work.launch {
            mutex.withLock {
                if (!data.hasSession || data.samPublicKeyHex == hex) return@withLock
                data = data.copy(samPublicKeyHex = hex)
                persistLocked()
            }
        }
    }

    private suspend fun runLoop() {
        loadInitialStateLocked()
        coroutineScope {
            launch {
                link.connection.collect {
                    onConnection(it)
                    if (it == WatchLinkStatus.Connected) reportKeyIfNeeded()
                }
            }
            launch {
                link.messages.collect { onIncomingSafely(it) }
            }
            launch {
                link.applicationContext.collect { incoming ->
                    if (incoming != null) onIncomingSafely(incoming)
                }
            }
            try {
                link.start()
                link.refreshConnection()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Throwable) {
                mutex.withLock {
                    publishLocked(
                        linkStatus = WatchLinkStatus.Disconnected,
                        notice = WatchNotice.SendFailed,
                    )
                }
            }
            awaitCancellation()
        }
    }

    private suspend fun loadInitialStateLocked() = mutex.withLock {
        val loaded = try {
            store.load()
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
            null
        } ?: PersistedWatchState()
        data = loaded

        val hadKey = try {
            keys.hasKey()
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
            false
        }
        val identity = try {
            keys.ensureKey()
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
            null
        }
        val normalized = WatchWireValidation.normalizePublicKeyHex(identity?.publicKeyHex)

        var notice: WatchNotice? = null
        val hadCertificate = data.hasCertificateData
        publicKeyHex = normalized
        if (normalized == null) {
            data = data.withoutCertificate()
            certificateStatus = WatchCertificateStatus.None
            notice = WatchNotice.KeyUnavailable
            if (hadCertificate) persistLocked()
        } else {
            val certMatches = data.hasSession &&
                data.certificatePublicKeyHex == normalized &&
                WatchWireValidation.isValidCertificateBase64(data.certificateBase64)
            if (hadKey && certMatches) {
                certificateStatus = WatchCertificateStatus.Available
            } else {
                data = data.withoutCertificate()
                certificateStatus = WatchCertificateStatus.None
                if (hadCertificate && !persistLocked()) notice = WatchNotice.StorageFailed
            }
        }
        publishLocked(notice = notice)
    }

    private suspend fun onConnection(status: WatchLinkStatus) = mutex.withLock {
        if (status == WatchLinkStatus.Disconnected &&
            certificateStatus == WatchCertificateStatus.Requesting
        ) {
            // İstek yarı yolda kesildi; yeniden bağlanınca tekrar ilan edilecek.
            certificateStatus = WatchCertificateStatus.None
        }
        publishLocked(linkStatus = status)
        if (status == WatchLinkStatus.Connected) sendPubKeyIfNeededLocked()
    }

    private suspend fun onIncomingSafely(message: WireMessage) {
        try {
            mutex.withLock { handleIncomingLocked(message) }
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
            mutex.withLock { publishLocked(notice = WatchNotice.StorageFailed) }
        }
    }

    private suspend fun handleIncomingLocked(message: WireMessage) {
        when (message.type) {
            WatchMessageType.InitialContext -> handleInitialContextLocked(message)
            WatchMessageType.SignOutContext -> wipeLocked(WatchNotice.SignedOut)
            WatchMessageType.Jwt -> handleJwtLocked(message)
            WatchMessageType.WatchCertShared -> handleCertificateLocked(message)
            WatchMessageType.Climate -> handleClimateLocked(message)
            WatchMessageType.DeleteCarData -> wipeLocked(WatchNotice.DataDeleted)
            WatchMessageType.Action1,
            WatchMessageType.Action2,
            WatchMessageType.Action3,
            WatchMessageType.Action4,
            -> publishLocked(notice = WatchNotice.UnsupportedMessage)
            // Bunlar saat→telefon yönündedir; saatte gelen kopyaları yok sayılır.
            WatchMessageType.WatchPublishPubKey,
            WatchMessageType.RefreshDeviceInfo,
            -> Unit
        }
    }

    private suspend fun handleInitialContextLocked(message: WireMessage) {
        var next = data
        WatchTokens.fromWire(message.jwtData)?.let { next = next.copy(tokens = it) }
        WatchVehicleData.fromWire(message.vehicleData)?.let { next = next.copy(vehicle = it) }
        CarBluetooth.fromWire(message.bluetooth)?.let { next = next.copy(bluetooth = it) }
        val incomingAccountId = message.accountId?.trim()?.take(512)?.takeIf { it.isNotEmpty() }
        if (incomingAccountId != null) next = next.copy(accountId = incomingAccountId)

        data = next
        lastUpdatedAtMs = clock()
        refreshing = false
        refreshTimeout?.cancel()
        val saved = persistLocked()
        publishLocked(
            notice = if (saved) WatchNotice.SessionUpdated else WatchNotice.StorageFailed
        )
        // Telefon son geçerli sertifikayı oturum context'ine de iliştirebilir;
        // böylece uygulama context'i yenilenirken sertifika kuyruğu ezilmez.
        if (message.certificateBase64 != null) handleCertificateLocked(message)
        if (data.hasSession) sendPubKeyIfNeededLocked()
    }

    private suspend fun handleJwtLocked(message: WireMessage) {
        val tokens = WatchTokens.fromWire(message.jwtData) ?: return
        var next = data.copy(tokens = tokens)
        val incomingAccountId = message.accountId?.trim()?.take(512)?.takeIf { it.isNotEmpty() }
        if (incomingAccountId != null) next = next.copy(accountId = incomingAccountId)
        data = next
        val saved = persistLocked()
        publishLocked(notice = if (saved) null else WatchNotice.StorageFailed)
    }

    private suspend fun handleClimateLocked(message: WireMessage) {
        val climate = WatchClimate.fromWire(message.climate) ?: return
        climateRequest = null
        climateTimeout?.cancel()
        climateFailed = (message.climate as? Map<*, *>)?.get("failed") == true
        data.vehicle?.let {
            data = data.copy(vehicle = it.copy(climate = climate))
            persistLocked()
        }
        publishLocked()
    }

    private suspend fun handleCertificateLocked(message: WireMessage) {
        val incoming = message.certificateBase64?.trim()
        if (certificateStatus == WatchCertificateStatus.Available && incoming != null) {
            // Aynı sertifika hem anlık mesaj hem kuyruklu context ile gelebilir;
            // ikinci kopya yeni bir bildirim üretmesin.
            if (incoming == data.certificateBase64 && data.certificatePublicKeyHex == publicKeyHex) return
            // Kuyrukta kalmış eski bir bağlam, yenilenen sertifikayı geri almasın.
            if (incoming == data.rejectedCertificateBase64 || expiresBeforeCurrent(incoming)) return
        }
        val certBytes = WatchWireValidation.decodeCertificateBase64(incoming)
        val key = publicKeyHex
        if (certBytes == null ||
            key == null ||
            !EcdsaP256.certificateMatchesPublicKey(certBytes, key)
        ) {
            // Var olan çalışır sertifikayı bozuk bir paketle ezme.
            if (certificateStatus != WatchCertificateStatus.Available) {
                certificateStatus = WatchCertificateStatus.Failed
            }
            publishLocked(notice = WatchNotice.CertificateRejected)
            return
        }
        val isRenewal = certificateStatus == WatchCertificateStatus.Available
        data = data.copy(
            certificateBase64 = incoming,
            certificatePublicKeyHex = key,
            // Yedek, araçta en son çalıştığı bilinen sertifikadır; süresi dolmuşsa olmaz.
            previousCertificateBase64 = if (isRenewal) {
                listOfNotNull(data.previousCertificateBase64, data.certificateBase64)
                    .firstOrNull { !isExpired(it) }
            } else {
                null
            },
            rejectedCertificateBase64 = null,
        )
        certificateStatus = WatchCertificateStatus.Available
        certificateTimeout?.cancel()
        val saved = persistLocked()
        publishLocked(
            notice = when {
                !saved -> WatchNotice.StorageFailed
                isRenewal -> null
                else -> WatchNotice.CertificateAvailable
            }
        )
    }

    /** Telefonun saat ekranı için: yalnızca tarihler, anahtar yoksa boş. */
    private fun keyInfo(): HashMap<String, Any?>? {
        val certificate = data.certificateBase64 ?: return HashMap()
        val dates = certificateDates(certificate) ?: return null
        return hashMapOf("issuedAtMs" to dates.issuedAtMs, "expiresAtMs" to dates.expiresAtMs)
    }

    private fun certificateDates(base64: String?): CertificateDates? =
        WatchWireValidation.decodeCertificateBase64(base64)?.let(CertificateDates::of)

    private fun isExpired(base64: String): Boolean = certificateDates(base64)?.isExpired(clock()) == true

    private fun expiresBeforeCurrent(base64: String): Boolean {
        val incoming = certificateDates(base64) ?: return false
        val current = certificateDates(data.certificateBase64) ?: return false
        return incoming.expiresAtMs < current.expiresAtMs
    }

    private suspend fun wipeLocked(notice: WatchNotice) {
        data = PersistedWatchState()
        certificateStatus = WatchCertificateStatus.None
        lastUpdatedAtMs = null
        refreshing = false
        refreshTimeout?.cancel()
        certificateTimeout?.cancel()
        climateRequest = null
        climateFailed = false
        climateTimeout?.cancel()
        val cleared = try {
            store.clear()
            true
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
            false
        }
        publishLocked(notice = if (cleared) notice else WatchNotice.StorageFailed)
    }

    private suspend fun sendPubKeyIfNeededLocked() {
        when (certificateStatus) {
            WatchCertificateStatus.Requesting -> Unit
            WatchCertificateStatus.Available -> askForRenewalIfDueLocked()
            else -> sendPubKeyLocked()
        }
    }

    /**
     * Süresinin dörtte biri geçen sertifika telefondan sessizce yeniden istenir.
     * Yanıt gelene kadar eldeki kullanılır. Olmayan istek ertesi gün, araçta
     * çalışmayan sertifika ise bir ay sonra yinelenir; süresi dolmuşsa uzun beklenmez.
     */
    private suspend fun askForRenewalIfDueLocked() {
        val key = publicKeyHex ?: return
        if (!data.hasSession || link.connection.value != WatchLinkStatus.Connected) return
        val dates = certificateDates(data.certificateBase64) ?: return
        val now = clock()
        if (!dates.needsRenewal(now)) return
        val wait = when {
            dates.isExpired(now) -> HOUR_MS
            data.rejectedCertificateBase64 == null -> 24 * HOUR_MS
            else -> 30 * 24 * HOUR_MS
        }
        if (data.renewalAskedAtMs?.let { abs(now - it) < wait } == true) return
        data = data.copy(renewalAskedAtMs = now)
        persistLocked()
        send(WireMessage(WatchMessageType.WatchPublishPubKey, pubKey = key))
    }

    private suspend fun sendPubKeyLocked() {
        val key = publicKeyHex ?: return
        if (!data.hasSession || link.connection.value != WatchLinkStatus.Connected) return
        certificateStatus = WatchCertificateStatus.Requesting
        publishLocked()
        if (!send(WireMessage(WatchMessageType.WatchPublishPubKey, pubKey = key))) {
            certificateStatus = WatchCertificateStatus.Failed
            publishLocked(notice = WatchNotice.SendFailed)
            return
        }
        certificateTimeout?.cancel()
        // Yanıt kaybolduysa yeniden istenebilsin; geç gelen sertifika yine kabul edilir.
        certificateTimeout = after(certificateTimeoutMs) {
            if (certificateStatus == WatchCertificateStatus.Requesting) {
                certificateStatus = WatchCertificateStatus.Failed
                publishLocked(notice = WatchNotice.PhoneNotResponding)
            }
        }
    }

    /** Süre dolunca [action] kilit altında çalışır; iptal edilen sayaç hiç çalışmaz. */
    private fun after(ms: Long, action: () -> Unit): Job = work.launch {
        delay(ms)
        mutex.withLock { action() }
    }

    private suspend fun send(message: WireMessage): Boolean = try {
        link.send(message)
        true
    } catch (e: CancellationException) {
        throw e
    } catch (_: Throwable) {
        false
    }

    private suspend fun persistLocked(): Boolean = try {
        store.save(data)
        true
    } catch (e: CancellationException) {
        throw e
    } catch (_: Throwable) {
        false
    }

    private fun publishLocked(
        notice: WatchNotice? = null,
        linkStatus: WatchLinkStatus? = null,
    ) {
        val current = _state.value
        _state.value = current.copy(
            link = linkStatus ?: current.link,
            keyReady = publicKeyHex != null,
            hasSession = data.hasSession,
            certificateStatus = certificateStatus,
            certificateExpiresAtMs = certificateDates(data.certificateBase64)?.expiresAtMs,
            hasCarBluetooth = data.bluetooth != null,
            vehicle = data.vehicle,
            lastUpdatedAtMs = lastUpdatedAtMs,
            refreshing = refreshing,
            climate = climateRequest ?: data.vehicle?.climate,
            climateFailed = climateFailed,
            notice = notice ?: current.notice,
            noticeId = if (notice != null) current.noticeId + 1 else current.noticeId,
        )
    }

    private fun toHex(bytes: ByteArray): String {
        val out = StringBuilder(bytes.size * 2)
        for (b in bytes) {
            val v = b.toInt() and 0xff
            out.append(HEX[v ushr 4]).append(HEX[v and 0x0f])
        }
        return out.toString()
    }

    private fun decodeHex(hex: String): ByteArray? {
        if (hex.length % 2 != 0) return null
        return try {
            ByteArray(hex.length / 2) { i -> hex.substring(i * 2, i * 2 + 2).toInt(16).toByte() }
        } catch (_: NumberFormatException) {
            null
        }
    }

    private companion object {
        const val HOUR_MS = 60 * 60 * 1_000L
        const val HEX = "0123456789abcdef"
    }
}

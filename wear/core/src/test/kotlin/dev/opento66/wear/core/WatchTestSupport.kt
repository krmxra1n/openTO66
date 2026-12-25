package dev.opento66.wear.core

import dev.opento66.wear.core.controller.WatchLinkStatus
import dev.opento66.wear.core.keystore.WatchKeyIdentity
import dev.opento66.wear.core.keystore.WatchKeyStore
import dev.opento66.wear.core.protocol.WatchMessageType
import dev.opento66.wear.core.protocol.WireMessage
import dev.opento66.wear.core.storage.SecureBlobStore
import dev.opento66.wear.core.transport.WatchLink
import dev.opento66.wear.core.transport.WatchLinkException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import java.util.Base64

val TEST_PUBLIC_KEY = "04" + "ab".repeat(64)

fun tokenMap(
    access: String = "test-access-token",
    refresh: String? = "test-refresh-token",
    expiresAtMs: Long? = 1_900_000_000_000L,
): HashMap<String, Any?> = hashMapOf(
    "accessToken" to access,
    "refreshToken" to refresh,
    "expiresAtMs" to expiresAtMs,
    "tokenType" to "Bearer",
)

fun vehicleMap(batteryPercent: Int = 79): HashMap<String, Any?> = hashMapOf(
    "batteryPercent" to batteryPercent,
    "range" to hashMapOf("value" to 412.5, "unit" to "km"),
    "batteryEnergyKwh" to 61.2,
    "isCharging" to false,
    "driveMode" to "Konfor",
    "lowVoltagePercent" to 87,
    "outsideTemp" to hashMapOf("value" to 12.0, "unit" to "°C"),
    "tires" to hashMapOf(
        "frontLeft" to hashMapOf(
            "pressure" to hashMapOf("value" to 2.4, "unit" to "bar"),
            "temperature" to hashMapOf("value" to 21.0, "unit" to "°C"),
        )
    ),
    "fetchedAt" to "2026-12-23T16:00:00.000Z",
)

/** `docs/api-ornek.json` içindeki uydurma `bluetooth` bölümü. */
fun bluetoothMap(): HashMap<String, Any?> = hashMapOf(
    "namePrefix" to "Example Car",
    "service" to "00000000-0000-4000-8000-000000000001",
    "command" to "00000000-0000-4000-8000-000000000002",
    "status" to "00000000-0000-4000-8000-000000000003",
)

fun initialContext(
    access: String = "test-access-token",
    batteryPercent: Int = 79,
): WireMessage = WireMessage(
    type = WatchMessageType.InitialContext,
    accountId = "user-123",
    jwtData = tokenMap(access = access),
    vehicleData = vehicleMap(batteryPercent),
    bluetooth = bluetoothMap(),
)

fun validCertificateBase64(): String =
    validCertificateBase64(TEST_PUBLIC_KEY)

fun validCertificateBase64(publicKeyHex: String): String {
    val bytes = ByteArray(247) { (it % 251).toByte() }
    val key = ByteArray(publicKeyHex.length / 2) { i ->
        publicKeyHex.substring(i * 2, i * 2 + 2).toInt(16).toByte()
    }
    key.copyInto(bytes, destinationOffset = 54)
    return Base64.getEncoder().encodeToString(bytes)
}

fun certificateMessage(cert: String = validCertificateBase64()): WireMessage =
    WireMessage(type = WatchMessageType.WatchCertShared, certificateBase64 = cert)

class InMemoryBlobStore(initial: String? = null) : SecureBlobStore {
    var value: String? = initial
    var failWrites = false
    var failClears = false
    var writes = 0

    override suspend fun read(): String? = value

    override suspend fun write(value: String) {
        if (failWrites) throw IllegalStateException("test_write_failed")
        writes++
        this.value = value
    }

    override suspend fun clear() {
        if (failClears) throw IllegalStateException("test_clear_failed")
        value = null
    }
}

class FakeWatchKeyStore(
    var present: Boolean = false,
    var identity: WatchKeyIdentity = WatchKeyIdentity(TEST_PUBLIC_KEY),
    var fail: Boolean = false,
) : WatchKeyStore {
    var generated = 0
    var deleted = 0

    override suspend fun hasKey(): Boolean {
        if (fail) throw IllegalStateException("test_key_failed")
        return present
    }

    override suspend fun ensureKey(): WatchKeyIdentity {
        if (fail) throw IllegalStateException("test_key_failed")
        if (!present) {
            present = true
            generated++
        }
        return identity
    }

    override suspend fun deleteKey() {
        if (fail) throw IllegalStateException("test_key_failed")
        present = false
        deleted++
    }

    override suspend fun sign(data: ByteArray): ByteArray =
        throw UnsupportedOperationException("test_signer_not_configured")
}

class FakeWatchLink(
    initialLink: WatchLinkStatus = WatchLinkStatus.Disconnected,
) : WatchLink {
    private val _messages = MutableSharedFlow<WireMessage>(replay = 32, extraBufferCapacity = 32)
    override val messages: Flow<WireMessage> = _messages.asSharedFlow()

    private val _applicationContext = MutableStateFlow<WireMessage?>(null)
    override val applicationContext: StateFlow<WireMessage?> = _applicationContext.asStateFlow()

    private val _connection = MutableStateFlow(initialLink)
    override val connection: StateFlow<WatchLinkStatus> = _connection.asStateFlow()

    val sent = ArrayList<WireMessage>()
    val started = CompletableDeferred<Unit>()
    var startCallCount = 0
    var sendFailure = false
    var refreshCallCount = 0
    var stopCallCount = 0

    val pubKeyRequests: List<WireMessage>
        get() = sent.filter { it.type == WatchMessageType.WatchPublishPubKey }

    suspend fun emit(message: WireMessage) {
        _messages.emit(message)
    }

    fun setContext(message: WireMessage?) {
        _applicationContext.value = message
    }

    fun setLink(status: WatchLinkStatus) {
        _connection.value = status
    }

    override suspend fun start() {
        startCallCount++
        started.complete(Unit)
    }

    override suspend fun stop() {
        stopCallCount++
    }

    override suspend fun refreshConnection() {
        refreshCallCount++
    }

    /** Doluysa gönderim, telefon yanıt verene kadar sonuçlanmaz. */
    var sendGate: CompletableDeferred<Unit>? = null

    override suspend fun send(message: WireMessage) {
        sendGate?.await()
        if (sendFailure) throw WatchLinkException("test_send_failed")
        sent += message
    }
}

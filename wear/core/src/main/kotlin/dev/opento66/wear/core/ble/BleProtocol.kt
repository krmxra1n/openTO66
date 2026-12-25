package dev.opento66.wear.core.ble

import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.serialization.Serializable

/** Protokolün sabit ölçüleri. Aracın adı ve GATT kimlikleri kodda yoktur: [CarBluetooth]. */
object BleGatt {
    const val ATT_MTU: Int = 247
    const val HLC_HEADER_LENGTH: Int = 8
    const val HLC_BLOCK_PAYLOAD: Int = ATT_MTU - HLC_HEADER_LENGTH

    /** Bunun altındaki MTU ile el sıkışma başlatılmaz (referans: MIN_MTU + 9). */
    const val MINIMUM_USABLE_MTU: Int = HlcCodec.MIN_MTU + 9

    /** Reklam adı ön eki; sondaki boşluk reklamda düşebildiği için iki yan da kırpılır. */
    fun matchesDeviceName(name: String?, prefix: String): Boolean =
        name != null && name.trimEnd().startsWith(prefix.trimEnd())

    /** [expected] biliniyorsa yalnızca o araç kabul edilir. */
    fun isSameCar(name: String, expected: String?): Boolean = expected == null || expected.trimEnd() == name.trimEnd()
}

/**
 * Aracın Bluetooth adı ön eki ve GATT kimlikleri. Telefon bunları kullanıcının API
 * dosyasından okuyup oturumla birlikte yollar (`bluetooth` alanı).
 */
@Serializable
data class CarBluetooth(
    val namePrefix: String,
    val service: String,
    val command: String,
    val status: String,
) {
    fun characteristic(type: SmartAccessChar): String = when (type) {
        SmartAccessChar.Command -> command
        SmartAccessChar.Status -> status
    }

    companion object {
        private val uuid = Regex("^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$")

        /** Bir alan eksik veya bozuksa null: yarım bilgiyle radyo açılmaz. */
        fun fromWire(raw: Any?): CarBluetooth? {
            val map = raw as? Map<*, *> ?: return null
            fun text(key: String): String? =
                (map[key] as? String)?.trim()?.takeIf { it.length in 1..64 }
            fun id(key: String): String? = text(key)?.lowercase()?.takeIf(uuid::matches)
            return CarBluetooth(
                namePrefix = text("namePrefix") ?: return null,
                service = id("service") ?: return null,
                command = id("command") ?: return null,
                status = id("status") ?: return null,
            )
        }
    }
}

/** Araç BLE protokolü mesaj kimlikleri. */
object BleMsg {
    const val REQUEST_USER_CERTIFICATE = 0x10
    const val REQUEST_SIGNED_CHALLENGE = 0x11
    const val REQUEST_APP_USER_CMD = 0x12
    const val REQUEST_PERMISSION_CMD = 0x13
    const val REQUEST_SAM_APP_STATUS = 0x14

    const val USER_CERTIFICATE_MSG = 0x21
    const val SIGNED_CHALLENGE_MSG = 0x22
    const val APP_USER_CMD_MSG = 0x23
    const val APP_USER_DELETE_PAIR_MSG = 0x24
    const val APP_USER_CALIBRATE = 0x25
    const val SAM_APP_STATUS_MSG = 0x26
    const val RAND_CHALLENGE_MSG = 0x27

    fun isIlc(id: Int): Boolean = id in 0x10..0x1f
    fun isHlc(id: Int): Boolean = id in 0x21..0x2f
}

/** Araç komut baytları. STOP KOMUTU YOKTUR. */
enum class CarCommand(val code: Int, val displayName: String) {
    DoorClose(0x01, "Kilitle"),
    DoorOpen(0x02, "Kilidi aç"),
    TrunkOpen(0x04, "Bagajı aç"),
    TrunkClose(0x05, "Bagajı kapat"),
    CarStart(0x0e, "Aracı çalıştır");

    companion object {
        /** Belgelenmemiş bayt için null; o bayt araca hiç yazılmaz. */
        fun fromCode(code: Int): CarCommand? = entries.firstOrNull { it.code == code }
    }
}

open class BleProtocolException(
    message: String,
    val retryable: Boolean = false,
) : Exception(message)

class HlcException(message: String) : BleProtocolException(message)
class IlcException(message: String) : BleProtocolException(message)
class BleMessageException(message: String) : BleProtocolException(message)
class HandshakeException(
    message: String,
    retryable: Boolean = false,
) : BleProtocolException(message, retryable)
class BleTransportException(
    message: String,
    retryable: Boolean = true,
) : BleProtocolException(message, retryable)
class CommandRejectedException(
    val rejection: CommandRejection,
    message: String,
) : BleProtocolException(message)
class CommandFailedException(message: String) : BleProtocolException(message)
class CounterGuardException(message: String) : BleProtocolException(message)

enum class CommandRejection {
    FeatureFlagDisabled,
    NotApproved,
    UnsupportedCommand,
    NotReady,
    Busy,
    StaleStatus,
    EngineNotStartable,
    UnsafeCondition,
}

enum class SmartAccessState {
    Idle,
    Scanning,
    Connecting,
    Discovering,
    NegotiatingMtu,
    Subscribing,
    Handshaking,
    Ready,
    CommandInFlight,
    Disconnected,
    Failed;

    /** Yeni bağlantı başlatılabilen durumlar. */
    val isInactive: Boolean get() = this == Idle || this == Disconnected || this == Failed
}

data class SmartAccessTimeouts(
    val scanMs: Long = 15_000,
    val connectMs: Long = 15_000,
    val subscribeMs: Long = 5_000,
    val handshakeMs: Long = 20_000,
    /** İlk eşleştirmede kullanıcının 6 haneli kodu girmesi için. */
    val pairingMs: Long = 45_000,
    val commandChallengeMs: Long = 5_000,
    val commandAckMs: Long = 5_000,
    val maxStatusAgeMs: Long = 15_000,
)

/**
 * Son bağlanılan araç: Bluetooth adresi ve reklam adı. Tarama başka bir aracı
 * seçmesin diye saklanır.
 */
@Serializable
data class RememberedCar(val deviceId: String, val name: String? = null) {
    override fun toString(): String = "RememberedCar(redacted)"
}

/** Bağlantı isteğinin aracı ne kadar bekleyeceği. */
sealed interface LinkWait {
    data object Standard : LinkWait
    data class Milliseconds(val value: Long) : LinkWait

    /** Araç menzile girene kadar açık kalır (uygulama arka plandayken). */
    data object UntilInRange : LinkWait
}

/** Her komut çağrısında ayrıca oluşturulur; saklanmaz. */
data class CommandApproval(
    val userConfirmed: Boolean,
    val safeConditionConfirmed: Boolean,
) {
    val isComplete: Boolean get() = userConfirmed && safeConditionConfirmed
}

data class CommandResult(val command: CarCommand, val completedAtMs: Long)

data class VerifiedCarStatus(
    val status: CarStatus,
    val counter: Long,
    val receivedAtMs: Long,
) {
    /** Saat geri alınmışsa yaş bilinemez; negatif değer de bayat sayılır. */
    fun isFresh(nowMs: Long, maxAgeMs: Long): Boolean = nowMs - receivedAtMs in 0..maxAgeMs
}

enum class SmartAccessEventType {
    Info,
    Warning,
    ProtocolError,
    SamKeyLearned,
    CarAuthenticated,
    StatusRejected,
    CommandWritten,
}

data class SmartAccessEvent(
    val type: SmartAccessEventType,
    val message: String,
    val atMs: Long,
)

enum class SmartAccessChar { Command, Status }
enum class BleLinkState { Disconnected, Connecting, Connected }

data class BleScanResult(val deviceId: String, val name: String, val rssi: Int) {
    override fun toString(): String = "BleScanResult(rssi=$rssi)"
}

/**
 * Native Android BLE taşıması için sözleşme. Yalnızca Write Request (cevaplı)
 * ve notification kullanılır; controller yazmayı otomatik tekrarlamaz.
 */
interface BleTransport {
    val linkState: StateFlow<BleLinkState>

    fun scan(devicePrefix: String): Flow<BleScanResult>

    /** [timeoutMs] null ise araç menzile girene kadar beklenir. */
    suspend fun connect(deviceId: String, timeoutMs: Long?)
    suspend fun discoverServices(car: CarBluetooth)
    suspend fun requestMtu(mtu: Int): Int
    suspend fun subscribe(characteristic: SmartAccessChar, timeoutMs: Long): Flow<ByteArray>

    /** Abone olunmuş karakteristiğin bildirimini durdurur veya sürdürür; akış aynı kalır. */
    suspend fun setNotifying(characteristic: SmartAccessChar, enabled: Boolean)
    suspend fun writeRequest(characteristic: SmartAccessChar, value: ByteArray)
    suspend fun disconnect()
}

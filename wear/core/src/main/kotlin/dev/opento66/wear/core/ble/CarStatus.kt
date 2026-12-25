package dev.opento66.wear.core.ble

/**
 * 15 baytlık CarStatus.
 *
 * Kilit, bagaj ve sağ ön cam gerçek araçta doğrulandı. Kapılar ve diğer camlar
 * adlarına göre yorumlanır.
 */
class CarStatus private constructor(private val rawBytes: ByteArray) {
    val raw: ByteArray get() = rawBytes.copyOf()

    val canStart get() = rawBytes[0].toInt() and 0xff
    val isInRange get() = rawBytes[1].toInt() and 0xff
    val vehLockState get() = rawBytes[2].toInt() and 0xff
    val ajarDriver get() = rawBytes[3].toInt() and 0xff
    val ajarCoDriver get() = rawBytes[4].toInt() and 0xff
    val ajarRearLeft get() = rawBytes[5].toInt() and 0xff
    val ajarRearRight get() = rawBytes[6].toInt() and 0xff
    val ajarTrunkLid get() = rawBytes[7].toInt() and 0xff
    val windowFrontLeft get() = rawBytes[8].toInt() and 0xff
    val windowFrontRight get() = rawBytes[9].toInt() and 0xff
    val windowRearLeft get() = rawBytes[10].toInt() and 0xff
    val windowRearRight get() = rawBytes[11].toInt() and 0xff
    val canETGOpen get() = rawBytes[12].toInt() and 0xff
    val canWindowOpenClose get() = rawBytes[13].toInt() and 0xff
    val vehStat get() = rawBytes[14].toInt() and 0xff

    /** 1 kilitli, 2 açık; bilinmeyen değer null. */
    val isLocked: Boolean?
        get() = when (vehLockState) {
            1 -> true
            2 -> false
            else -> null
        }

    val isTrunkOpen: Boolean get() = ajarTrunkLid != 0
    val hasOpenDoor: Boolean get() = listOf(ajarDriver, ajarCoDriver, ajarRearLeft, ajarRearRight).any { it != 0 }

    /** Cam baytı 0 kapalı, 200 tam açıktır. */
    val hasOpenWindow: Boolean
        get() = listOf(windowFrontLeft, windowFrontRight, windowRearLeft, windowRearRight).any { it != 0 }

    override fun equals(other: Any?): Boolean = other is CarStatus && rawBytes.contentEquals(other.rawBytes)
    override fun hashCode(): Int = rawBytes.contentHashCode()
    override fun toString(): String = "CarStatus(len=15)"

    companion object {
        const val LENGTH: Int = 15
        fun fromBytes(bytes: ByteArray): CarStatus {
            if (bytes.size != LENGTH) throw BleMessageException("CarStatus 15 bayt olmalı.")
            return CarStatus(bytes.copyOf())
        }
    }
}

data class CarStatusMessage(
    val statusBytes: ByteArray,
    val counter: Long,
    val signedData: ByteArray,
    val signature: ByteArray,
) {
    fun unverifiedStatus(): CarStatus = CarStatus.fromBytes(statusBytes)
    override fun toString(): String = "CarStatusMessage(len=${statusBytes.size + 6 + signature.size})"
}

data class CarSignedChallenge(
    val signedData: ByteArray,
    val challenge: ByteArray,
    val counter: Long,
    val signature: ByteArray,
) {
    override fun toString(): String = "CarSignedChallenge(len=${signedData.size + signature.size})"
}

data class CarStatusVerdict(
    val status: CarStatus? = null,
    val counter: Long? = null,
    val rejection: CarStatusRejection? = null,
) {
    val isAccepted: Boolean get() = status != null

    companion object {
        fun accepted(status: CarStatus, counter: Long) = CarStatusVerdict(status, counter)
        fun rejected(reason: CarStatusRejection) = CarStatusVerdict(rejection = reason)
    }
}

enum class CarStatusRejection { Malformed, InvalidSignature, CounterNotIncreasing }

class CounterGuard(initial: Long? = null) {
    private var last: Long? = initial
    val lastAccepted: Long? get() = last

    fun isFresh(counter: Long): Boolean = last == null || counter > last!!
    fun commit(counter: Long) {
        if (!isFresh(counter)) throw CounterGuardException("Sayaç artmıyor.")
        last = counter
    }

    fun reset(initial: Long? = null) {
        last = initial
    }
}

class CarStatusVerifier(
    samPublicKey: ByteArray,
    val guard: CounterGuard = CounterGuard(),
) {
    private val samKey: ByteArray = samPublicKey.copyOf()

    init {
        if (!EcdsaP256.isValidPublicKey(samKey)) {
            throw BleMessageException("SAM public key P-256 eğrisi üzerinde değil.")
        }
    }

    fun verify(payload: ByteArray): CarStatusVerdict {
        val msg = try {
            parseCarStatusMsg(payload)
        } catch (_: BleMessageException) {
            return CarStatusVerdict.rejected(CarStatusRejection.Malformed)
        }
        if (!EcdsaP256.verify(msg.signedData, msg.signature, samKey)) {
            return CarStatusVerdict.rejected(CarStatusRejection.InvalidSignature)
        }
        if (!guard.isFresh(msg.counter)) {
            return CarStatusVerdict.rejected(CarStatusRejection.CounterNotIncreasing)
        }
        guard.commit(msg.counter)
        return CarStatusVerdict.accepted(msg.unverifiedStatus(), msg.counter)
    }
}

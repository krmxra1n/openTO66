package dev.opento66.wear.core.ble

import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.withTimeoutOrNull
import java.math.BigInteger
import java.security.KeyPairGenerator
import java.security.Signature
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec

class SyntheticKeyPair private constructor(
    private val privateKey: java.security.PrivateKey,
    val publicKey65: ByteArray,
) {
    fun sign(data: ByteArray): ByteArray {
        val signer = Signature.getInstance("SHA256withECDSA")
        signer.initSign(privateKey)
        signer.update(data)
        return EcdsaP256.derToRaw(signer.sign())
    }

    companion object {
        fun generate(): SyntheticKeyPair {
            val generator = KeyPairGenerator.getInstance("EC")
            generator.initialize(ECGenParameterSpec("secp256r1"))
            val pair = generator.generateKeyPair()
            val pub = pair.public as ECPublicKey
            val x = fixed32(pub.w.affineX)
            val y = fixed32(pub.w.affineY)
            return SyntheticKeyPair(pair.private, byteArrayOf(0x04) + x + y)
        }

        private fun fixed32(value: BigInteger): ByteArray {
            val raw = value.toByteArray()
            val trimmed = if (raw.size == 33 && raw[0].toInt() == 0) raw.copyOfRange(1, raw.size) else raw
            return ByteArray(32).also { out ->
                System.arraycopy(trimmed, 0, out, 32 - trimmed.size, trimmed.size)
            }
        }
    }
}

/** `docs/api-ornek.json` içindeki uydurma araç. */
val TEST_BLUETOOTH = CarBluetooth(
    namePrefix = "Example Car",
    service = "00000000-0000-4000-8000-000000000001",
    command = "00000000-0000-4000-8000-000000000002",
    status = "00000000-0000-4000-8000-000000000003",
)

fun syntheticAppCertificate(publicKey65: ByteArray): ByteArray =
    ByteArray(247) { (it % 251).toByte() }.also { publicKey65.copyInto(it, destinationOffset = 54) }

fun counterLe6(counter: Long): ByteArray = ByteArray(6) { i ->
    ((counter ushr (8 * i)) and 0xff).toByte()
}

fun carSignedChallengePayload(
    sam: SyntheticKeyPair,
    appChallenge: ByteArray,
    counter: Long,
): ByteArray {
    val signed = appChallenge + counterLe6(counter)
    return signed + sam.sign(signed)
}

fun carStatusPayload(
    sam: SyntheticKeyPair,
    counter: Long,
    status: ByteArray = ByteArray(15) { if (it == 0) 1 else 0 },
): ByteArray {
    val signed = status + counterLe6(counter)
    return signed + sam.sign(signed)
}

data class FakeBleWrite(val characteristic: SmartAccessChar, val bytes: ByteArray) {
    override fun toString(): String = "FakeBleWrite($characteristic, len=${bytes.size})"
}

class FakeBleTransport(var mtu: Int = BleGatt.ATT_MTU) : BleTransport {
    private val _link = MutableStateFlow(BleLinkState.Disconnected)
    override val linkState = _link.asStateFlow()

    val writes = ArrayList<FakeBleWrite>()
    var onWrite: ((SmartAccessChar, ByteArray) -> Unit)? = null
    var onSubscribe: ((SmartAccessChar) -> Unit)? = null
    val scanResults = ArrayList<BleScanResult>()
    val connectedIds = ArrayList<String>()
    val discovered = ArrayList<CarBluetooth>()
    val connectTimeouts = ArrayList<Long?>()
    val subscriptionOrder = ArrayList<SmartAccessChar>()

    /** `false` iken bağlantı isteği araç menzile girene veya süre dolana kadar bekler. */
    val isInRange = MutableStateFlow(true)
    var connectFailures = 0
    var scanCalls = 0
    var disconnectCalls = 0

    /** Araç durum yolluyor mu? Teslim anında bakılır. */
    var sendsStatus = true
    val notifyChanges = ArrayList<Boolean>()
    private val paused = HashSet<SmartAccessChar>()
    private val sinks = HashMap<SmartAccessChar, Channel<ByteArray>>()

    fun emitRaw(characteristic: SmartAccessChar, bytes: ByteArray) {
        if (characteristic in paused || (characteristic == SmartAccessChar.Status && !sendsStatus)) return
        sinks[characteristic]?.trySend(bytes.copyOf())
    }

    fun emitBlocks(characteristic: SmartAccessChar, blocks: List<ByteArray>) =
        blocks.forEach { emitRaw(characteristic, it) }

    fun dropLink() {
        _link.value = BleLinkState.Disconnected
    }

    override fun scan(devicePrefix: String): Flow<BleScanResult> {
        scanCalls++
        val results = scanResults.filter { BleGatt.matchesDeviceName(it.name, devicePrefix) }
        // Sonuç bittikten sonra tarama açık kalır (gerçek radyo gibi).
        return flow {
            results.forEach { emit(it) }
            awaitCancellation()
        }
    }

    override suspend fun connect(deviceId: String, timeoutMs: Long?) {
        connectedIds += deviceId
        connectTimeouts += timeoutMs
        if (timeoutMs == null) {
            isInRange.first { it }
        } else {
            withTimeoutOrNull(timeoutMs) { isInRange.first { it } }
                ?: throw BleTransportException("test_out_of_range")
        }
        if (connectFailures > 0) {
            connectFailures--
            throw BleTransportException("test_connect_failed")
        }
        paused.clear()
        _link.value = BleLinkState.Connected
    }

    override suspend fun discoverServices(car: CarBluetooth) {
        discovered += car
    }

    override suspend fun requestMtu(mtu: Int): Int = this.mtu

    override suspend fun subscribe(characteristic: SmartAccessChar, timeoutMs: Long): Flow<ByteArray> {
        subscriptionOrder += characteristic
        val channel = Channel<ByteArray>(Channel.UNLIMITED)
        sinks[characteristic] = channel
        onSubscribe?.invoke(characteristic)
        return channel.receiveAsFlow()
    }

    override suspend fun setNotifying(characteristic: SmartAccessChar, enabled: Boolean) {
        requireConnected()
        notifyChanges += enabled
        if (enabled) paused -= characteristic else paused += characteristic
    }

    override suspend fun writeRequest(characteristic: SmartAccessChar, value: ByteArray) {
        requireConnected()
        val copy = value.copyOf()
        writes += FakeBleWrite(characteristic, copy)
        onWrite?.invoke(characteristic, copy)
    }

    override suspend fun disconnect() {
        disconnectCalls++
        dropLink()
    }

    private fun requireConnected() {
        if (_link.value != BleLinkState.Connected) throw BleTransportException("test_not_connected")
    }
}

/** Araçtan gelen HLc blokları: başlıkta totalLen ve dataLen yer değiştirir. */
fun carHlc(command: Int, payload: ByteArray, blockSize: Int = 239): List<ByteArray> {
    val total = (payload.size + blockSize - 1) / blockSize
    return (0 until total).map { i ->
        val chunk = payload.copyOfRange(i * blockSize, minOf((i + 1) * blockSize, payload.size))
        byteArrayOf(command.toByte(), (i + 1).toByte()) + le16(payload.size) + le16(chunk.size) + le16(total) + chunk
    }
}

private fun le16(value: Int) = byteArrayOf(value.toByte(), (value ushr 8).toByte())

/** Gerçek aracın konuşma sırasını uygulayan sahte araç. */
class SimulatedCar {
    val fake = FakeBleTransport()
    val watch = SyntheticKeyPair.generate()
    var sam = SyntheticKeyPair.generate()
    var counter = 1L
    var status = ByteArray(15) { if (it == 0) 1 else 0 }
    var tamperSignature = false
    var answersCommands = true
    var commandAck = IlcMessage(0x12, ILC_STATE_PACK_COMPLETE, 82, 1)
    var signsChallenge = true
    var blockSize = 239
    val carChallenge = ByteArray(10) { (0x30 + it).toByte() }
    val commandChallenge = ByteArray(10) { (0x70 + it).toByte() }
    private var watchChallenge: ByteArray? = null

    init {
        fake.onWrite = ::handle
    }

    fun requestCertificate() = fake.emitRaw(SmartAccessChar.Command, IlcCodec.encode(IlcMessage.request(0x10)))

    fun sendStatus(signedBy: SyntheticKeyPair = sam) = fake.emitBlocks(
        SmartAccessChar.Status,
        carHlc(0x26, carStatusPayload(signedBy, counter, status), blockSize),
    )

    private fun reply(message: IlcMessage) = fake.emitRaw(SmartAccessChar.Command, IlcCodec.encode(message))

    private fun send(command: Int, payload: ByteArray, size: Int = blockSize) =
        fake.emitBlocks(SmartAccessChar.Command, carHlc(command, payload, size))

    private fun handle(ch: SmartAccessChar, b: ByteArray) {
        if (ch != SmartAccessChar.Command) return
        val id = b[0].toInt()
        val state = if (b.size == 8) b[1].toInt() else -1
        when {
            id == 0x21 || id == 0x22 -> {
                val last = b[1].toInt() == getLe16(b, 6)
                val progress = if (last) ILC_STATE_PACK_COMPLETE else ILC_STATE_PRE_PACK_RECEIVED
                reply(IlcMessage(if (id == 0x21) 0x10 else 0x11, progress, b.size - 8, 0))
            }
            id == 0x10 && state == 0 -> send(0x21, sam.publicKey65)
            id == 0x10 && state == 2 -> {
                send(0x27, carChallenge, 239)
                reply(IlcMessage.request(0x11))
            }
            id == 0x27 -> watchChallenge = b.copyOfRange(8, 18)
            id == 0x11 && state == 0 -> {
                val own = watchChallenge
                if (!signsChallenge || own == null) return sendStatus()
                val payload = carSignedChallengePayload(sam, own, counter)
                if (tamperSignature) payload[79] = (payload[79].toInt() xor 1).toByte()
                send(0x22, payload)
            }
            id == 0x11 && state == 2 && getLe16(b, 2) == 80 -> sendStatus()
            id == 0x13 && state == 0 && answersCommands -> send(0x27, commandChallenge, 239)
            id == 0x23 -> reply(commandAck)
        }
    }
}

/** Sanal saatte koşul sağlanana kadar bekler. */
fun TestScope.virtualClock(base: Long = 1_768_473_004_000L): () -> Long = { base + testScheduler.currentTime }

suspend fun TestScope.eventually(what: String, condition: () -> Boolean) {
    repeat(5_000) {
        runCurrent()
        if (condition()) return
        delay(2)
    }
    throw AssertionError("Beklenen durum oluşmadı: $what")
}

/** Olmaması gereken bir şeyin gerçekleşmesine fırsat tanır. */
suspend fun settle() = delay(60)

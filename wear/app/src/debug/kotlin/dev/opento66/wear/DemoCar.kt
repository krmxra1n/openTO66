package dev.opento66.wear

import dev.opento66.wear.core.ble.BleLinkState
import dev.opento66.wear.core.ble.BleMsg
import dev.opento66.wear.core.ble.BleScanResult
import dev.opento66.wear.core.ble.BleTransport
import dev.opento66.wear.core.ble.CarBluetooth
import dev.opento66.wear.core.ble.CarCommand
import dev.opento66.wear.core.ble.EcdsaP256
import dev.opento66.wear.core.ble.ILC_STATE_FIRST_PACK_WAITING
import dev.opento66.wear.core.ble.ILC_STATE_PACK_COMPLETE
import dev.opento66.wear.core.ble.ILC_STATE_PRE_PACK_RECEIVED
import dev.opento66.wear.core.ble.IlcCodec
import dev.opento66.wear.core.ble.IlcMessage
import dev.opento66.wear.core.ble.SmartAccessChar
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.launch
import java.math.BigInteger
import java.security.KeyPairGenerator
import java.security.Signature
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec

/**
 * Emülatörde Bluetooth olmadığı için aracın yerine geçer. Gerçek araçtaki sırayla
 * el sıkışır, 0,8 saniyede bir imzalı durum yollar ve komutu yaklaşık 1 saniye
 * sonra uygular.
 */
internal class DemoCar : BleTransport {
    private val _linkState = MutableStateFlow(BleLinkState.Disconnected)
    override val linkState: StateFlow<BleLinkState> = _linkState.asStateFlow()

    private val sam = KeyPairGenerator.getInstance("EC")
        .apply { initialize(ECGenParameterSpec("secp256r1")) }
        .generateKeyPair()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val lock = Any()
    private var channels = newChannels()
    private var sendsStatus = false
    private var counter = 0L

    /** Kilitli, kapıları ve bagajı kapalı araç. */
    private val status = byteArrayOf(1, 1, 1) + ByteArray(9) + byteArrayOf(1, 1, 3)
    private var watchChallenge = ByteArray(0)
    private var heartbeat: Job? = null

    override fun scan(devicePrefix: String): Flow<BleScanResult> =
        flowOf(BleScanResult("demo", devicePrefix + "DEMO", -50))

    override suspend fun connect(deviceId: String, timeoutMs: Long?) {
        delay(700)
        synchronized(lock) { channels = newChannels() }
        _linkState.value = BleLinkState.Connected
    }

    override suspend fun discoverServices(car: CarBluetooth) = Unit

    override suspend fun requestMtu(mtu: Int): Int = mtu

    override suspend fun subscribe(characteristic: SmartAccessChar, timeoutMs: Long): Flow<ByteArray> {
        val stream = synchronized(lock) {
            if (characteristic == SmartAccessChar.Status) sendsStatus = true
            channels.getValue(characteristic)
        }
        if (characteristic == SmartAccessChar.Status) {
            answer(IlcMessage.request(BleMsg.REQUEST_USER_CERTIFICATE))
        }
        return stream.asSharedFlow()
    }

    override suspend fun setNotifying(characteristic: SmartAccessChar, enabled: Boolean) {
        synchronized(lock) { sendsStatus = enabled }
    }

    override suspend fun disconnect() {
        synchronized(lock) { heartbeat?.cancel() }
        _linkState.value = BleLinkState.Disconnected
    }

    override suspend fun writeRequest(characteristic: SmartAccessChar, value: ByteArray) {
        if (characteristic != SmartAccessChar.Command || value.isEmpty()) return
        val id = value[0].toInt() and 0xff
        if (BleMsg.isIlc(id)) {
            receive(IlcCodec.decode(value))
        } else {
            val block = value[1].toInt() and 0xff
            val total = (value[6].toInt() and 0xff) or ((value[7].toInt() and 0xff) shl 8)
            receive(id, block == total, value.copyOfRange(8, value.size))
        }
    }

    private fun receive(message: IlcMessage) {
        val first = message.ackState == ILC_STATE_FIRST_PACK_WAITING
        val complete = message.ackState == ILC_STATE_PACK_COMPLETE
        when (message.command) {
            BleMsg.REQUEST_USER_CERTIFICATE -> if (first) {
                send(BleMsg.USER_CERTIFICATE_MSG, publicKey65())
            } else if (complete) {
                send(BleMsg.RAND_CHALLENGE_MSG, ByteArray(10) { (it + 1).toByte() })
                answer(IlcMessage.request(BleMsg.REQUEST_SIGNED_CHALLENGE))
            }
            BleMsg.REQUEST_SIGNED_CHALLENGE -> if (first) {
                send(BleMsg.SIGNED_CHALLENGE_MSG, signed(synchronized(lock) { watchChallenge }))
            } else if (complete) {
                startHeartbeat()
            }
            BleMsg.REQUEST_PERMISSION_CMD ->
                send(BleMsg.RAND_CHALLENGE_MSG, ByteArray(10) { (it + 11).toByte() })
        }
    }

    private fun receive(command: Int, last: Boolean, data: ByteArray) {
        val state = if (last) ILC_STATE_PACK_COMPLETE else ILC_STATE_PRE_PACK_RECEIVED
        when (command) {
            BleMsg.USER_CERTIFICATE_MSG ->
                answer(IlcMessage(BleMsg.REQUEST_USER_CERTIFICATE, state, data.size, 0))
            BleMsg.SIGNED_CHALLENGE_MSG ->
                answer(IlcMessage(BleMsg.REQUEST_SIGNED_CHALLENGE, state, data.size, 0))
            BleMsg.RAND_CHALLENGE_MSG -> synchronized(lock) { watchChallenge = data }
            BleMsg.APP_USER_CMD_MSG -> {
                answer(IlcMessage(BleMsg.REQUEST_APP_USER_CMD, ILC_STATE_PACK_COMPLETE, data.size, 1))
                scope.launch {
                    delay(1_000)
                    apply(data[0].toInt() and 0xff)
                }
            }
        }
    }

    private fun apply(code: Int) {
        synchronized(lock) {
            when (CarCommand.fromCode(code)) {
                CarCommand.DoorClose -> status[2] = 1
                CarCommand.DoorOpen -> status[2] = 2
                CarCommand.TrunkOpen -> status[7] = 1
                CarCommand.TrunkClose -> status[7] = 0
                CarCommand.CarStart, null -> Unit
            }
        }
    }

    private fun startHeartbeat() {
        val job = scope.launch {
            while (linkState.value == BleLinkState.Connected) {
                val snapshot = synchronized(lock) { if (sendsStatus) status.copyOf() else null }
                if (snapshot != null) send(BleMsg.SAM_APP_STATUS_MSG, signed(snapshot), SmartAccessChar.Status)
                delay(800)
            }
        }
        synchronized(lock) {
            heartbeat?.cancel()
            heartbeat = job
        }
    }

    /** Veri + artan 6 baytlık sayaç + SAM imzası. */
    private fun signed(data: ByteArray): ByteArray {
        val next = synchronized(lock) { ++counter }
        val body = data + ByteArray(6) { (next shr (8 * it)).toByte() }
        val signature = Signature.getInstance("SHA256withECDSA").apply {
            initSign(sam.private)
            update(body)
        }.sign()
        return body + EcdsaP256.derToRaw(signature)
    }

    private fun publicKey65(): ByteArray {
        fun fixed(value: BigInteger): ByteArray {
            val raw = value.toByteArray().takeLast(32).toByteArray()
            return ByteArray(32 - raw.size) + raw
        }
        val point = (sam.public as ECPublicKey).w
        return byteArrayOf(0x04) + fixed(point.affineX) + fixed(point.affineY)
    }

    private fun answer(message: IlcMessage) {
        val bytes = IlcCodec.encode(message)
        synchronized(lock) { channels.getValue(SmartAccessChar.Command) }.tryEmit(bytes)
    }

    /** Araçtan gelen başlıkta toplam uzunluk, blok uzunluğundan önce yazılır. */
    private fun send(command: Int, payload: ByteArray, on: SmartAccessChar = SmartAccessChar.Command) {
        val size = byteArrayOf(payload.size.toByte(), (payload.size shr 8).toByte())
        val packet = byteArrayOf(command.toByte(), 1) + size + size + byteArrayOf(1, 0) + payload
        synchronized(lock) { channels.getValue(on) }.tryEmit(packet)
    }

    private fun newChannels() = SmartAccessChar.entries.associateWith {
        MutableSharedFlow<ByteArray>(replay = 16, extraBufferCapacity = 64)
    }
}

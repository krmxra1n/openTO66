package dev.opento66.wear.core.ble

import java.io.ByteArrayOutputStream

data class HlcHeader(
    val command: Int,
    val currentBlock: Int,
    val dataLength: Int,
    val totalLength: Int,
    val totalBlocks: Int,
)

class HlcPacket(val header: HlcHeader, val data: ByteArray)
class HlcMessage(val command: Int, val payload: ByteArray)

/** HLc çerçeveleme. Giden sıra ile gelen (statik asimetrik) sıra farklıdır. */
object HlcCodec {
    const val HEADER_LENGTH: Int = BleGatt.HLC_HEADER_LENGTH
    const val MAX_BLOCKS: Int = 0xff
    const val MAX_LENGTH: Int = 0xffff
    const val MIN_MTU: Int = 23

    fun encode(
        command: Int,
        payload: ByteArray,
        mtu: Int = BleGatt.ATT_MTU,
    ): List<ByteArray> {
        if (!BleMsg.isHlc(command)) throw HlcException("wrong Ble Message class: 0x${command.toString(16)}")
        if (mtu < MIN_MTU) throw HlcException("MTU $MIN_MTU değerinden küçük olamaz.")
        if (payload.isEmpty()) throw HlcException("Boş payload gönderilemez.")
        if (payload.size > MAX_LENGTH) throw HlcException("Payload 65535 baytı aşamaz.")
        val blockSize = mtu - HEADER_LENGTH
        val totalBlocks = (payload.size + blockSize - 1) / blockSize
        if (totalBlocks > MAX_BLOCKS) throw HlcException("Blok sayısı 255 değerini aşıyor.")
        val out = ArrayList<ByteArray>(totalBlocks)
        for (i in 0 until totalBlocks) {
            val start = i * blockSize
            val end = minOf(start + blockSize, payload.size)
            val chunk = payload.copyOfRange(start, end)
            val h = HlcHeader(
                command = command,
                currentBlock = i + 1,
                dataLength = chunk.size,
                totalLength = payload.size,
                totalBlocks = totalBlocks,
            )
            validatePacket(h, chunk.size)
            val packet = ByteArray(HEADER_LENGTH + chunk.size)
            encodeHeader(h).copyInto(packet, 0)
            chunk.copyInto(packet, HEADER_LENGTH)
            out += packet
        }
        return out
    }

    fun encodeHeader(h: HlcHeader): ByteArray {
        checkByte(h.command)
        checkByte(h.currentBlock)
        checkU16(h.dataLength)
        checkU16(h.totalLength)
        checkU16(h.totalBlocks)
        val b = ByteArray(HEADER_LENGTH)
        b[0] = h.command.toByte()
        b[1] = h.currentBlock.toByte()
        putLe16(b, 2, h.dataLength)
        putLe16(b, 4, h.totalLength)
        putLe16(b, 6, h.totalBlocks)
        return b
    }

    /** Araçtan gelen başlık: offset 2–3 totalLength, 4–5 dataLength. */
    fun parseHeader(bytes: ByteArray, staticAsymmetric: Boolean = true): HlcHeader {
        if (bytes.size < HEADER_LENGTH) throw HlcException("Illegal Argument, Message too short!")
        val w1 = getLe16(bytes, 2)
        val w2 = getLe16(bytes, 4)
        return HlcHeader(
            command = bytes[0].toInt() and 0xff,
            currentBlock = bytes[1].toInt() and 0xff,
            dataLength = if (staticAsymmetric) w2 else w1,
            totalLength = if (staticAsymmetric) w1 else w2,
            totalBlocks = getLe16(bytes, 6),
        )
    }

    fun parseOutgoingHeader(bytes: ByteArray): HlcHeader =
        parseHeader(bytes, staticAsymmetric = false)

    fun parsePacket(bytes: ByteArray, staticAsymmetric: Boolean = true): HlcPacket {
        val header = parseHeader(bytes, staticAsymmetric)
        val data = bytes.copyOfRange(HEADER_LENGTH, bytes.size)
        validatePacket(header, data.size)
        return HlcPacket(header, data)
    }

    fun validatePacket(h: HlcHeader, actualDataLength: Int) {
        if (!BleMsg.isHlc(h.command)) throw HlcException("wrong Ble Message class: 0x${h.command.toString(16)}")
        if (h.currentBlock < 1 || h.totalBlocks < 1 || h.dataLength < 1 || h.totalLength < 1) {
            throw HlcException("Some values cant be so low or negative")
        }
        if (h.dataLength != actualDataLength) {
            throw HlcException("Length of claimed Data and actual data don't match")
        }
        if (h.totalLength < h.dataLength) throw HlcException("Total Length is below packet length")
        if (h.totalBlocks < h.currentBlock) throw HlcException("Total Blocks is below current block")
        if (h.totalBlocks == 1 && h.dataLength != h.totalLength) {
            throw HlcException("can't be only block with uncompleted data")
        }
        if (h.dataLength == h.totalLength && h.currentBlock != h.totalBlocks) {
            throw HlcException("Total length cannot be completed without this being the last packet and vice versa")
        }
    }

    private fun checkByte(v: Int) {
        if (v !in 0..0xff) throw HlcException("byte_range")
    }

    private fun checkU16(v: Int) {
        if (v !in 0..0xffff) throw HlcException("u16_range")
    }
}

class HlcReassembler(private val staticAsymmetric: Boolean = true) {
    private var command = 0
    private var totalLength = 0
    private var totalBlocks = 0
    private var lastBlock = 0
    private val buffer = ByteArrayOutputStream()

    val inProgress: Boolean get() = lastBlock > 0

    fun reset() {
        command = 0
        totalLength = 0
        totalBlocks = 0
        lastBlock = 0
        buffer.reset()
    }

    fun addRaw(raw: ByteArray): HlcMessage? {
        val packet = try {
            HlcCodec.parsePacket(raw, staticAsymmetric)
        } catch (e: HlcException) {
            reset()
            throw e
        }
        return addPacket(packet)
    }

    fun addPacket(packet: HlcPacket): HlcMessage? {
        val h = packet.header
        try {
            HlcCodec.validatePacket(h, packet.data.size)
            if (lastBlock == 0) {
                if (h.currentBlock != 1) throw HlcException("ERROR: missing Packet before")
                command = h.command
                totalLength = h.totalLength
                totalBlocks = h.totalBlocks
            } else {
                if (h.command != command || h.totalLength != totalLength || h.totalBlocks != totalBlocks) {
                    throw HlcException("Packets are incompatible")
                }
                if (h.currentBlock > lastBlock + 1) throw HlcException("ERROR: missing Packet before")
                if (h.currentBlock <= lastBlock) throw HlcException("Packets are incompatible (tekrar/sıra dışı blok)")
            }
            buffer.write(packet.data)
            lastBlock = h.currentBlock
            val received = buffer.size()
            if (received > totalLength) throw HlcException("Total Length is below packet length")
            val isLast = h.currentBlock == totalBlocks
            val complete = received == totalLength
            if (isLast && !complete) throw HlcException("messageAcknowledgment: last Block but not completed")
            if (complete && !isLast) {
                throw HlcException("Total length cannot be completed without this being the last packet and vice versa")
            }
            if (!isLast) return null
            val message = HlcMessage(command, buffer.toByteArray())
            reset()
            return message
        } catch (e: HlcException) {
            reset()
            throw e
        }
    }
}

internal fun putLe16(buf: ByteArray, offset: Int, value: Int) {
    buf[offset] = (value and 0xff).toByte()
    buf[offset + 1] = ((value ushr 8) and 0xff).toByte()
}

internal fun getLe16(buf: ByteArray, offset: Int): Int =
    (buf[offset].toInt() and 0xff) or ((buf[offset + 1].toInt() and 0xff) shl 8)

internal fun putLe32(buf: ByteArray, offset: Int, value: Long) {
    for (i in 0 until 4) buf[offset + i] = ((value ushr (8 * i)) and 0xff).toByte()
}

internal fun getLe32(buf: ByteArray, offset: Int): Long {
    var v = 0L
    for (i in 3 downTo 0) v = (v shl 8) or (buf[offset + i].toLong() and 0xff)
    return v
}

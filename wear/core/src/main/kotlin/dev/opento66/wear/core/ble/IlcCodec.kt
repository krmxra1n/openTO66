package dev.opento66.wear.core.ble

data class IlcMessage(
    val command: Int,
    val ackState: Int,
    val u16: Int,
    val u32: Long,
) {
    override fun toString(): String =
        "IlcMessage(cmd=0x${command.toString(16)}, ackState=$ackState, u16=$u16, u32=$u32)"

    companion object {
        fun request(command: Int, u32: Long = 1L): IlcMessage =
            IlcMessage(command, ILC_STATE_FIRST_PACK_WAITING, 0, u32)

        fun complete(command: Int, payloadLength: Int): IlcMessage =
            IlcMessage(command, ILC_STATE_PACK_COMPLETE, payloadLength, 0)
    }
}

const val ILC_STATE_FIRST_PACK_WAITING: Int = 0
const val ILC_STATE_PRE_PACK_RECEIVED: Int = 1
const val ILC_STATE_PACK_COMPLETE: Int = 2

object IlcCodec {
    const val LENGTH: Int = 8

    fun encode(m: IlcMessage): ByteArray {
        if (!BleMsg.isIlc(m.command)) throw IlcException("Komut ILc aralığında değil.")
        if (m.ackState !in 0..2) throw IlcException("ackState 0, 1 veya 2 olmalı.")
        if (m.u16 !in 0..0xffff) throw IlcException("u16 alanı 16 bit aralığı dışında.")
        if (m.u32 !in 0..0xffffffffL) throw IlcException("u32 alanı 32 bit aralığı dışında.")
        val b = ByteArray(LENGTH)
        b[0] = m.command.toByte()
        b[1] = m.ackState.toByte()
        putLe16(b, 2, m.u16)
        putLe32(b, 4, m.u32)
        return b
    }

    fun decode(bytes: ByteArray): IlcMessage {
        if (bytes.size != LENGTH) throw IlcException("Illegal Argument, Message not 8 Bytes long")
        val command = bytes[0].toInt() and 0xff
        if (!BleMsg.isIlc(command)) throw IlcException("wrong Ble Message class: 0x${command.toString(16)}")
        val state = bytes[1].toInt() and 0xff
        if (state !in 0..2) throw IlcException("Unknown Message Status")
        return IlcMessage(command, state, getLe16(bytes, 2), getLe32(bytes, 4))
    }
}

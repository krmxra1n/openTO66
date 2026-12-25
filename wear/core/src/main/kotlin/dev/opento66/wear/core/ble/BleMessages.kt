package dev.opento66.wear.core.ble

import java.security.SecureRandom
import java.time.Instant
import java.time.ZoneOffset
import java.util.Random

object BleMessageSizes {
    const val CHALLENGE = 10
    const val SIGNATURE = 64
    const val PUBLIC_KEY = 65
    const val COUNTER = 6
    const val CMD_TIME = 8
    const val CAR_STATUS = 15

    const val SIGNED_CHALLENGE_TO_CAR = CHALLENGE + SIGNATURE // 74
    const val SIGNED_CHALLENGE_FROM_CAR = CHALLENGE + COUNTER + SIGNATURE // 80
    const val COMMAND = CMD_TIME + CHALLENGE + SIGNATURE // 82
    const val COMMAND_SIGNED_DATA = CMD_TIME + CHALLENGE // 18
    const val CAR_STATUS_MSG = CAR_STATUS + COUNTER + SIGNATURE // 85
    const val CAR_STATUS_SIGNED_DATA = CAR_STATUS + COUNTER // 21
}

fun parseCarPublicKey(payload: ByteArray): ByteArray {
    requireSize(payload, BleMessageSizes.PUBLIC_KEY, "0x21 payload")
    if (payload[0] != 0x04.toByte()) throw BleMessageException("0x21 public key 0x04 ile başlamalı.")
    return payload.copyOf()
}

fun buildSignedChallenge(challenge: ByteArray, signature: ByteArray): ByteArray {
    requireSize(challenge, BleMessageSizes.CHALLENGE, "challenge")
    requireSize(signature, BleMessageSizes.SIGNATURE, "imza")
    return challenge + signature
}

fun parseCarSignedChallenge(payload: ByteArray): CarSignedChallenge {
    requireSize(payload, BleMessageSizes.SIGNED_CHALLENGE_FROM_CAR, "0x22 (car→app) payload")
    val signedEnd = BleMessageSizes.CHALLENGE + BleMessageSizes.COUNTER
    return CarSignedChallenge(
        signedData = payload.copyOfRange(0, signedEnd),
        challenge = payload.copyOfRange(0, BleMessageSizes.CHALLENGE),
        counter = readCounterLe(payload, BleMessageSizes.CHALLENGE),
        signature = payload.copyOfRange(signedEnd, signedEnd + BleMessageSizes.SIGNATURE),
    )
}

fun buildCmdTime(command: Int, time: Instant): ByteArray {
    if (CarCommand.fromCode(command) == null) {
        throw BleMessageException(
            "Komut 0x${command.toString(16)} desteklenmiyor (stop komutu yoktur)."
        )
    }
    val t = time.atOffset(ZoneOffset.UTC)
    if (t.year !in 0..0xffff) throw BleMessageException("Yıl 16 bit aralığı dışında.")
    return byteArrayOf(
        command.toByte(),
        ((t.year ushr 8) and 0xff).toByte(),
        (t.year and 0xff).toByte(),
        t.monthValue.toByte(),
        t.dayOfMonth.toByte(),
        t.hour.toByte(),
        t.minute.toByte(),
        t.second.toByte(),
    )
}

fun buildCommandSignedData(command: Int, time: Instant, carChallenge: ByteArray): ByteArray {
    requireSize(carChallenge, BleMessageSizes.CHALLENGE, "challenge")
    return buildCmdTime(command, time) + carChallenge
}

fun buildCommand(
    command: Int,
    time: Instant,
    carChallenge: ByteArray,
    signature: ByteArray,
): ByteArray {
    requireSize(signature, BleMessageSizes.SIGNATURE, "imza")
    return buildCommandSignedData(command, time, carChallenge) + signature
}

fun parseCarStatusMsg(payload: ByteArray): CarStatusMessage {
    requireSize(payload, BleMessageSizes.CAR_STATUS_MSG, "0x26 payload")
    val signedEnd = BleMessageSizes.CAR_STATUS_SIGNED_DATA
    return CarStatusMessage(
        statusBytes = payload.copyOfRange(0, BleMessageSizes.CAR_STATUS),
        counter = readCounterLe(payload, BleMessageSizes.CAR_STATUS),
        signedData = payload.copyOfRange(0, signedEnd),
        signature = payload.copyOfRange(signedEnd, signedEnd + BleMessageSizes.SIGNATURE),
    )
}

fun randomChallenge10(random: Random = SecureRandom()): ByteArray =
    ByteArray(10).also { random.nextBytes(it) }

fun parseCarChallenge(payload: ByteArray): ByteArray {
    requireSize(payload, BleMessageSizes.CHALLENGE, "0x27 payload")
    return payload.copyOf()
}

fun bytesEqual(a: ByteArray, b: ByteArray): Boolean {
    if (a.size != b.size) return false
    var diff = 0
    for (i in a.indices) diff = diff or (a[i].toInt() xor b[i].toInt())
    return diff == 0
}

private fun requireSize(data: ByteArray, expected: Int, what: String) {
    if (data.size != expected) throw BleMessageException("$what $expected bayt olmalı.")
}

private fun readCounterLe(data: ByteArray, offset: Int): Long {
    var v = 0L
    for (i in BleMessageSizes.COUNTER - 1 downTo 0) {
        v = (v shl 8) or (data[offset + i].toLong() and 0xff)
    }
    return v
}

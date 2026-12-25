package dev.opento66.wear.core.ble

import dev.opento66.wear.core.protocol.WatchWireValidation
import java.math.BigInteger
import java.security.KeyFactory
import java.security.Signature
import java.security.interfaces.ECPublicKey
import java.security.spec.X509EncodedKeySpec

/**
 * P-256 / SHA-256 ECDSA yardımcıları.
 *
 * Araç protokolü 64 bayt ham `r‖s` imza kullanır; Java/Android Keystore ise
 * ASN.1 DER üretir. Bu sınıf iki biçim arasında dönüştürür ve gelen imzaları
 * doğrular. Signing işlemi [dev.opento66.wear.core.keystore.WatchKeyStore]
 * içindedir; private key bu sınıfa hiç gelmez.
 */
object EcdsaP256 {
    const val RAW_SIGNATURE_LENGTH: Int = 64
    const val UNCOMPRESSED_PUBLIC_KEY_LENGTH: Int = 65
    const val RAW_PUBLIC_KEY_LENGTH: Int = 64
    private const val COORDINATE_LENGTH: Int = 32
    private const val SPKI_PREFIX_HEX: String =
        "3059301306072a8648ce3d020106082a8648ce3d030107034200"

    private val spkiPrefix: ByteArray = hexToBytes(SPKI_PREFIX_HEX)

    /** 65 bayt `04‖X‖Y` veya 64 bayt `X‖Y` public key'i doğrular. */
    fun isValidPublicKey(publicKey: ByteArray): Boolean = try {
        publicKey(publicKey)
        true
    } catch (_: Throwable) {
        false
    }

    fun rawPublicKey(publicKey: ByteArray): ByteArray {
        val key = normalizePublicKey(publicKey)
        return key.copyOfRange(1, key.size)
    }

    fun verify(data: ByteArray, signature: ByteArray, publicKey: ByteArray): Boolean {
        if (signature.size != RAW_SIGNATURE_LENGTH) return false
        return try {
            val verifier = Signature.getInstance("SHA256withECDSA")
            verifier.initVerify(publicKey(publicKey))
            verifier.update(data)
            verifier.verify(rawToDer(signature))
        } catch (_: Throwable) {
            false
        }
    }

    /** 247 baytlık openTO66 sertifikasının 54–118 aralığındaki public key'i. */
    fun certificatePublicKey(certificate: ByteArray): ByteArray? {
        if (certificate.size != 247 || certificate[54] != 0x04.toByte()) return null
        val candidate = certificate.copyOfRange(54, 119)
        return candidate.takeIf { isValidPublicKey(it) }
    }

    /** Sertifika gövdesindeki public key saat public key'iyle aynı mı? */
    fun certificateMatchesPublicKey(certificate: ByteArray, publicKeyHex: String): Boolean {
        val expected = WatchWireValidation.normalizePublicKeyHex(publicKeyHex) ?: return false
        val embedded = certificatePublicKey(certificate) ?: return false
        val expectedBytes = hexToBytes(expected)
        return constantTimeEquals(embedded, expectedBytes)
    }

    /** 64 bayt `r‖s` → ASN.1 DER `SEQUENCE { INTEGER r, INTEGER s }`. */
    fun rawToDer(raw: ByteArray): ByteArray {
        require(raw.size == RAW_SIGNATURE_LENGTH) { "raw_signature_length" }
        val r = derInteger(raw.copyOfRange(0, COORDINATE_LENGTH))
        val s = derInteger(raw.copyOfRange(COORDINATE_LENGTH, RAW_SIGNATURE_LENGTH))
        val body = r + s
        return byteArrayOf(0x30, body.size.toByte()) + body
    }

    /** ASN.1 DER → 64 bayt ham `r‖s`; AndroidKeystore imzasını protokole çevirir. */
    fun derToRaw(der: ByteArray): ByteArray {
        require(der.size > 6 && (der[0].toInt() and 0xff) == 0x30) { "der_sequence" }
        val (seqLen, afterSeqLen) = readLength(der, 1)
        require(afterSeqLen + seqLen == der.size) { "der_sequence_length" }
        val (r, afterR) = readInteger(der, afterSeqLen)
        val (s, afterS) = readInteger(der, afterR)
        require(afterS == der.size) { "der_trailing" }
        return r + s
    }

    private fun normalizePublicKey(publicKey: ByteArray): ByteArray {
        val normalized = when (publicKey.size) {
            UNCOMPRESSED_PUBLIC_KEY_LENGTH -> {
                require(publicKey[0] == 0x04.toByte()) { "public_key_prefix" }
                publicKey
            }
            RAW_PUBLIC_KEY_LENGTH -> byteArrayOf(0x04) + publicKey
            else -> throw IllegalArgumentException("public_key_length")
        }
        return normalized
    }

    private fun publicKey(publicKey: ByteArray): ECPublicKey {
        val normalized = normalizePublicKey(publicKey)
        val spki = spkiPrefix + normalized
        val key = KeyFactory.getInstance("EC").generatePublic(X509EncodedKeySpec(spki))
        return key as? ECPublicKey ?: throw IllegalArgumentException("not_ec_key")
    }

    private fun derInteger(fixed: ByteArray): ByteArray {
        var start = 0
        while (start < fixed.size - 1 && fixed[start].toInt() == 0) start++
        var content = fixed.copyOfRange(start, fixed.size)
        if ((content[0].toInt() and 0x80) != 0) {
            content = byteArrayOf(0x00) + content
        }
        return byteArrayOf(0x02, content.size.toByte()) + content
    }

    private fun readLength(buf: ByteArray, pos: Int): Pair<Int, Int> {
        require(pos < buf.size) { "der_length_missing" }
        val first = buf[pos].toInt() and 0xff
        if (first < 0x80) return first to (pos + 1)
        val count = first and 0x7f
        require(count in 1..2 && pos + 1 + count <= buf.size) { "der_length" }
        var len = 0
        for (i in 0 until count) {
            len = (len shl 8) or (buf[pos + 1 + i].toInt() and 0xff)
        }
        return len to (pos + 1 + count)
    }

    private fun readInteger(buf: ByteArray, pos: Int): Pair<ByteArray, Int> {
        require(pos < buf.size && (buf[pos].toInt() and 0xff) == 0x02) { "der_integer" }
        val (len, start) = readLength(buf, pos + 1)
        require(len > 0 && start + len <= buf.size) { "der_integer_length" }
        val value = BigInteger(buf.copyOfRange(start, start + len)).toByteArray()
        return fixedLength(value) to (start + len)
    }

    private fun fixedLength(value: ByteArray): ByteArray {
        var start = 0
        while (start < value.size - 1 && value[start].toInt() == 0) start++
        val trimmed = value.copyOfRange(start, value.size)
        require(trimmed.size <= COORDINATE_LENGTH) { "integer_too_large" }
        return ByteArray(COORDINATE_LENGTH).also { out ->
            System.arraycopy(trimmed, 0, out, COORDINATE_LENGTH - trimmed.size, trimmed.size)
        }
    }

    private fun constantTimeEquals(a: ByteArray, b: ByteArray): Boolean {
        if (a.size != b.size) return false
        var diff = 0
        for (i in a.indices) diff = diff or (a[i].toInt() xor b[i].toInt())
        return diff == 0
    }

    private fun hexToBytes(hex: String): ByteArray =
        ByteArray(hex.length / 2) { i ->
            hex.substring(i * 2, i * 2 + 2).toInt(16).toByte()
        }
}

package dev.opento66.wear.core.ble

import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class BleCryptoProtocolTest {
    @Test
    fun `hlc encodes a certificate as two blocks`() {
        val payload = ByteArray(247) { i -> (i % 251).toByte() }
        val blocks = HlcCodec.encode(BleMsg.USER_CERTIFICATE_MSG, payload)
        assertEquals(2, blocks.size)
        assertEquals(247, blocks[0].size)
        assertEquals(16, blocks[1].size)
        assertEquals("2101ef00f7000200", blocks[0].copyOfRange(0, 8).toHex())
        assertEquals("21020800f7000200", blocks[1].copyOfRange(0, 8).toHex())
        val reasm = HlcReassembler(staticAsymmetric = false)
        assertNull(reasm.addRaw(blocks[0]))
        val msg = assertNotNull(reasm.addRaw(blocks[1]))
        assertEquals(0x21, msg.command)
        assertContentEquals(payload, msg.payload)
    }

    @Test
    fun `hlc reassembler rejects missing and repeated blocks without recovery`() {
        val blocks = HlcCodec.encode(0x21, ByteArray(247) { 1 })
        val reasm = HlcReassembler(staticAsymmetric = false)
        assertFailsWith<HlcException> { reasm.addRaw(blocks[1]) }
        assertNull(reasm.addRaw(blocks[0]))
        assertFailsWith<HlcException> { reasm.addRaw(blocks[0]) }
        assertNull(reasm.addRaw(blocks[0]))
    }

    @Test
    fun `ilc request and ack codecs match`() {
        assertEquals("1300000001000000", IlcCodec.encode(IlcMessage.request(0x13)).toHex())
        assertEquals("1002410000000000", IlcCodec.encode(IlcMessage.complete(0x10, 65)).toHex())
        val m = IlcCodec.decode(hex("1202520001000000"))
        assertEquals(0x12, m.command)
        assertEquals(ILC_STATE_PACK_COMPLETE, m.ackState)
        assertEquals(82, m.u16)
        assertEquals(1L, m.u32)
    }

    @Test
    fun `command time vector uses UTC and rejects stop`() {
        val t = Instant.parse("2026-01-15T10:30:04Z")
        assertEquals("0107ea010f0a1e04", buildCmdTime(CarCommand.DoorClose.code, t).toHex())
        assertFailsWith<BleMessageException> { buildCmdTime(0x03, t) }
        assertEquals(5, CarCommand.entries.size)
        assertNull(CarCommand.fromCode(0x03))
    }

    @Test
    fun `p256 raw signatures verify with 65 and 64 byte public keys`() {
        val app = SyntheticKeyPair.generate()
        val other = SyntheticKeyPair.generate()
        val data = "synthetic-watch-command".toByteArray()
        val sig = app.sign(data)
        assertEquals(64, sig.size)
        assertTrue(EcdsaP256.verify(data, sig, app.publicKey65))
        assertTrue(EcdsaP256.verify(data, sig, app.publicKey65.copyOfRange(1, 65)))
        assertFalse(EcdsaP256.verify(data, sig, other.publicKey65))
        assertFalse(EcdsaP256.verify("other".toByteArray(), sig, app.publicKey65))
        assertTrue(EcdsaP256.isValidPublicKey(app.publicKey65))
        assertFalse(EcdsaP256.isValidPublicKey(ByteArray(65)))
    }

    @Test
    fun `certificate binds the app public key at its fixed offset`() {
        val app = SyntheticKeyPair.generate()
        val other = SyntheticKeyPair.generate()
        val cert = syntheticAppCertificate(app.publicKey65)
        assertEquals(65, EcdsaP256.certificatePublicKey(cert)?.size)
        assertTrue(EcdsaP256.certificateMatchesPublicKey(cert, app.publicKey65.toHex()))
        assertFalse(EcdsaP256.certificateMatchesPublicKey(cert, other.publicKey65.toHex()))
        assertFalse(EcdsaP256.certificateMatchesPublicKey(cert.copyOfRange(0, 246), app.publicKey65.toHex()))
        assertEquals(247, cert.size)
    }

    @Test
    fun `car status verifier enforces both SAM signature and increasing counter`() {
        val sam = SyntheticKeyPair.generate()
        val verifier = CarStatusVerifier(sam.publicKey65)
        val payload = carStatusPayload(sam, counter = 5)
        val accepted = verifier.verify(payload)
        assertTrue(accepted.isAccepted)
        assertEquals(5L, accepted.counter)
        assertEquals(CarStatusRejection.CounterNotIncreasing, verifier.verify(payload).rejection)
        assertEquals(CarStatusRejection.CounterNotIncreasing, verifier.verify(carStatusPayload(sam, 4)).rejection)
        assertTrue(verifier.verify(carStatusPayload(sam, 9)).isAccepted)
        val tampered = payload.copyOf().also { it[0] = (it[0].toInt() xor 1).toByte() }
        assertEquals(CarStatusRejection.InvalidSignature, verifier.verify(tampered).rejection)
        assertTrue(verifier.verify(carStatusPayload(sam, 10)).isAccepted)
    }

    private fun hex(s: String): ByteArray =
        ByteArray(s.length / 2) { i -> s.substring(i * 2, i * 2 + 2).toInt(16).toByte() }
}

fun ByteArray.toHex(): String = joinToString("") { "%02x".format(it.toInt() and 0xff) }

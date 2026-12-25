package dev.opento66.wear.core.protocol

import dev.opento66.wear.core.model.WatchClimate
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import java.util.Base64

class WatchProtocolTest {
    @Test
    fun `message type codes and names match shared contract`() {
        assertEquals(12, WatchMessageType.entries.size)
        assertEquals(
            listOf(
                "initialContext",
                "signOutContext",
                "jwt",
                "watchPublishPubKey",
                "refreshDeviceInfo",
                "watchCertShared",
                "deleteCarData",
                "action1",
                "action2",
                "action3",
                "action4",
                "climate",
            ),
            WatchMessageType.entries.map { it.wireName },
        )
        assertEquals((0..11).toList(), WatchMessageType.entries.map { it.code })
        assertTrue(WatchMessageType.Action1.isUnverifiedAction)
        assertTrue(WatchMessageType.Action4.isUnverifiedAction)
        assertFalse(WatchMessageType.RefreshDeviceInfo.isUnverifiedAction)
    }

    @Test
    fun `numeric and named message types parse`() {
        assertEquals(WatchMessageType.WatchPublishPubKey, WatchMessageType.fromWire(3))
        assertEquals(WatchMessageType.WatchPublishPubKey, WatchMessageType.fromWire(3.0))
        assertEquals(WatchMessageType.WatchPublishPubKey, WatchMessageType.fromWire("watchPublishPubKey"))
        assertEquals(
            WatchMessageType.RefreshDeviceInfo,
            WatchMessageType.fromWire("WatchCommunicationType.refreshDeviceInfo"),
        )
        assertEquals(WatchMessageType.Climate, WatchMessageType.fromWire(11))
        assertNull(WatchMessageType.fromWire(12))
        assertNull(WatchMessageType.fromWire(-1))
        assertNull(WatchMessageType.fromWire(Double.NaN))
        assertNull(WatchMessageType.fromWire(true))
        assertNull(WatchMessageType.fromWire(3.5))
        assertNull(WatchMessageType.fromWire("unknown"))
        assertNull(WatchMessageType.fromWire(null))
    }

    @Test
    fun `wire message round trips and never prints secrets`() {
        val original = WireMessage(
            type = WatchMessageType.InitialContext,
            accountId = "user-123",
            jwtData = mapOf("accessToken" to "secret-access"),
            vehicleData = mapOf("batteryPercent" to 79),
            bluetooth = mapOf("namePrefix" to "Example Car"),
        )
        val wire = original.toWireMap()
        assertEquals(0, wire["type"])
        val parsed = assertNotNull(WireMessage.tryParse(wire))
        assertEquals(original, parsed)
        assertEquals("WireMessage(initialContext)", parsed.toString())
        assertFalse(parsed.toString().contains("secret"))
        assertFalse(parsed.toString().contains("user-123"))
    }

    @Test
    fun `toWireMap omits absent fields and sends numeric type`() {
        val map = WireMessage(
            type = WatchMessageType.WatchPublishPubKey,
            pubKey = "04" + "ab".repeat(64),
        ).toWireMap()
        assertEquals(setOf("type", "pubKey"), map.keys)
        assertEquals(3, map["type"])
        assertNull(WireMessage.tryParse(mapOf("type" to 99)))
        assertNull(WireMessage.tryParse("not a map"))
        assertNull(WireMessage.tryParse(null))
    }

    @Test
    fun `public key validation requires uncompressed p256 point hex`() {
        val upper = ("04" + "AB".repeat(64)).uppercase()
        assertEquals("04" + "ab".repeat(64), WatchWireValidation.normalizePublicKeyHex(upper))
        assertNull(WatchWireValidation.normalizePublicKeyHex("02" + "ab".repeat(64)))
        assertNull(WatchWireValidation.normalizePublicKeyHex("04" + "ab".repeat(63)))
        assertNull(WatchWireValidation.normalizePublicKeyHex("04" + "zz".repeat(64)))
        assertNull(WatchWireValidation.normalizePublicKeyHex(null))
    }

    @Test
    fun `certificate validation requires exactly 247 bytes`() {
        val valid = Base64.getEncoder().encodeToString(ByteArray(247) { 7 })
        assertTrue(WatchWireValidation.isValidCertificateBase64(valid))
        assertEquals(247, WatchWireValidation.decodeCertificateBase64(valid)?.size)

        val short = Base64.getEncoder().encodeToString(ByteArray(246) { 7 })
        val long = Base64.getEncoder().encodeToString(ByteArray(248) { 7 })
        assertFalse(WatchWireValidation.isValidCertificateBase64(short))
        assertFalse(WatchWireValidation.isValidCertificateBase64(long))
        assertFalse(WatchWireValidation.isValidCertificateBase64("not-base64!!"))
        assertFalse(WatchWireValidation.isValidCertificateBase64(null))
    }

    @Test
    fun `nulls and blank texts are dropped and messageType is accepted`() {
        assertEquals(
            WireMessage(WatchMessageType.Jwt),
            WireMessage.tryParse(mapOf("type" to 2, "jwtData" to null, "accountId" to "  ")),
        )
        assertEquals(WireMessage(WatchMessageType.Jwt), WireMessage.tryParse(mapOf("messageType" to "jwt")))
    }

    @Test
    fun `certificate base64 may be wrapped url safe or unpadded`() {
        val original = ByteArray(247) { (it % 251).toByte() }
        val plain = Base64.getEncoder().encodeToString(original)
        val wrapped = plain.chunked(52).joinToString("\r\n ")
        val urlSafe = plain.replace('+', '-').replace('/', '_').trimEnd('=')
        for (form in listOf(wrapped, urlSafe)) {
            assertContentEquals(original, WatchWireValidation.decodeCertificateBase64(form))
        }
        val long = Base64.getEncoder().withoutPadding().encodeToString(ByteArray(248))
        assertNull(WatchWireValidation.decodeCertificateBase64(long))
        assertNull(WatchWireValidation.decodeCertificateBase64(plain + "A"))
        assertNull(WatchWireValidation.decodeCertificateBase64(""))
    }

    @Test
    fun `climate request is a java map the phone can read`() {
        val body = WatchClimate.request(on = true, targetC = 45)
        assertEquals(hashMapOf<String, Any?>("on" to true, "target" to 30), body)
        val bytes = JavaWireCodec.encodeMessage(WireMessage(WatchMessageType.Climate, climate = body))
        val parsed = assertNotNull(JavaWireCodec.decodeMessage(bytes))
        assertEquals(WatchMessageType.Climate, parsed.type)
        assertEquals(body, parsed.climate)
        // Telefonun yanıtındaki iç içe harita ve sayı türleri de geçer.
        val reply = hashMapOf<String, Any?>(
            "type" to 11,
            "climate" to hashMapOf("on" to false, "target" to 21.5, "pending" to true, "failed" to true),
        )
        assertEquals(reply["climate"], JavaWireCodec.decodeMessage(JavaWireCodec.encode(reply))?.climate)
    }
}

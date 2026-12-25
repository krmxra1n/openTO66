package dev.opento66.wear.core.protocol

import dev.opento66.wear.core.tokenMap
import dev.opento66.wear.core.vehicleMap
import java.io.ByteArrayInputStream
import java.io.File
import java.io.ObjectInputStream
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertIs
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class JavaWireCodecTest {
    @Test
    fun `encodes standard Java serialization stream understood by plugin`() {
        val message = WireMessage(
            type = WatchMessageType.WatchPublishPubKey,
            pubKey = "04" + "ab".repeat(64),
        )
        val bytes = JavaWireCodec.encodeMessage(message)
        assertContentEquals(byteArrayOf(0xAC.toByte(), 0xED.toByte(), 0x00, 0x05), bytes.copyOfRange(0, 4))

        // Bağımsız okuyucu (eklentinin yaptığı gibi): doğrudan ObjectInputStream.
        val raw = ObjectInputStream(ByteArrayInputStream(bytes)).use { it.readObject() }
        val map = assertIs<HashMap<*, *>>(raw)
        assertEquals(3, map["type"])
        assertEquals("04" + "ab".repeat(64), map["pubKey"])
    }

    @Test
    fun `round trips nested flutter map shape with Java collection types`() {
        val original = WireMessage(
            type = WatchMessageType.InitialContext,
            accountId = "user-123",
            jwtData = tokenMap(expiresAtMs = 1_900_000_000_000L),
            vehicleData = vehicleMap(80),
        )
        val decoded = assertNotNull(JavaWireCodec.decodeMessage(JavaWireCodec.encodeMessage(original)))
        assertEquals(WatchMessageType.InitialContext, decoded.type)
        assertEquals(original.accountId, decoded.accountId)
        assertEquals(original.toWireMap(), decoded.toWireMap())
        assertIs<HashMap<*, *>>(decoded.vehicleData)
    }

    @Test
    fun `key validity survives the codec and an empty one is kept`() {
        for (info in listOf(hashMapOf("issuedAtMs" to 1L, "expiresAtMs" to 2L), HashMap())) {
            val sent = WireMessage(WatchMessageType.RefreshDeviceInfo, keyInfo = info)
            assertEquals(info, JavaWireCodec.decodeMessage(JavaWireCodec.encodeMessage(sent))?.keyInfo)
        }
    }

    @Test
    fun `decodes nested lists and numeric primitive types`() {
        val map = hashMapOf<String, Any?>(
            "type" to 4,
            "vehicleData" to hashMapOf(
                "batteryPercent" to 64,
                "batteryEnergyKwh" to 54.2,
                "isCharging" to true,
                "list" to arrayListOf("a", 2L, null),
            ),
        )
        val decoded = assertNotNull(JavaWireCodec.decodeMessage(JavaWireCodec.encode(map)))
        assertEquals(WatchMessageType.RefreshDeviceInfo, decoded.type)
        val vehicle = assertIs<HashMap<*, *>>(decoded.vehicleData)
        assertEquals(54.2, vehicle["batteryEnergyKwh"])
        assertEquals(true, vehicle["isCharging"])
    }

    @Test
    fun `rejects classes outside the strict allowlist`() {
        val hostile = hashMapOf<String, Any?>(
            "type" to 0,
            "vehicleData" to File("should-not-be-deserialized"),
        )
        val bytes = JavaWireCodec.encode(hostile)
        assertNull(JavaWireCodec.decodeMessage(bytes))
    }

    @Test
    fun `rejects garbage oversized and over-deep frames`() {
        assertNull(JavaWireCodec.decodeMessage(byteArrayOf(1, 2, 3, 4)))
        assertNull(JavaWireCodec.decodeMessage(ByteArray(JavaWireCodec.MAX_FRAME_BYTES + 1)))

        var nested: Any = "x"
        repeat(20) { nested = hashMapOf<String, Any?>("x" to nested) }
        val bytes = JavaWireCodec.encode(hashMapOf<String, Any?>("type" to 0, "vehicleData" to nested))
        assertNull(JavaWireCodec.decodeMessage(bytes))
    }

    @Test
    fun `encode enforces frame limit`() {
        val huge = hashMapOf<String, Any?>("type" to 0, "vehicleData" to "x".repeat(JavaWireCodec.MAX_FRAME_BYTES + 10))
        assertFailsWith<IllegalStateException> {
            JavaWireCodec.encode(huge)
        }
        assertTrue(JavaWireCodec.MAX_FRAME_BYTES <= 96 * 1024)
    }
}

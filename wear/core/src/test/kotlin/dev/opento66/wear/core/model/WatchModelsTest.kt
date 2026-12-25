package dev.opento66.wear.core.model

import dev.opento66.wear.core.InMemoryBlobStore
import dev.opento66.wear.core.ble.CarBluetooth
import dev.opento66.wear.core.ble.SmartAccessChar
import dev.opento66.wear.core.ble.TEST_BLUETOOTH
import dev.opento66.wear.core.bluetoothMap
import dev.opento66.wear.core.presentation.CarArt
import dev.opento66.wear.core.storage.PersistedWatchState
import dev.opento66.wear.core.storage.WatchStateStore
import dev.opento66.wear.core.tokenMap
import dev.opento66.wear.core.validCertificateBase64
import dev.opento66.wear.core.vehicleMap
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class WatchModelsTest {
    @Test
    fun `parses the safe vehicle subset and ignores unknown fields`() {
        val wire = vehicleMap(78).apply {
            put("vin", "SHOULD-NOT-BE-KEPT")
            put("plate", "34 TEST 01")
            put("location", mapOf("lat" to 41.0, "lon" to 29.0))
            put("tires", mapOf(
                "frontLeft" to mapOf(
                    "pressure" to mapOf("value" to 2.4, "unit" to "bar"),
                    "temperature" to mapOf("value" to 21.0, "unit" to "°C"),
                ),
                "frontRight" to mapOf("pressure" to mapOf("value" to 2.3, "unit" to "bar")),
                "rearLeft" to mapOf("pressure" to mapOf("value" to 2.5, "unit" to "bar")),
                "rearRight" to mapOf("pressure" to mapOf("value" to 2.5, "unit" to "bar")),
                "spare" to mapOf("pressure" to mapOf("value" to 9.9, "unit" to "bar")),
            ))
        }
        val v = assertNotNull(WatchVehicleData.fromWire(wire))
        assertEquals(78, v.batteryPercent)
        assertEquals(412.5, v.range?.value)
        assertEquals("km", v.range?.unit)
        assertEquals(61.2, v.batteryEnergyKwh)
        assertEquals(false, v.isCharging)
        assertEquals("Konfor", v.driveMode)
        assertEquals(87, v.lowVoltagePercent)
        assertEquals(12.0, v.outsideTemp?.value)
        assertEquals(2.4, v.tires["frontLeft"]?.pressure?.value)
        assertEquals(21.0, v.tires["frontLeft"]?.temperature?.value)
        assertEquals(setOf("frontLeft", "frontRight", "rearLeft", "rearRight"), v.tires.keys)
        assertFalse(v.toString().contains("SHOULD-NOT-BE-KEPT"))
        assertFalse(v.toString().contains("34 TEST 01"))
        assertFalse(v.toString().contains("41.0"))
    }

    @Test
    fun `empty or malformed vehicle data becomes null`() {
        assertNull(WatchVehicleData.fromWire(null))
        assertNull(WatchVehicleData.fromWire("x"))
        assertNull(WatchVehicleData.fromWire(emptyMap<String, Any?>()))
        // Yalnızca bilinmeyen alanlar varsa da boş sayılır.
        assertNull(WatchVehicleData.fromWire(mapOf("vin" to "abc", "location" to "x")))
    }

    @Test
    fun `token parsing requires access token and redacts toString`() {
        val t = assertNotNull(WatchTokens.fromWire(tokenMap(access = "VERY-SECRET-ACCESS", refresh = "VERY-SECRET-REFRESH")))
        assertEquals("VERY-SECRET-ACCESS", t.accessToken)
        assertEquals("VERY-SECRET-REFRESH", t.refreshToken)
        assertEquals(1_900_000_000_000L, t.expiresAtMs)
        assertEquals("Bearer", t.tokenType)
        assertTrue(t.hasAccessToken)
        assertEquals("WatchTokens(redacted)", t.toString())
        assertFalse(t.toString().contains("SECRET"))
        assertNull(WatchTokens.fromWire(mapOf("refreshToken" to "only-refresh")))
        assertNull(WatchTokens.fromWire(null))
    }

    @Test
    fun `state codec round trips secrets and keeps JSON shape stable`() = runTest {
        val blobs = InMemoryBlobStore()
        val store = WatchStateStore(blobs)
        val original = PersistedWatchState(
            accountId = "user-1",
            tokens = WatchTokens("access", "refresh", 123L, "Bearer"),
            vehicle = WatchVehicleData.fromWire(vehicleMap(55)),
            certificateBase64 = validCertificateBase64(),
            certificatePublicKeyHex = "04" + "ab".repeat(64),
            bluetooth = TEST_BLUETOOTH,
        )
        store.save(original)
        assertEquals(original, store.load())
        val raw = assertNotNull(blobs.value)
        assertTrue(raw.contains("certificateBase64"))
        store.clear()
        assertNull(store.load())
    }

    @Test
    fun `corrupt persisted JSON is treated as no state`() = runTest {
        val store = WatchStateStore(InMemoryBlobStore("{not-json"))
        assertNull(store.load())
    }

    @Test
    fun `extreme percentages are bounded before rounding`() {
        fun percent(v: Any) = WatchVehicleData.fromWire(mapOf("batteryPercent" to v))?.batteryPercent
        assertEquals(100, percent(1e300))
        assertEquals(0, percent(-5))
        assertEquals(55, percent(54.6))
        assertNull(percent(Double.POSITIVE_INFINITY))
        assertNull(percent(true))
    }

    @Test
    fun `climate and look parse safely`() {
        assertEquals(
            WatchClimate(isOn = true, targetC = 22, isPending = true),
            WatchClimate.fromWire(mapOf("on" to true, "target" to 22.4, "pending" to true)),
        )
        assertEquals(WatchClimate(targetC = 30), WatchClimate.fromWire(mapOf("target" to 1e300)))
        assertEquals(WatchClimate(targetC = 16), WatchClimate.fromWire(mapOf("target" to -4)))
        assertNull(WatchClimate.fromWire(mapOf("on" to true)))

        val wire = vehicleMap().apply {
            put("look", " suv_lacivert ")
            put("climate", mapOf("on" to false, "target" to 21))
        }
        val v = assertNotNull(WatchVehicleData.fromWire(wire))
        assertEquals("suv_lacivert", v.look)
        assertEquals(WatchClimate(isOn = false, targetC = 21), v.climate)
        assertEquals(32, WatchVehicleData.fromWire(mapOf("look" to "x".repeat(40)))?.look?.length)
        assertNotNull(WatchVehicleData.fromWire(mapOf("climate" to mapOf("target" to 20))))

        assertEquals("suv_lacivert", CarArt.name(v.look))
        assertEquals("suv_gri", CarArt.name("t99_mor"))
        assertEquals("Sedan", CarArt.model("sedan_mavi"))
        assertEquals("SUV", CarArt.model(null))
    }

    @Test
    fun `car Bluetooth identity is taken whole or not at all`() {
        val parsed = assertNotNull(CarBluetooth.fromWire(bluetoothMap()))
        assertEquals(TEST_BLUETOOTH, parsed)
        assertEquals(TEST_BLUETOOTH.command, parsed.characteristic(SmartAccessChar.Command))
        assertEquals(TEST_BLUETOOTH.status, parsed.characteristic(SmartAccessChar.Status))
        // Bildirimler küçük harfli kimlikle eşleştirilir.
        val upper = bluetoothMap().apply { put("service", "0000ABCD-0000-4000-8000-000000000001") }
        assertEquals("0000abcd-0000-4000-8000-000000000001", CarBluetooth.fromWire(upper)?.service)

        for (key in listOf("namePrefix", "service", "command", "status")) {
            for (bad in listOf(null, "", "  ", 5, "x".repeat(65))) {
                assertNull(CarBluetooth.fromWire(bluetoothMap().apply { put(key, bad) }), "$key=$bad")
            }
        }
        assertNull(CarBluetooth.fromWire(bluetoothMap().apply { put("service", "2902") }))
        assertNull(CarBluetooth.fromWire(null))
        assertNull(CarBluetooth.fromWire("x"))
    }

    @Test
    fun `persisted state never prints secrets`() {
        val state = PersistedWatchState(accountId = "SECRET-U", certificateBase64 = "SECRET-C")
        assertFalse(state.toString().contains("SECRET"))
    }

    @Test
    fun `state saved by the previous version still loads`() = runTest {
        val old = """{"accountId":"user-1","tokens":{"accessToken":"a","expiresAtMs":123},""" +
            """"vehicle":{"batteryPercent":58,"range":{"value":294.0,"unit":"km"},"tires":{}},""" +
            """"certificateBase64":"abc","certificatePublicKeyHex":"04ab","samPublicKeyHex":"04cd"}"""
        val loaded = assertNotNull(WatchStateStore(InMemoryBlobStore(old)).load())
        assertEquals("user-1", loaded.accountId)
        assertEquals("a", loaded.tokens?.accessToken)
        assertEquals(58, loaded.vehicle?.batteryPercent)
        assertNull(loaded.vehicle?.climate)
        assertEquals("abc", loaded.certificateBase64)
        assertEquals("04cd", loaded.samPublicKeyHex)
        assertNull(loaded.car)
        assertNull(loaded.bluetooth)
        assertNull(loaded.previousCertificateBase64)
        assertNull(loaded.renewalAskedAtMs)
    }
}

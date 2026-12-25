package dev.opento66.wear.core.presentation

import dev.opento66.wear.core.model.WatchQuantity
import dev.opento66.wear.core.model.WatchVehicleData
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** Kadranın gördüğü veri ve uygulamayla ortak kaydı. */
class FaceTest {
    private val now = 1_798_115_400_000L

    private class MemorySlot(var value: String? = null) : FaceStore.Slot {
        override fun read(): String? = value
        override fun write(value: String?) {
            this.value = value
        }
    }

    @Test
    fun `snapshot shows only known values`() {
        assertNull(FaceSnapshot.of(WatchVehicleData(), now), "batarya bilinmiyor")
        val vehicle = WatchVehicleData(batteryPercent = 130, range = WatchQuantity(294.4, "km"), isCharging = true)
        val face = assertNotNull(FaceSnapshot.of(vehicle, now))
        assertEquals(100, face.batteryPercent)
        assertEquals("294,4 km", face.range)
        assertTrue(face.showsCharging(now + 60_000))
        // Eski veride "şarjda" denmez.
        val later = now + FaceSnapshot.STALE_AFTER_MS + 1
        assertTrue(face.isStale(later))
        assertFalse(face.showsCharging(later))
    }

    @Test
    fun `face is redrawn only when it would look different`() {
        val store = FaceStore(MemorySlot())
        var face = FaceSnapshot(72, "294 km", false, now)
        assertNull(store.load())
        assertFalse(store.save(null))
        assertTrue(store.save(face))
        assertEquals(face, store.load())
        assertFalse(store.save(face))

        face = face.copy(updatedAtMs = now + 60_000)
        assertFalse(store.save(face), "yalnızca saati değişti")
        assertEquals(face, store.load())
        face = face.copy(updatedAtMs = now + 20 * 60_000)
        assertTrue(store.save(face), "eskime saati ileri gitsin")
        assertTrue(store.save(face.copy(batteryPercent = 71)))
        assertTrue(store.save(null), "oturum kapandı")
        assertNull(store.load())
    }

    @Test
    fun `broken record counts as no data`() {
        assertNull(FaceStore(MemorySlot("{bozuk")).load())
        assertNull(FaceStore(MemorySlot("""{"range":"1 km"}""")).load())
    }

    @Test
    fun `links open only known places`() {
        assertEquals(FaceLink.Key, FaceLink.parse(FaceLink.Key.uri))
        assertEquals(FaceLink.Home, FaceLink.parse(FaceLink.Home.uri))
        assertNull(FaceLink.parse("opento66-saat://unlock"))
        assertNull(FaceLink.parse("https://key"))
        assertNull(FaceLink.parse(null))
    }
}

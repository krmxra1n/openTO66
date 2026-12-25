package dev.opento66.wear.core.presentation

import dev.opento66.wear.core.ble.CarCommand
import dev.opento66.wear.core.ble.CarStatus
import dev.opento66.wear.core.ble.CommandFailedException
import dev.opento66.wear.core.ble.CommandRejectedException
import dev.opento66.wear.core.ble.CommandRejection
import dev.opento66.wear.core.controller.CarLinkPhase
import dev.opento66.wear.core.controller.CommandOutcome
import dev.opento66.wear.core.controller.WatchCertificateStatus
import dev.opento66.wear.core.controller.WatchNotice
import dev.opento66.wear.core.controller.WatchUiState
import dev.opento66.wear.core.model.WatchClimate
import dev.opento66.wear.core.model.WatchQuantity
import dev.opento66.wear.core.model.WatchVehicleData
import dev.opento66.wear.core.presentation.WatchTexts.Headline
import dev.opento66.wear.core.presentation.WatchTexts.Tone
import dev.opento66.wear.core.vehicleMap
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class WatchTextsTest {
    private fun carStatus(lock: Int = 1, door: Int = 0, window: Int = 0, trunk: Int = 0) = CarStatus.fromBytes(
        intArrayOf(1, 1, lock, door, 0, 0, 0, trunk, 0, window, 0, 0, 1, 1, 3).map { it.toByte() }.toByteArray()
    )

    @Test
    fun `headline shows the real lock state only when ready`() {
        fun home(phase: CarLinkPhase, status: CarStatus?, charging: Boolean = false) =
            WatchTexts.headline(phase, status, charging, "SUV")
        assertEquals(Headline("Kilitli", Tone.Locked), home(CarLinkPhase.Ready, carStatus(lock = 1)))
        assertEquals(Headline("Kilit açık", Tone.Unlocked), home(CarLinkPhase.Ready, carStatus(lock = 2)))
        assertEquals(Headline("Bağlı", Tone.Plain), home(CarLinkPhase.Ready, carStatus(lock = 9)))
        // Bağlantı yokken son bilinen kilit durumu güncelmiş gibi gösterilmez.
        for (phase in listOf(CarLinkPhase.Off, CarLinkPhase.Away, CarLinkPhase.Blocked("x"))) {
            assertEquals(Headline("SUV", Tone.Plain), home(phase, carStatus(lock = 1)))
            assertEquals(Headline("Şarj oluyor", Tone.Charging), home(phase, null, charging = true))
        }
        assertEquals(Headline("Bağlanıyor", Tone.Connecting), home(CarLinkPhase.Connecting, carStatus()))

        fun key(status: CarStatus) = WatchTexts.keyHeadline(CarLinkPhase.Ready, status).text
        assertEquals("Kilitli", key(carStatus()))
        assertEquals("Kilitli · Cam açık", key(carStatus(window = 200)))
        assertEquals("Kilit açık · Kapı açık", key(carStatus(lock = 2, door = 1)))
        assertTrue(carStatus(trunk = 1).isTrunkOpen)
        assertEquals("Araç yakında değil", WatchTexts.keyHeadline(CarLinkPhase.Away, null).text)
        assertEquals("Bağlanılamadı", WatchTexts.keyHeadline(CarLinkPhase.Blocked("x"), null).text)
    }

    @Test
    fun `key obstacle and command texts`() {
        var ui = WatchUiState()
        assertNotNull(WatchTexts.keyObstacle(ui))
        ui = ui.copy(keyReady = true)
        assertEquals("Telefonda openTO66’yı aç", WatchTexts.keyObstacle(ui))
        ui = ui.copy(hasSession = true)
        // Anahtar hazır olsa bile araç bu bilgi olmadan bulunamaz.
        for (status in WatchCertificateStatus.entries) {
            assertEquals("Telefonda API dosyasını güncelle", WatchTexts.keyObstacle(ui.copy(certificateStatus = status)))
        }
        ui = ui.copy(hasCarBluetooth = true)
        assertEquals("Anahtar telefondan geliyor", WatchTexts.keyObstacle(ui))
        ui = ui.copy(certificateStatus = WatchCertificateStatus.Failed, notice = WatchNotice.PhoneNotResponding)
        assertEquals("Telefon yanıt vermedi", WatchTexts.keyObstacle(ui))
        assertEquals("Telefona ulaşılamadı", WatchTexts.keyObstacle(ui.copy(notice = WatchNotice.SendFailed)))
        assertNull(WatchTexts.keyObstacle(ui.copy(certificateStatus = WatchCertificateStatus.Available)))

        fun rejected(reason: CommandRejection) = WatchTexts.commandFailure(CommandRejectedException(reason, ""))
        assertEquals("Şu an çalıştırılamıyor", rejected(CommandRejection.EngineNotStartable))
        assertEquals("Önceki işlem sürüyor", rejected(CommandRejection.Busy))
        assertEquals("Araca bağlanılamadı", rejected(CommandRejection.NotReady))
        assertEquals("Araç onaylamadı", WatchTexts.commandFailure(CommandFailedException("")))
        assertNull(WatchTexts.commandResult(CommandOutcome.Confirmed, CarCommand.DoorOpen))
        assertEquals("Araç onaylamadı", WatchTexts.commandResult(CommandOutcome.Accepted, CarCommand.DoorOpen))
        assertEquals("Çalıştırma isteği iletildi", WatchTexts.commandResult(CommandOutcome.Accepted, CarCommand.CarStart))
    }

    @Test
    fun `numbers climate and age texts`() {
        assertEquals("412,5 km", WatchTexts.quantity(WatchQuantity(412.5, "km")))
        assertEquals("24.518 km", WatchTexts.quantity(WatchQuantity(24_518.0, "km")))
        assertNull(WatchTexts.quantity(WatchQuantity(null, "km")))
        val numbers = mapOf(
            0.0 to "0", -5.0 to "-5", -0.04 to "0", -0.0 to "0", 21.95 to "22",
            999.96 to "1.000", -1234.5 to "-1.234,5", 1_234_567.8 to "1.234.567,8",
        )
        for ((value, text) in numbers) assertEquals(text, WatchTexts.number(value))
        assertNull(WatchTexts.number(Double.POSITIVE_INFINITY))

        assertEquals("Klima", WatchTexts.climate(null, false))
        assertEquals("Açık", WatchTexts.climate(WatchClimate(true, 22), false))
        assertEquals("Açılıyor", WatchTexts.climate(WatchClimate(true, 22, true), false))
        assertEquals("Kapanıyor", WatchTexts.climate(WatchClimate(false, 22, true), false))
        assertEquals("Gönderilemedi", WatchTexts.climate(WatchClimate(false, 22), true))

        assertEquals("az önce", WatchTexts.updatedAgo(0, 30_000))
        assertEquals("5 dk önce", WatchTexts.updatedAgo(0, 5 * 60_000))
        assertEquals("2 gün önce", WatchTexts.updatedAgo(0, 49 * 3_600_000))
        assertNull(WatchTexts.updatedAgo(null, 0))
    }

    @Test
    fun `data time prefers the phone fetch time`() {
        val ui = WatchUiState(lastUpdatedAtMs = 42)
        assertEquals(42L, WatchTexts.dataTimeMs(ui))
        fun fetched(text: String) = WatchTexts.dataTimeMs(ui.copy(vehicle = WatchVehicleData(fetchedAt = text)))
        for (text in listOf("2026-01-15T10:30:04Z", "2026-01-15T10:30:04.000Z", "2026-01-15T10:30:04.123456Z")) {
            assertEquals(1_768_473_004_000L, fetched(text), text)
        }
        assertEquals(42L, fetched("bozuk"))
    }

    @Test
    fun `vehicle details show only present values`() {
        val details = VehicleDetails.of(assertNotNull(WatchVehicleData.fromWire(vehicleMap())))
        assertEquals(listOf("Batarya", "Sürüş", "12 V akü"), details.rows.map { it.title })
        assertEquals(listOf("61,2 kWh", "Konfor", "%87"), details.rows.map { it.value })
        assertEquals(VehicleDetails.Tire("2,4", "21°"), details.tires.first())
        assertTrue(details.tires.drop(1).all { it.pressure == null })
        assertEquals("bar", details.pressureUnit)
        assertNull(details.inside)
        assertEquals("12°", details.outside)
        val cold = VehicleDetails.of(WatchVehicleData(insideTemp = WatchQuantity(-2.5, "°C")))
        assertEquals("-3°", cold.inside)
        val empty = VehicleDetails.of(WatchVehicleData())
        assertTrue(empty.rows.isEmpty())
        assertFalse(empty.hasTires)
    }
}
